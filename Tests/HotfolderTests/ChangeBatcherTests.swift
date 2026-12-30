//
//  ChangeBatcherTests.swift
//  Hotfolder
//

import Foundation
import Testing
@testable import Hotfolder

@Suite("Changes in batches")
struct ChangeBatcherTests {
    let hotfolder = Hotfolder(at: URL(fileURLWithPath: "/hot"))

    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/hot/" + name) }

    @Test("Changes that follow each other are one batch, in order and unmerged")
    func oneBatch() async throws {
        let received = collect(hotfolder.changes(settlingFor: .milliseconds(300)))
        let changes: [Change] = [.created(url("a")), .modified(url("a")), .created(url("b")), .deleted(url("a"))]
        for change in changes {
            hotfolder.publish(change: change)
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(received.withLock { $0 }.isEmpty)
        try await Task.sleep(for: .milliseconds(600))
        #expect(received.withLock { $0 } == [changes])
    }

    @Test("After a pause a new batch begins")
    func twoBatches() async throws {
        let received = collect(hotfolder.changes(settlingFor: .milliseconds(150)))
        for name in ["a", "b"] {
            hotfolder.publish(change: .created(url(name)))
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(received.withLock { $0 } == [[.created(url("a"))], [.created(url("b"))]])
    }

    @Test("A folder that never settles is reported at the limit")
    func limit() async throws {
        let received = collect(hotfolder.changes(settlingFor: .milliseconds(400), atMost: .milliseconds(700)))
        for index in 0..<15 {
            hotfolder.publish(change: .modified(url("\(index)")))
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!received.withLock { $0 }.isEmpty)
        try await Task.sleep(for: .milliseconds(900))
        #expect(received.withLock { $0.flatMap(\.self) }.count == 15)
    }

    @Test("Filtered changes are dropped and don't prolong the wait")
    func filter() async throws {
        let received = collect(hotfolder.changes(settlingFor: .milliseconds(300), atMost: .seconds(60)) {
            $0.url.lastPathComponent == "a"
        })
        hotfolder.publish(change: .created(url("a")))
        for _ in 0..<10 {
            hotfolder.publish(change: .modified(url("noise")))
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(received.withLock { $0 } == [[.created(url("a"))]])
    }

    @Test("Several Hotfolders share a batch")
    func severalHotfolders() async throws {
        let other = Hotfolder(at: URL(fileURLWithPath: "/other"))
        let received = collect(Hotfolder.changes(in: [hotfolder, other], settlingFor: .milliseconds(200)))
        let moved = URL(fileURLWithPath: "/other/a")
        hotfolder.publish(change: .deleted(url("a")))
        other.publish(change: .created(moved))
        try await Task.sleep(for: .milliseconds(600))
        #expect(received.withLock { $0 } == [[.deleted(url("a")), .created(moved)]])
    }

    @Test("Batches don't affect who reads every change at once")
    func independentOfChanges() async throws {
        let single = Locked<[Change]>([])
        let stream = hotfolder.changes
        Task { for await change in stream { single.withLock { $0.append(change) } } }
        let batches = collect(hotfolder.changes(settlingFor: .seconds(30)))
        hotfolder.publish(change: .created(url("a")))
        try await Task.sleep(for: .milliseconds(200))
        #expect(single.withLock { $0 } == [.created(url("a"))])
        #expect(batches.withLock { $0 }.isEmpty)
    }

    private func collect(_ stream: AsyncStream<[Change]>) -> Locked<[[Change]]> {
        let received = Locked<[[Change]]>([])
        Task { for await batch in stream { received.withLock { $0.append(batch) } } }
        return received
    }
}
