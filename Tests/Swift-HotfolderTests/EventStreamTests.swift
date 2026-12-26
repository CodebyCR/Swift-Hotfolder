//
//  EventStreamTests.swift
//  Swift-Hotfolder
//
//  FSEvents delivery: the async `changes` sequence, hidden files and the path initializer.
//

@testable import Swift_Hotfolder
import XCTest

final class EventStreamTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appending(component: "Hotfolder EventStream \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let watcher = HotfolderWatcher.shared
        await watcher.stop()
        let config = try XCTUnwrap(try WatcherConfig(watchInterval: 0.1, enumerationOptions: [.skipsHiddenFiles]))
        try await watcher.setup(config)
    }

    override func tearDown() async throws {
        await HotfolderWatcher.shared.stop()
        try? FileManager.default.removeItem(at: directory)
    }

    func testChangesSequenceDeliversCreateModifyDelete() async throws {
        let hotfolder = Hotfolder(at: directory)
        let file = directory.appending(component: "note.txt")
        let watcher = HotfolderWatcher.shared
        await watcher.add(hotfolder)
        try await watcher.startWatching()

        let received = Task {
            var kinds: [String] = []
            for await change in hotfolder.changes {
                switch change {
                case .created(let url) where url.lastPathComponent == "note.txt": kinds.append("created")
                case .modified(let url) where url.lastPathComponent == "note.txt": kinds.append("modified")
                case .deleted(let url) where url.lastPathComponent == "note.txt": kinds.append("deleted")
                default: continue
                }
                if kinds.last == "deleted" { break }
            }
            return kinds
        }

        try await Task.sleep(for: .milliseconds(300))
        try Data("a".utf8).write(to: file)
        try await Task.sleep(for: .milliseconds(500))
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("b".utf8))
        try handle.close()
        try await Task.sleep(for: .milliseconds(500))
        try FileManager.default.removeItem(at: file)

        let kinds = try await withTimeout(seconds: 5) { await received.value }
        XCTAssertEqual(kinds.first, "created")
        XCTAssertTrue(kinds.contains("modified"), "got \(kinds)")
        XCTAssertEqual(kinds.last, "deleted")
        await watcher.remove(hotfolder)
    }

    func testHiddenFilesAreSkipped() async throws {
        let hotfolder = Hotfolder(at: directory)
        let watcher = HotfolderWatcher.shared
        await watcher.add(hotfolder)
        try await watcher.startWatching()

        let first = Task {
            for await change in hotfolder.changes {
                if case .created(let url) = change { return url.lastPathComponent }
            }
            return ""
        }

        try await Task.sleep(for: .milliseconds(300))
        try Data().write(to: directory.appending(component: ".hidden"))
        try await Task.sleep(for: .milliseconds(400))
        try Data().write(to: directory.appending(component: "visible"))

        let name = try await withTimeout(seconds: 5) { await first.value }
        XCTAssertEqual(name, "visible")
        await watcher.remove(hotfolder)
    }

    func testPathInitializerAcceptsSpacesAndTilde() throws {
        let spaced = try XCTUnwrap(Hotfolder(atPath: "/tmp/My Hot Folder"))
        XCTAssertTrue(spaced.path.isFileURL)
        XCTAssertEqual(spaced.path.path, "/tmp/My Hot Folder")

        let home = try XCTUnwrap(Hotfolder(atPath: "~/Inbox"))
        XCTAssertEqual(home.path.path, FileManager.default.homeDirectoryForCurrentUser.appending(component: "Inbox").path)
        XCTAssertNil(Hotfolder(atPath: ""))
    }

    func testCanonicalPathResolvesSymlinks() {
        XCTAssertEqual(EventStream.canonicalPath("/tmp"), "/private/tmp")
    }

    // MARK: Helpers

    private func withTimeout<T: Sendable>(seconds: Double, _ body: @escaping @Sendable () async -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { await body() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw CancellationError()
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
}
