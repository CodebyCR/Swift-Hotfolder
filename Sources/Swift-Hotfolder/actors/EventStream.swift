//
//  EventStream.swift
//  Hotfolder
//
//  FSEvents-based file system notifications for a set of Hotfolders.
//

import CoreServices
import Foundation

/// Wraps one `FSEventStream` covering all Hotfolders of the watcher.
///
/// macOS delivers the events (no polling, no directory enumeration). Events within `latency` seconds
/// are coalesced by the system; every event is mapped to a `Change` and published on its Hotfolder.
final class EventStream: @unchecked Sendable {
    /// Hotfolder with its canonical path (FSEvents reports real paths, e.g. `/private/var/…`).
    private struct Root {
        let hotfolder: Hotfolder
        let path: String
    }

    private let queue = DispatchQueue(label: "Swift-Hotfolder.EventStream")
    private let roots: [Root]
    private let options: FileManager.DirectoryEnumerationOptions
    private var streamRef: FSEventStreamRef?
    /// Paths reported as existing so far. FSEvents flags are cumulative (a later write to a new file
    /// still carries `ItemCreated`), so this decides between created and modified. Only touched on `queue`.
    private var seen: Set<String> = []
    private let startDate = Date()
    private static let seenLimit = 50_000

    init(hotfolders: Set<Hotfolder>, latency: Double, options: FileManager.DirectoryEnumerationOptions) throws {
        // Longest path first, so nested Hotfolders win over their parents.
        roots = hotfolders
            .map { Root(hotfolder: $0, path: Self.canonicalPath($0.path.path)) }
            .sorted { $0.path.count > $1.path.count }
        self.options = options

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = UInt32(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        )
        guard let ref = FSEventStreamCreate(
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

        FSEventStreamSetDispatchQueue(ref, queue)
        guard FSEventStreamStart(ref) else {
            FSEventStreamInvalidate(ref)
            FSEventStreamRelease(ref)
            throw HotfolderWatcherError.eventStreamCantBeStarted("FSEventStreamStart failed.")
        }
        streamRef = ref
    }

    deinit {
        invalidate()
    }

    /// Stops the stream. No callback runs after this returns.
    func invalidate() {
        guard let ref = streamRef else { return }
        streamRef = nil
        FSEventStreamStop(ref)
        FSEventStreamInvalidate(ref)
        FSEventStreamRelease(ref)
        // Let callbacks that were already queued finish before `self` can go away.
        queue.sync {}
    }

    // MARK: Event handling

    private static let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
        guard let info else { return }
        let stream = Unmanaged<EventStream>.fromOpaque(info).takeUnretainedValue()
        guard let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else { return }
        for index in 0..<min(count, paths.count) {
            stream.handle(path: paths[index], flags: eventFlags[index])
        }
    }

    private func handle(path: String, flags: FSEventStreamEventFlags) {
        guard let root = roots.first(where: { path.hasPrefix($0.path + "/") }) else { return }

        let relative = path.dropFirst(root.path.count + 1).split(separator: "/")
        if options.contains(.skipsHiddenFiles), relative.contains(where: { $0.hasPrefix(".") }) { return }
        if options.contains(.skipsSubdirectoryDescendants), relative.count > 1 { return }

        guard let change = change(for: path, flags: flags) else { return }
        root.hotfolder.publish(change: change)
    }

    private func change(for path: String, flags: FSEventStreamEventFlags) -> Change? {
        let url = URL(fileURLWithPath: path)
        let wasSeen = seen.contains(path)
        let exists = FileManager.default.fileExists(atPath: path)
        let decision = Self.change(for: url, flags: flags, exists: exists, seen: wasSeen, preexisting: {
            let created = (try? FileManager.default.attributesOfItem(atPath: path)[.creationDate]) as? Date
            return created.map { $0 < self.startDate } ?? false
        })

        switch decision {
        case .deleted: seen.remove(path)
        case .created, .modified:
            if seen.count >= Self.seenLimit { seen.removeAll(keepingCapacity: true) }
            seen.insert(path)
        case nil: break
        }
        return decision
    }

    /// Maps (possibly coalesced) FSEvents flags to one Change.
    /// - Parameters:
    ///   - exists: Whether the item is there now.
    ///   - seen: Whether this stream already reported the item as existing.
    ///   - preexisting: Whether the item was created before the stream started (only asked when needed).
    static func change(
        for url: URL,
        flags: FSEventStreamEventFlags,
        exists: Bool,
        seen: Bool,
        preexisting: () -> Bool
    ) -> Change? {
        func has(_ flag: Int) -> Bool { flags & FSEventStreamEventFlags(flag) != 0 }

        let created = has(kFSEventStreamEventFlagItemCreated)
        let removed = has(kFSEventStreamEventFlagItemRemoved)
        let renamed = has(kFSEventStreamEventFlagItemRenamed)
        let modified = has(kFSEventStreamEventFlagItemModified)
            || has(kFSEventStreamEventFlagItemInodeMetaMod)
            || has(kFSEventStreamEventFlagItemChangeOwner)
            || has(kFSEventStreamEventFlagItemXattrMod)

        guard exists else {
            // Reported before, or there before the stream (removed without ever being created here).
            // A temporary file that came and went (atomic writes) is neither.
            return seen || ((removed || renamed) && !created) ? .deleted(url) : nil
        }
        if seen {
            return modified || created || renamed || removed ? .modified(url) : nil
        }
        // First sighting: new, unless it is an older item that was changed or moved in place.
        if created || renamed {
            return preexisting() ? .modified(url) : .created(url)
        }
        return modified ? .modified(url) : nil
    }

    /// Resolves symlinks like `/tmp` → `/private/tmp`, the way FSEvents reports paths.
    static func canonicalPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
