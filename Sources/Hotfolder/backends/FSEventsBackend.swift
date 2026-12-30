//
//  FSEventsBackend.swift
//  Hotfolder
//
//  FSEvents-based file system notifications for a set of Hotfolders (macOS).
//

#if os(macOS)
import CoreServices
import Foundation

/// Wraps one `FSEventStream` covering all Hotfolders of the watcher.
///
/// macOS delivers the events (no polling, no directory enumeration). Events within `latency` seconds
/// are coalesced by the system; every event is mapped to changes and published on its Hotfolder.
@safe final class FSEventsBackend: WatchBackend, @unchecked Sendable {
    /// Hotfolder with its canonical path (FSEvents reports real paths, e.g. `/private/var/…`).
    private struct Root {
        let hotfolder: Hotfolder
        let path: String
    }

    private let queue = DispatchQueue(label: "Hotfolder.FSEvents")
    private let roots: [Root]
    private let filter: PathFilter
    private let sink: any ChangeSink
    /// Only touched in `init` and `invalidate()`, never concurrently.
    private var streamRef: FSEventStreamRef?
    /// Paths reported as existing so far. FSEvents flags are cumulative (a later write to a new file
    /// still carries `ItemCreated`), so this decides between created and modified. Only touched on `queue`.
    /// The value is the file number: it tells a replaced item from a changed one.
    private var seen: [String: Int] = [:]
    /// Paths reported as deleted and not seen again since. A later event for such a path still carries
    /// the old flags; without this, a phantom change would be reported twice. Only touched on `queue`.
    private var gone: Set<String> = []
    private let startDate = Date()
    private static let seenLimit = 50_000

    init(
        hotfolders: Set<Hotfolder>,
        latency: Double,
        options: FileManager.DirectoryEnumerationOptions,
        sink: any ChangeSink
    ) throws {
        // Longest path first, so nested Hotfolders win over their parents.
        roots = hotfolders
            .map { Root(hotfolder: $0, path: Self.canonicalPath($0.path.path(percentEncoded: false))) }
            .sorted { $0.path.count > $1.path.count }
        filter = PathFilter(options)
        self.sink = sink

        var context = unsafe FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = UInt32(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        )
        guard let ref = unsafe FSEventStreamCreate(
            kCFAllocatorDefault,
            Self.callback,
            &context,
            roots.map(\.path) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else {
            throw HotfolderWatcherError.eventStreamCantBeStarted("FSEventStreamCreate failed.")
        }

        unsafe FSEventStreamSetDispatchQueue(ref, queue)
        guard unsafe FSEventStreamStart(ref) else {
            unsafe FSEventStreamInvalidate(ref)
            unsafe FSEventStreamRelease(ref)
            throw HotfolderWatcherError.eventStreamCantBeStarted("FSEventStreamStart failed.")
        }
        unsafe streamRef = ref
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        guard let ref = unsafe streamRef else { return }
        unsafe streamRef = nil
        unsafe FSEventStreamStop(ref)
        unsafe FSEventStreamInvalidate(ref)
        unsafe FSEventStreamRelease(ref)
        // Let callbacks that were already queued finish before `self` can go away.
        queue.sync {}
    }

    // MARK: Event handling

    private static let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
        guard let info = unsafe info else { return }
        // The stream is invalidated (and the queue drained) before the backend is released.
        let backend = unsafe Unmanaged<FSEventsBackend>.fromOpaque(info).takeUnretainedValue()
        // kFSEventStreamCreateFlagUseCFTypes: the paths are a CFArray of CFString.
        guard let paths = unsafe unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else { return }
        let flags = unsafe Array(UnsafeBufferPointer(start: eventFlags, count: min(count, paths.count)))
        for (path, flag) in zip(paths, flags) {
            backend.handle(path: path, flags: flag)
        }
    }

    private func handle(path: String, flags: FSEventStreamEventFlags) {
        guard let root = roots.first(where: { path.hasPrefix($0.path + "/") }) else { return }
        let relative = path.dropFirst(root.path.count + 1).split(separator: "/")
        guard filter.accepts(relative) else { return }

        for change in changes(for: path, flags: flags) {
            sink.publish(change, to: root.hotfolder)
        }
    }

    private func changes(for path: String, flags: FSEventStreamEventFlags) -> [Change] {
        let url = URL(fileURLWithPath: path)
        let known = seen[path]
        let wasSeen = known != nil
        let number = Self.fileNumber(path)
        let exists = FileManager.default.fileExists(atPath: path)
        if !exists, !wasSeen, gone.contains(path) { return [] }
        let decision = Self.changes(
            for: url, flags: flags, exists: exists, seen: wasSeen, reportedGone: gone.contains(path),
            isOtherItem: wasSeen && known != number
        ) {
            let created = (try? FileManager.default.attributesOfItem(atPath: path)[.creationDate]) as? Date
            return created.map { $0 < self.startDate } ?? false
        }

        switch decision.last {
        case .deleted:
            seen[path] = nil
            if gone.count >= Self.seenLimit { gone.removeAll(keepingCapacity: true) }
            gone.insert(path)
        case .created, .modified:
            if seen.count >= Self.seenLimit { seen.removeAll(keepingCapacity: true) }
            seen[path] = number
            gone.remove(path)
        case nil: break
        }
        return decision
    }

    /// Maps (possibly coalesced) FSEvents flags to the changes of one item, in order.
    /// - Parameters:
    ///   - exists: Whether the item is there now.
    ///   - seen: Whether this stream already reported the item as existing.
    ///   - reportedGone: Whether this stream already reported the item as deleted (its removed flag is old).
    ///   - isOtherItem: Whether there is another item at the path than the one that was seen.
    ///   - preexisting: Whether the item was created before the stream started (only asked when needed).
    static func changes(
        for url: URL,
        flags: FSEventStreamEventFlags,
        exists: Bool,
        seen: Bool,
        reportedGone: Bool = false,
        isOtherItem: Bool = false,
        preexisting: () -> Bool
    ) -> [Change] {
        func has(_ flag: Int) -> Bool { flags & FSEventStreamEventFlags(flag) != 0 }

        let created = has(kFSEventStreamEventFlagItemCreated)
        let removed = has(kFSEventStreamEventFlagItemRemoved)
        let renamed = has(kFSEventStreamEventFlagItemRenamed)
        let modified = has(kFSEventStreamEventFlagItemModified)
            || has(kFSEventStreamEventFlagItemInodeMetaMod)
            || has(kFSEventStreamEventFlagItemChangeOwner)
            || has(kFSEventStreamEventFlagItemXattrMod)

        guard exists else {
            if seen { return [.deleted(url)] }
            // Phantom change: created and gone again within one latency window. Report both, or the
            // item would be invisible (issue #11).
            if created { return [.created(url), .deleted(url)] }
            // There before the stream and removed (or moved away) without being reported here.
            return removed || renamed ? [.deleted(url)] : []
        }
        if seen {
            // Deleted and created anew within one latency window. Without the removal it is a file moved onto
            // the old one, the way applications save: a modification.
            if isOtherItem, removed { return [.deleted(url), .created(url)] }
            return modified || created || renamed || removed ? [.modified(url)] : []
        }
        // First sighting: new, unless it is an older item that was changed or moved in place.
        if created || renamed {
            // Removed and there again within one latency window: the item was replaced (deleted and
            // created anew, or another file moved onto it). Report both, so neither change is lost.
            if removed, !reportedGone { return [.deleted(url), .created(url)] }
            return preexisting() ? [.modified(url)] : [.created(url)]
        }
        return modified ? [.modified(url)] : []
    }

    /// Identifies the item at `path` as long as it exists; 0 if there is none.
    private static func fileNumber(_ path: String) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber]) as? Int ?? 0
    }

    /// Resolves symlinks like `/tmp` → `/private/tmp`, the way FSEvents reports paths.
    static func canonicalPath(_ path: String) -> String {
        guard let resolved = unsafe realpath(path, nil) else { return path }
        defer { unsafe free(resolved) }
        return unsafe String(cString: resolved)
    }
}
#endif
