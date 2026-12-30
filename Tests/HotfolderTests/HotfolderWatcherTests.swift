//
//  HotfolderWatcherTests.swift
//  Hotfolder
//
//  End-to-end tests against the real file system, with the backend of the current platform.
//  They share `HotfolderWatcher.shared` and therefore run one after another.
//

#if canImport(Combine)
import Combine
#endif
import Foundation
@testable import Hotfolder
import Testing

@Suite("HotfolderWatcher", .serialized)
struct HotfolderWatcherTests {
    // MARK: Delivery

    @Test("Delivers created, modified and deleted")
    func createModifyDelete() async throws {
        try await withWatchedFolder { folder, recorder in
            let file = folder.appending(component: "note.txt")
            try Data("a".utf8).write(to: file)
            try await recorder.waitFor(.created(file))

            try await Task.sleep(for: .milliseconds(400)) // beyond the latency, so it is not coalesced
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data("b".utf8))
            try handle.close()
            try await recorder.waitFor(.modified(file))

            try FileManager.default.removeItem(at: file)
            try await recorder.waitFor(.deleted(file))
        }
    }

    @Test("Reports phantom changes: created and deleted within one interval (#11)")
    func phantomChange() async throws {
        // A long interval: polling would have compared two identical snapshots and seen nothing.
        try await withWatchedFolder(watchInterval: 2.0) { folder, recorder in
            let file = folder.appending(component: "phantom.tmp")
            try Data("short-lived".utf8).write(to: file)
            try FileManager.default.removeItem(at: file)

            try await recorder.waitFor(.deleted(file))
            let changes = recorder.changes(of: file)
            #expect(changes.first == .created(file), "got \(changes)")
            #expect(changes.last == .deleted(file), "got \(changes)")
        }
    }

    @Test("Skips hidden files")
    func hiddenFiles() async throws {
        try await withWatchedFolder(options: [.skipsHiddenFiles]) { folder, recorder in
            try Data().write(to: folder.appending(component: ".hidden"))
            try FileManager.default.createDirectory(at: folder.appending(component: ".cache"), withIntermediateDirectories: true)
            try Data().write(to: folder.appending(component: ".cache").appending(component: "inside.txt"))
            let visible = folder.appending(component: "visible.txt")
            try Data().write(to: visible)

            try await recorder.waitFor(.created(visible))
            try await Task.sleep(for: .milliseconds(300))
            let names = recorder.all.map(\.url.lastPathComponent)
            #expect(!names.contains(".hidden"), "got \(names)")
            #expect(!names.contains(".cache"), "got \(names)")
            #expect(!names.contains("inside.txt"), "got \(names)")
        }
    }

    @Test("Watches folders created later, including what was written into them right away")
    func newSubfolder() async throws {
        try await withWatchedFolder { folder, recorder in
            let nested = folder.appending(component: "Invoices").appending(component: "2026")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            let early = nested.appending(component: "early.pdf")
            try Data("x".utf8).write(to: early)
            try await recorder.waitFor(.created(early))

            try await Task.sleep(for: .milliseconds(300))
            let late = nested.appending(component: "late.pdf")
            try Data("y".utf8).write(to: late)
            try await recorder.waitFor(.created(late))
        }
    }

    @Test("Ignores subfolder content with skipsSubdirectoryDescendants")
    func skipsDescendants() async throws {
        let sub = "sub"
        try await withWatchedFolder(options: [.skipsSubdirectoryDescendants], prepare: { folder in
            try FileManager.default.createDirectory(at: folder.appending(component: sub), withIntermediateDirectories: true)
        }) { folder, recorder in
            try Data().write(to: folder.appending(component: sub).appending(component: "deep.txt"))
            let top = folder.appending(component: "top.txt")
            try Data().write(to: top)

            try await recorder.waitFor(.created(top))
            try await Task.sleep(for: .milliseconds(300))
            #expect(!recorder.all.contains { $0.url.lastPathComponent == "deep.txt" }, "got \(recorder.all)")
        }
    }

    @Test("Reports a rename as the old item gone and the new one there")
    func rename() async throws {
        try await withWatchedFolder { folder, recorder in
            let old = folder.appending(component: "draft.txt")
            let new = folder.appending(component: "final.txt")
            try Data("text".utf8).write(to: old)
            try await recorder.waitFor(.created(old))
            try await Task.sleep(for: .milliseconds(400))

            try FileManager.default.moveItem(at: old, to: new)
            try await recorder.waitFor(.deleted(old))
            try await recorder.waitFor { $0 == .created(new) || $0 == .modified(new) }
        }
    }

    // MARK: Debouncing

    @Test("With debouncing, an item created and deleted right away is not reported")
    func debounceDropsShortLivedItem() async throws {
        try await withWatchedFolder(debounceInterval: 0.5) { folder, recorder in
            let temporary = folder.appending(component: "save.tmp")
            try Data("draft".utf8).write(to: temporary)
            try FileManager.default.removeItem(at: temporary)
            let kept = folder.appending(component: "kept.txt")
            try Data("x".utf8).write(to: kept)

            try await recorder.waitFor(.created(kept))
            try await Task.sleep(for: .milliseconds(700))
            #expect(recorder.changes(of: temporary).isEmpty, "got \(recorder.all)")
        }
    }

    @Test("With debouncing, a change arrives after the interval")
    func debounceDelays() async throws {
        try await withWatchedFolder(debounceInterval: 1.0) { folder, recorder in
            let file = folder.appending(component: "late.txt")
            try Data("x".utf8).write(to: file)
            try await Task.sleep(for: .milliseconds(400))
            #expect(recorder.changes(of: file).isEmpty, "got \(recorder.all)")
            try await recorder.waitFor(.created(file))
        }
    }

    @Test("With debouncing, replacing an item is reported as modified")
    func debounceReplace() async throws {
        let name = "report.pdf"
        try await withWatchedFolder(debounceInterval: 0.5, prepare: { folder in
            try Data("v1".utf8).write(to: folder.appending(component: name))
        }) { folder, recorder in
            let file = folder.appending(component: name)
            try FileManager.default.removeItem(at: file)
            try Data("v2".utf8).write(to: file)

            try await recorder.waitFor { $0 == .modified(file) }
            try await Task.sleep(for: .milliseconds(300))
            #expect(recorder.changes(of: file) == [.modified(file)], "got \(recorder.all)")
        }
    }

    // MARK: Batches

    @Test("Many new items arrive as one batch")
    func batchOfNewItems() async throws {
        try await withWatchedFolder { folder, recorder in
            let batches = Locked<[[Change]]>([])
            let stream = recorder.hotfolder.changes(settlingFor: .milliseconds(600)) { change in
                if case .created = change { true } else { false }
            }
            let task = Task { for await batch in stream { batches.withLock { $0.append(batch) } } }
            defer { task.cancel() }

            for index in 0..<20 {
                try Data("x".utf8).write(to: folder.appending(component: "\(index).txt"))
                try await Task.sleep(for: .milliseconds(20))
            }
            try await Task.sleep(for: .milliseconds(1_800))
            #expect(batches.withLock { $0.map(\.count) } == [20], "got \(batches.withLock { $0 })")
        }
    }

    @Test("Replacing an item is reported the same way every time")
    func replaceTwice() async throws {
        try await withWatchedFolder(watchInterval: 0.3) { folder, recorder in
            let item = folder.appending(component: "Project")
            try FileManager.default.createDirectory(at: item, withIntermediateDirectories: false)
            try await recorder.waitFor(.created(item))
            for round in 1...2 {
                try await Task.sleep(for: .milliseconds(600))
                try FileManager.default.removeItem(at: item)
                try FileManager.default.createDirectory(at: item, withIntermediateDirectories: false)
                try await Task.sleep(for: .milliseconds(900))
                let changes = recorder.changes(of: item)
                #expect(changes.filter { $0 == .deleted(item) }.count == round, "got \(changes)")
                #expect(changes.filter { $0 == .created(item) }.count == round + 1, "got \(changes)")
            }
        }
    }

    // MARK: Several Hotfolders

    @Test("Adding and removing a Hotfolder doesn't lose changes in the others")
    func otherHotfoldersKeepTheirChanges() async throws {
        try await withWatchedFolder(watchInterval: 0.3) { folder, recorder in
            let watcher = HotfolderWatcher.shared
            let other = Hotfolder(at: Self.makeTemporaryFolder())
            defer { Self.cleanUp([other]) }

            var files: [URL] = []
            for index in 0..<60 {
                let file = folder.appending(component: "\(index).txt")
                try Data("x".utf8).write(to: file)
                files.append(file)
                if index % 20 == 5 { _ = try await watcher.add(other).get() }
                if index % 20 == 15 { await watcher.remove(other) }
                try await Task.sleep(for: .milliseconds(20))
            }
            try await Task.sleep(for: .milliseconds(1_000))
            let missing = files.filter { !recorder.changes(of: $0).contains(.created($0)) }
            #expect(missing.isEmpty, "\(missing.count) of \(files.count) are missing")
        }
    }

    #if !os(Windows)
    @Test("Changes in a nested Hotfolder belong to it as long as it is watched")
    func nestedHotfolder() async throws {
        try await withWatchedFolder(prepare: { folder in
            try FileManager.default.createDirectory(at: folder.appending(component: "Inner"), withIntermediateDirectories: false)
        }) { folder, recorder in
            let watcher = HotfolderWatcher.shared
            let inner = Hotfolder(at: folder.appending(component: "Inner"))
            let innerRecorder = ChangeRecorder(inner)
            defer { innerRecorder.stop() }
            func write(_ name: String) throws -> URL {
                let file = inner.path.appending(component: name)
                try Data("x".utf8).write(to: file)
                return file
            }

            try await recorder.waitFor(.created(try write("before.txt")))
            _ = try await watcher.add(inner).get()
            try await Task.sleep(for: .milliseconds(300))

            let nested = try write("nested.txt")
            try await innerRecorder.waitFor(.created(nested))
            try await Task.sleep(for: .milliseconds(300))
            #expect(recorder.changes(of: nested).isEmpty, "got \(recorder.all)")

            await watcher.remove(inner)
            try await recorder.waitFor(.created(try write("after.txt")))
        }
    }
    #endif

    // MARK: Watcher state

    @Test("Refuses more Hotfolders than configured")
    func maxHotfolderCount() async throws {
        let watcher = HotfolderWatcher.shared
        await watcher.stop()
        try await watcher.setup(try WatcherConfig(maxHotfolderCount: 1))
        let first = Hotfolder(at: Self.makeTemporaryFolder())
        let second = Hotfolder(at: Self.makeTemporaryFolder())
        defer { Self.cleanUp([first, second]) }

        #expect(try await watcher.add(first).get())
        await #expect(throws: (any Error).self) { try await watcher.add(second).get() }
        await watcher.remove(first)
    }

    @Test("Creates a missing Hotfolder")
    func createsMissingFolder() async throws {
        let watcher = HotfolderWatcher.shared
        await watcher.stop()
        try await watcher.setup(.default)
        let hotfolder = Hotfolder(at: Self.temporaryFolderURL())
        defer { Self.cleanUp([hotfolder]) }

        #expect(try await watcher.add(hotfolder).get())
        #expect(FileManager.default.fileExists(atPath: hotfolder.path.path(percentEncoded: false)))
        await watcher.remove(hotfolder)
    }

    @Test("Cannot be reconfigured while running")
    func setupWhileRunning() async throws {
        try await withWatchedFolder { _, _ in
            await #expect(throws: (any Error).self) { try await HotfolderWatcher.shared.setup(.default) }
        }
    }

    @Test("Stops when the last Hotfolder is removed")
    func stopsWithoutHotfolders() async throws {
        let watcher = HotfolderWatcher.shared
        await watcher.stop()
        try await watcher.setup(.default)
        let hotfolder = Hotfolder(at: Self.makeTemporaryFolder())
        defer { Self.cleanUp([hotfolder]) }

        await watcher.add(hotfolder)
        #expect(try await watcher.startWatching())
        #expect(await watcher.isRunning)
        await watcher.remove(hotfolder)
        #expect(await !watcher.isRunning)
    }

    #if canImport(Combine)
    @Test("The deprecated Combine subjects still deliver")
    @available(macOS, deprecated: 26)
    func combineSubjects() async throws {
        try await withWatchedFolder { folder, recorder in
            let created = Locked<[URL]>([])
            let subscription = recorder.hotfolder.createSubject.sink { url in created.withLock { $0.append(url) } }
            defer { subscription.cancel() }

            let file = folder.appending(component: "combine.txt")
            try Data().write(to: file)
            try await recorder.waitFor(.created(file))
            #expect(created.withLock { $0.map(\.lastPathComponent) } == ["combine.txt"])
        }
    }
    #endif

    // MARK: Helpers

    /// Watches a new, empty folder for the duration of `body` and removes it afterwards.
    private func withWatchedFolder(
        watchInterval: Double = 0.1,
        debounceInterval: Double = 0,
        options: FileManager.DirectoryEnumerationOptions = [],
        prepare: (URL) throws -> Void = { _ in },
        _ body: (URL, ChangeRecorder) async throws -> Void
    ) async throws {
        let watcher = HotfolderWatcher.shared
        await watcher.stop()
        try await watcher.setup(try WatcherConfig(
            watchInterval: watchInterval, enumerationOptions: options, debounceInterval: debounceInterval
        ))

        let folder = Self.makeTemporaryFolder()
        try prepare(folder)
        let hotfolder = Hotfolder(at: folder)
        let recorder = ChangeRecorder(hotfolder)
        defer {
            recorder.stop()
            Self.cleanUp([hotfolder])
        }

        _ = try await watcher.add(hotfolder).get()
        try await watcher.startWatching()
        // FSEvents needs a moment until the stream delivers; inotify and Windows are ready at once.
        try await Task.sleep(for: .milliseconds(300))

        do {
            try await body(folder, recorder)
        } catch {
            await watcher.remove(hotfolder)
            throw error
        }
        await watcher.remove(hotfolder)
    }

    private static func temporaryFolderURL() -> URL {
        FileManager.default.temporaryDirectory.appending(component: "Hotfolder Test \(UUID().uuidString)")
    }

    private static func makeTemporaryFolder() -> URL {
        let url = temporaryFolderURL()
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func cleanUp(_ hotfolders: [Hotfolder]) {
        for hotfolder in hotfolders {
            try? FileManager.default.removeItem(at: hotfolder.path)
        }
    }
}

/// Collects the changes of a Hotfolder and waits for expected ones.
///
/// URLs are compared by their path below the Hotfolder: FSEvents reports resolved paths
/// (`/private/var/…` for `/var/…`), the other backends the path as watched.
final class ChangeRecorder: Sendable {
    let hotfolder: Hotfolder
    private let received = Locked<[Change]>([])
    private let task: Task<Void, Never>

    init(_ hotfolder: Hotfolder) {
        self.hotfolder = hotfolder
        let stream = hotfolder.changes
        let received = self.received
        task = Task {
            for await change in stream {
                received.withLock { $0.append(change) }
            }
        }
    }

    var all: [Change] { received.withLock { $0 } }

    func stop() { task.cancel() }

    /// The changes of one item, in order, with URLs below the Hotfolder's path as given.
    func changes(of url: URL) -> [Change] {
        all.filter { relativePath($0.url) == relativePath(url) }.map(normalized)
    }

    func waitFor(_ expected: Change, timeout: Duration = .seconds(5)) async throws {
        try await waitFor(timeout: timeout) { [self] change in
            sameKind(change, expected) && relativePath(change.url) == relativePath(expected.url)
        }
    }

    func waitFor(timeout: Duration = .seconds(5), _ matches: @Sendable (Change) -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if all.contains(where: { matches(normalized($0)) }) { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("Timed out. Received: \(all)")
        throw CancellationError()
    }

    /// The change with its URL rebuilt below the Hotfolder's path as given, for comparisons with `==`.
    private func normalized(_ change: Change) -> Change {
        let url = relativePath(change.url).split(separator: "/")
            .reduce(hotfolder.path) { $0.appending(component: String($1)) }
        switch change {
        case .created: return .created(url)
        case .modified: return .modified(url)
        case .deleted: return .deleted(url)
        }
    }

    private func relativePath(_ url: URL) -> String {
        let folder = hotfolder.path.lastPathComponent
        let components = url.standardizedFileURL.pathComponents
        guard let index = components.lastIndex(of: folder) else { return url.path(percentEncoded: false) }
        return components[(index + 1)...].joined(separator: "/")
    }

    private func sameKind(_ lhs: Change, _ rhs: Change) -> Bool {
        switch (lhs, rhs) {
        case (.created, .created), (.modified, .modified), (.deleted, .deleted): true
        default: false
        }
    }
}
