//
//  DebouncerTests.swift
//  Swift-Hotfolder
//

import Foundation
@testable import Swift_Hotfolder
import Testing

@Suite("Debouncer")
struct DebouncerTests {
    let url = URL(fileURLWithPath: "/hot/a.txt")

    @Test("Merges the changes of one item to their net effect", arguments: [
        (Change.created(URL(fileURLWithPath: "/hot/a.txt")), Change.deleted(URL(fileURLWithPath: "/hot/a.txt")), nil),
        (.created(URL(fileURLWithPath: "/hot/a.txt")), .modified(URL(fileURLWithPath: "/hot/a.txt")), .created(URL(fileURLWithPath: "/hot/a.txt"))),
        (.deleted(URL(fileURLWithPath: "/hot/a.txt")), .created(URL(fileURLWithPath: "/hot/a.txt")), .modified(URL(fileURLWithPath: "/hot/a.txt"))),
        (.modified(URL(fileURLWithPath: "/hot/a.txt")), .deleted(URL(fileURLWithPath: "/hot/a.txt")), .deleted(URL(fileURLWithPath: "/hot/a.txt"))),
        (.modified(URL(fileURLWithPath: "/hot/a.txt")), .modified(URL(fileURLWithPath: "/hot/a.txt")), .modified(URL(fileURLWithPath: "/hot/a.txt"))),
    ] as [(Change, Change, Change?)])
    func merge(earlier: Change, later: Change, expected: Change?) {
        #expect(Debouncer.merge(earlier, later) == expected)
    }

    @Test("Drops an item that is created and deleted within the interval")
    func dropsShortLivedItem() async throws {
        let hotfolder = Hotfolder(at: URL(fileURLWithPath: "/hot"))
        let received = collect(hotfolder)
        let debouncer = Debouncer(interval: 0.2)

        debouncer.publish(.created(url), to: hotfolder)
        debouncer.publish(.modified(url), to: hotfolder)
        debouncer.publish(.deleted(url), to: hotfolder)
        let other = URL(fileURLWithPath: "/hot/b.txt")
        debouncer.publish(.created(other), to: hotfolder)

        try await Task.sleep(for: .milliseconds(500))
        #expect(received.withLock { $0 } == [.created(other)])
    }

    @Test("Holds a change back for the interval")
    func holdsBack() async throws {
        let hotfolder = Hotfolder(at: URL(fileURLWithPath: "/hot"))
        let received = collect(hotfolder)
        let debouncer = Debouncer(interval: 0.4)

        debouncer.publish(.created(url), to: hotfolder)
        try await Task.sleep(for: .milliseconds(150))
        #expect(received.withLock { $0 }.isEmpty)
        try await Task.sleep(for: .milliseconds(500))
        #expect(received.withLock { $0 } == [.created(url)])
    }

    @Test("A later change of the same item starts a new window")
    func newWindowAfterRelease() async throws {
        let hotfolder = Hotfolder(at: URL(fileURLWithPath: "/hot"))
        let received = collect(hotfolder)
        let debouncer = Debouncer(interval: 0.1)

        debouncer.publish(.created(url), to: hotfolder)
        try await Task.sleep(for: .milliseconds(300))
        debouncer.publish(.deleted(url), to: hotfolder)
        try await Task.sleep(for: .milliseconds(300))
        #expect(received.withLock { $0 } == [.created(url), .deleted(url)])
    }

    @Test("Flush publishes what is held back, in order, and nothing afterwards")
    func flush() async throws {
        let hotfolder = Hotfolder(at: URL(fileURLWithPath: "/hot"))
        let received = collect(hotfolder)
        let debouncer = Debouncer(interval: 10)
        let other = URL(fileURLWithPath: "/hot/b.txt")

        debouncer.publish(.created(url), to: hotfolder)
        debouncer.publish(.deleted(other), to: hotfolder)
        debouncer.flush()
        debouncer.publish(.created(other), to: hotfolder)

        try await Task.sleep(for: .milliseconds(100))
        #expect(received.withLock { $0 } == [.created(url), .deleted(other)])
    }

    private func collect(_ hotfolder: Hotfolder) -> Locked<[Change]> {
        let received = Locked<[Change]>([])
        let stream = hotfolder.changes
        Task {
            for await change in stream {
                received.withLock { $0.append(change) }
            }
        }
        return received
    }
}
