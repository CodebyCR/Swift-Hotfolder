//
//  ReadDirectoryChangesBackend.swift
//  Hotfolder
//
//  ReadDirectoryChangesW-based file system notifications for a set of Hotfolders (Windows).
//

#if os(Windows)
import Dispatch
import Foundation
import WinSDK

/// One thread per Hotfolder, each waiting on `ReadDirectoryChangesW` with overlapped I/O.
///
/// Windows watches a whole tree with one handle and reports every change as its own record
/// (added, removed, modified, renamed from, renamed to), so no bookkeeping of directories is needed.
@safe final class ReadDirectoryChangesBackend: WatchBackend, @unchecked Sendable {
    private static let bufferSize: DWORD = 64 * 1024
    // FILE_NOTIFY_CHANGE_FILE_NAME | DIR_NAME | ATTRIBUTES | SIZE | LAST_WRITE | CREATION
    private static let notifyFilter: DWORD = 0x01 | 0x02 | 0x04 | 0x08 | 0x10 | 0x40
    private static let errorNotifyEnumDir: DWORD = 1022 // ERROR_NOTIFY_ENUM_DIR: the buffer overflowed

    /// Signalled by `invalidate()`; every watching thread waits on it next to its I/O.
    private let stopEvent: HANDLE
    private let running = DispatchGroup()
    private let invalidated = Locked(false)

    init(
        hotfolders: Set<Hotfolder>,
        latency: Double,
        options: FileManager.DirectoryEnumerationOptions,
        sink: any ChangeSink
    ) throws {
        guard let stopEvent = CreateEventW(nil, true, false, nil) else {
            throw HotfolderWatcherError.eventStreamCantBeStarted("CreateEventW failed: \(GetLastError())")
        }
        unsafe self.stopEvent = stopEvent

        let filter = PathFilter(options)
        var directories: [(Hotfolder, DirectoryHandle)] = []
        for hotfolder in hotfolders {
            guard let directory = Self.openDirectory(hotfolder.path) else {
                // `deinit` still runs (every property is set) and closes the stop event.
                for (_, opened) in directories { unsafe _ = CloseHandle(opened.raw) }
                throw HotfolderWatcherError.eventStreamCantBeStarted(
                    "The Hotfolder \(hotfolder.path.path(percentEncoded: false)) can't be opened: \(GetLastError())"
                )
            }
            directories.append((hotfolder, directory))
        }

        for (hotfolder, directory) in directories {
            let watcher = unsafe DirectoryWatcher(
                hotfolder: hotfolder,
                directory: directory.raw,
                stopEvent: stopEvent,
                filter: filter,
                throttle: ModificationThrottle(latency: latency),
                sink: sink
            )
            running.enter()
            let thread = Thread { [running] in
                watcher.run()
                running.leave()
            }
            thread.name = "Swift-Hotfolder.ReadDirectoryChanges"
            thread.start()
        }
    }

    deinit {
        invalidate()
        unsafe _ = CloseHandle(stopEvent)
    }

    func invalidate() {
        let first = invalidated.withLock { done in
            defer { done = true }
            return !done
        }
        guard first else { return }
        unsafe _ = SetEvent(stopEvent)
        running.wait()
    }

    /// An open directory handle; closed by the thread that watches it.
    @safe private struct DirectoryHandle: @unchecked Sendable {
        let raw: HANDLE
    }

    private static func openDirectory(_ url: URL) -> DirectoryHandle? {
        let path = unsafe url.withUnsafeFileSystemRepresentation { unsafe String(cString: $0!) }
        let handle = unsafe path.withCString(encodedAs: UTF16.self) { name in
            unsafe CreateFileW(
                name,
                DWORD(FILE_LIST_DIRECTORY),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OVERLAPPED),
                nil
            )
        }
        guard let handle = unsafe handle, unsafe handle != HANDLE(bitPattern: -1) else { return nil }
        return unsafe DirectoryHandle(raw: handle)
    }

    /// Watches one Hotfolder on its own thread until the stop event is signalled.
    @safe private final class DirectoryWatcher: @unchecked Sendable {
        let hotfolder: Hotfolder
        let directory: HANDLE
        let stopEvent: HANDLE
        let filter: PathFilter
        var throttle: ModificationThrottle
        let sink: any ChangeSink

        init(
            hotfolder: Hotfolder,
            directory: HANDLE,
            stopEvent: HANDLE,
            filter: PathFilter,
            throttle: ModificationThrottle,
            sink: any ChangeSink
        ) {
            self.hotfolder = hotfolder
            unsafe self.directory = directory
            unsafe self.stopEvent = stopEvent
            self.filter = filter
            self.throttle = throttle
            self.sink = sink
        }

        func run() {
            defer { unsafe _ = CloseHandle(directory) }
            guard let ioEvent = CreateEventW(nil, true, false, nil) else {
                Log.error("CreateEventW failed: \(GetLastError())")
                return
            }
            defer { unsafe _ = CloseHandle(ioEvent) }

            let buffer = UnsafeMutableRawPointer.allocate(
                byteCount: Int(ReadDirectoryChangesBackend.bufferSize),
                alignment: MemoryLayout<DWORD>.alignment
            )
            defer { unsafe buffer.deallocate() }

            var overlapped = unsafe OVERLAPPED()
            unsafe overlapped.hEvent = ioEvent
            let watchSubtree = !filter.skipsSubdirectoryDescendants

            while true {
                unsafe _ = ResetEvent(ioEvent)
                guard unsafe ReadDirectoryChangesW(
                    directory, buffer, ReadDirectoryChangesBackend.bufferSize, watchSubtree,
                    ReadDirectoryChangesBackend.notifyFilter, nil, &overlapped, nil
                ) else {
                    Log.error("ReadDirectoryChangesW failed: \(GetLastError())")
                    return
                }

                var handles: [HANDLE?] = unsafe [ioEvent, stopEvent]
                let signalled = unsafe WaitForMultipleObjects(2, &handles, false, DWORD.max)
                if signalled != DWORD(WAIT_OBJECT_0) {
                    // Stopped (or the wait failed): cancel the pending read and wait until it is gone,
                    // because it writes into `buffer` and `overlapped`.
                    var ignored: DWORD = 0
                    unsafe _ = CancelIoEx(directory, &overlapped)
                    unsafe _ = GetOverlappedResult(directory, &overlapped, &ignored, true)
                    return
                }

                var transferred: DWORD = 0
                guard unsafe GetOverlappedResult(directory, &overlapped, &transferred, false) else {
                    let error = GetLastError()
                    if error == ReadDirectoryChangesBackend.errorNotifyEnumDir {
                        Log.warning("ReadDirectoryChangesW buffer overflow: changes were lost.")
                        continue
                    }
                    Log.error("ReadDirectoryChangesW failed: \(error)")
                    return
                }
                guard transferred > 0 else {
                    Log.warning("ReadDirectoryChangesW buffer overflow: changes were lost.")
                    continue
                }
                unsafe handleRecords(in: UnsafeRawBufferPointer(start: buffer, count: Int(transferred)))
            }
        }

        /// Walks the FILE_NOTIFY_INFORMATION records:
        /// NextEntryOffset (DWORD), Action (DWORD), FileNameLength in bytes (DWORD), FileName (UTF-16).
        private func handleRecords(in records: UnsafeRawBufferPointer) {
            var offset = 0
            while offset + 12 <= records.count {
                let next = unsafe records.loadUnaligned(fromByteOffset: offset, as: DWORD.self)
                let action = unsafe records.loadUnaligned(fromByteOffset: offset + 4, as: DWORD.self)
                let nameLength = Int(unsafe records.loadUnaligned(fromByteOffset: offset + 8, as: DWORD.self))
                let nameStart = offset + 12
                guard nameStart + nameLength <= records.count else { return }

                let units = (0..<(nameLength / 2)).map { index in
                    unsafe records.loadUnaligned(fromByteOffset: nameStart + index * 2, as: UInt16.self)
                }
                handle(action: action, relativePath: String(decoding: units, as: UTF16.self))

                guard next > 0 else { return }
                offset += Int(next)
            }
        }

        private func handle(action: DWORD, relativePath: String) {
            let components = relativePath.split(whereSeparator: { $0 == "\\" || $0 == "/" })
            guard filter.accepts(components) else { return }
            let url = components.reduce(hotfolder.path) { $0.appending(component: String($1)) }
            if filter.skipsHiddenFiles, Self.isHidden(url) { return }

            let change: Change
            switch action {
            case 1, 5: change = .created(url)   // FILE_ACTION_ADDED, FILE_ACTION_RENAMED_NEW_NAME
            case 2, 4: change = .deleted(url)   // FILE_ACTION_REMOVED, FILE_ACTION_RENAMED_OLD_NAME
            case 3: change = .modified(url)     // FILE_ACTION_MODIFIED
            default: return
            }
            guard throttle.admits(change, key: relativePath.lowercased()) else { return }
            sink.publish(change, to: hotfolder)
        }

        /// Windows marks hidden items with an attribute instead of a leading dot.
        private static func isHidden(_ url: URL) -> Bool {
            (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == true
        }
    }
}
#endif
