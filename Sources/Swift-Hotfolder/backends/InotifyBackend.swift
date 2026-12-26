//
//  InotifyBackend.swift
//  Hotfolder
//
//  inotify-based file system notifications for a set of Hotfolders (Linux, Android).
//

#if os(Linux) || os(Android)
import Dispatch
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#endif

/// One inotify instance with a watch per directory.
///
/// inotify is not recursive: every subdirectory gets its own watch, and directories created later are
/// added as they appear. Their content is scanned right after the watch is set, so files written
/// before the watch existed are still reported as created.
@safe final class InotifyBackend: WatchBackend, @unchecked Sendable {
    private struct Watch {
        let root: Hotfolder
        let rootPath: String
        let path: String
    }

    private static let mask: UInt32 = UInt32(IN_CREATE | IN_DELETE | IN_MODIFY | IN_ATTRIB | IN_MOVED_FROM | IN_MOVED_TO)
        | UInt32(IN_ONLYDIR) | UInt32(IN_EXCL_UNLINK)
    private static let headerSize = MemoryLayout<inotify_event>.size
    private static let bufferSize = 64 * 1024

    private let queue = DispatchQueue(label: "Swift-Hotfolder.inotify")
    private let descriptor: Int32
    private let filter: PathFilter
    private let sink: any ChangeSink
    private var source: (any DispatchSourceRead)?
    // Only touched on `queue` (and in `init`, before the source starts).
    private var watches: [Int32: Watch] = [:]
    private var throttle: ModificationThrottle
    private let buffer: UnsafeMutableRawBufferPointer

    init(
        hotfolders: Set<Hotfolder>,
        latency: Double,
        options: FileManager.DirectoryEnumerationOptions,
        sink: any ChangeSink
    ) throws {
        filter = PathFilter(options)
        self.sink = sink
        throttle = ModificationThrottle(latency: latency)
        descriptor = inotify_init1(Int32(IN_NONBLOCK | IN_CLOEXEC))
        guard descriptor >= 0 else {
            throw HotfolderWatcherError.eventStreamCantBeStarted("inotify_init1 failed: \(Self.lastError())")
        }
        unsafe buffer = .allocate(byteCount: Self.bufferSize, alignment: MemoryLayout<inotify_event>.alignment)

        for hotfolder in hotfolders {
            let path = Self.fileSystemPath(of: hotfolder.path)
            addWatches(below: path, root: hotfolder, rootPath: path, reportContent: false)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        let descriptor = self.descriptor
        source.setEventHandler { [unowned self] in self.readEvents() }
        source.setCancelHandler { _ = close(descriptor) }
        self.source = source
        source.resume()
    }

    deinit {
        invalidate()
        unsafe buffer.deallocate()
    }

    func invalidate() {
        guard let source else { return }
        self.source = nil
        source.cancel()
        // A running event handler finishes before this returns; none starts after the cancel.
        queue.sync {}
    }

    // MARK: Watches

    /// Watches `path` and, unless descendants are skipped, every directory below it.
    /// - Parameter reportContent: Report everything found as created (for a directory that just appeared).
    private func addWatches(below path: String, root: Hotfolder, rootPath: String, reportContent: Bool) {
        let wd = unsafe inotify_add_watch(descriptor, path, Self.mask)
        guard wd >= 0 else {
            Log.warning("inotify_add_watch failed for \(path): \(Self.lastError())")
            return
        }
        watches[wd] = Watch(root: root, rootPath: rootPath, path: path)

        let isRoot = path == rootPath
        guard isRoot || !filter.skipsSubdirectoryDescendants else { return }
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: path) else { return }
        for entry in entries {
            let child = path + "/" + entry
            let components = Self.components(of: child, below: rootPath)
            guard filter.accepts(components) else { continue }
            if reportContent {
                publish(.created(URL(fileURLWithPath: child)), to: root, key: child)
            }
            if !filter.skipsSubdirectoryDescendants, Self.isDirectory(child) {
                addWatches(below: child, root: root, rootPath: rootPath, reportContent: reportContent)
            }
        }
    }

    /// Drops the watches of a directory that was moved away, and of everything below it.
    private func removeWatches(below path: String) {
        for (wd, watch) in watches where watch.path == path || watch.path.hasPrefix(path + "/") {
            inotify_rm_watch(descriptor, wd)
            watches[wd] = nil
        }
    }

    // MARK: Events

    private func readEvents() {
        while true {
            let count = unsafe read(descriptor, buffer.baseAddress, Self.bufferSize)
            guard count > 0 else { return } // EAGAIN: drained
            var offset = 0
            while offset + Self.headerSize <= count {
                let event = unsafe buffer.loadUnaligned(fromByteOffset: offset, as: inotify_event.self)
                let nameStart = offset + Self.headerSize
                let name = event.len > 0
                    ? unsafe String(cString: buffer.baseAddress!.advanced(by: nameStart).assumingMemoryBound(to: CChar.self))
                    : ""
                handle(wd: event.wd, mask: event.mask, name: name)
                offset = nameStart + Int(event.len)
            }
        }
    }

    private func handle(wd: Int32, mask: UInt32, name: String) {
        func has(_ flag: Int32) -> Bool { mask & UInt32(flag) != 0 }

        if wd == -1, has(Int32(IN_Q_OVERFLOW)) {
            Log.warning("inotify queue overflow: changes were lost.")
            return
        }
        if has(Int32(IN_IGNORED)) {
            watches[wd] = nil
            return
        }
        guard let watch = watches[wd], !name.isEmpty else { return }

        let path = watch.path + "/" + name
        guard filter.accepts(Self.components(of: path, below: watch.rootPath)) else { return }
        let url = URL(fileURLWithPath: path)
        let isDirectory = has(Int32(IN_ISDIR))

        if has(Int32(IN_CREATE)) || has(Int32(IN_MOVED_TO)) {
            publish(.created(url), to: watch.root, key: path)
            if isDirectory, !filter.skipsSubdirectoryDescendants {
                addWatches(below: path, root: watch.root, rootPath: watch.rootPath, reportContent: true)
            }
        } else if has(Int32(IN_DELETE)) || has(Int32(IN_MOVED_FROM)) {
            publish(.deleted(url), to: watch.root, key: path)
            if isDirectory, has(Int32(IN_MOVED_FROM)) {
                removeWatches(below: path)
            }
        } else if has(Int32(IN_MODIFY)) || has(Int32(IN_ATTRIB)) {
            publish(.modified(url), to: watch.root, key: path)
        }
    }

    private func publish(_ change: Change, to hotfolder: Hotfolder, key: String) {
        guard throttle.admits(change, key: key) else { return }
        sink.publish(change, to: hotfolder)
    }

    // MARK: Paths

    static func fileSystemPath(of url: URL) -> String {
        var path = url.standardizedFileURL.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    private static func components(of path: String, below rootPath: String) -> [Substring] {
        path.dropFirst(rootPath.count).split(separator: "/")
    }

    private static func isDirectory(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private static func lastError() -> String {
        unsafe String(cString: strerror(errno))
    }
}
#endif
