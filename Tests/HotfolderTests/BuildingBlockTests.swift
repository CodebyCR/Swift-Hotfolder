//
//  BuildingBlockTests.swift
//  Hotfolder
//
//  The platform-independent pieces of the backends, without touching the file system.
//

import Foundation
@testable import Hotfolder
import Testing

@Suite("PathFilter")
struct PathFilterTests {
    @Test("Accepts everything without options")
    func noOptions() {
        let filter = PathFilter([])
        #expect(filter.accepts(["a.txt"]))
        #expect(filter.accepts([".hidden"]))
        #expect(filter.accepts(["sub", "b.txt"]))
        #expect(!filter.accepts([String]()))
    }

    @Test("Skips hidden files and items in hidden folders")
    func hidden() {
        let filter = PathFilter([.skipsHiddenFiles])
        #expect(!filter.accepts([".DS_Store"]))
        #expect(!filter.accepts([".git", "config"]))
        #expect(filter.accepts(["sub", "visible.txt"]))
    }

    @Test("Skips subdirectory descendants")
    func descendants() {
        let filter = PathFilter([.skipsSubdirectoryDescendants])
        #expect(filter.accepts(["sub"]))
        #expect(!filter.accepts(["sub", "b.txt"]))
    }
}

@Suite("ModificationThrottle")
struct ModificationThrottleTests {
    let url = URL(fileURLWithPath: "/hot/a.txt")

    @Test("Reports repeated modifications once per window")
    func coalescesModifications() {
        var throttle = ModificationThrottle(latency: 1.0)
        let start = ContinuousClock.now
        func admits(_ change: Change, _ key: String, after milliseconds: Int = 0) -> Bool {
            throttle.admits(change, key: key, now: start + .milliseconds(milliseconds))
        }
        #expect(admits(.modified(url), "a"))
        #expect(!admits(.modified(url), "a", after: 300))
        #expect(admits(.modified(url), "b", after: 300))
        #expect(admits(.modified(url), "a", after: 1100))
    }

    @Test("Writes right after a creation are part of it")
    func createdThenWritten() {
        var throttle = ModificationThrottle(latency: 1.0)
        let start = ContinuousClock.now
        func admits(_ change: Change, _ key: String, after milliseconds: Int = 0) -> Bool {
            throttle.admits(change, key: key, now: start + .milliseconds(milliseconds))
        }
        #expect(admits(.created(url), "a"))
        #expect(!admits(.modified(url), "a", after: 10))
    }

    @Test("Creations and deletions always pass")
    func phantomChangePasses() {
        var throttle = ModificationThrottle(latency: 1.0)
        let start = ContinuousClock.now
        func admits(_ change: Change, _ key: String, after milliseconds: Int = 0) -> Bool {
            throttle.admits(change, key: key, now: start + .milliseconds(milliseconds))
        }
        #expect(admits(.created(url), "a"))
        #expect(admits(.deleted(url), "a"))
        #expect(admits(.created(url), "a"))
        #expect(admits(.modified(url), "a", after: 1100))
    }
}

@Suite("Change and Hotfolder")
struct ValueTypeTests {
    @Test("Change exposes its URL")
    func changeURL() {
        let url = URL(fileURLWithPath: "/hot/a.txt")
        #expect(Change.created(url).url == url)
        #expect(Change.modified(url).url == url)
        #expect(Change.deleted(url).url == url)
    }

    @Test("The path initializer accepts spaces and a tilde")
    func pathInitializer() throws {
        let spaced = try #require(Hotfolder(atPath: "/tmp/My Hot Folder"))
        #expect(spaced.path.isFileURL)
        #expect(spaced.path.lastPathComponent == "My Hot Folder")

        let home = try #require(Hotfolder(atPath: "~/Inbox"))
        let expected = FileManager.default.homeDirectoryForCurrentUser.appending(component: "Inbox")
        #expect(home.path.standardizedFileURL.path(percentEncoded: false).hasPrefix(
            expected.standardizedFileURL.path(percentEncoded: false)
        ))
        #expect(Hotfolder(atPath: "") == nil)
    }

    @Test("Every changes sequence receives every change")
    func broadcast() async {
        let hotfolder = Hotfolder(at: URL(fileURLWithPath: "/hot"))
        let first = hotfolder.changes
        let second = hotfolder.changes
        let url = URL(fileURLWithPath: "/hot/a.txt")
        hotfolder.publish(change: .created(url))
        hotfolder.publish(change: .deleted(url))

        for stream in [first, second] {
            var received: [Change] = []
            for await change in stream {
                received.append(change)
                if received.count == 2 { break }
            }
            #expect(received == [.created(url), .deleted(url)])
        }
    }
}

#if os(macOS)
@Suite("FSEvents flag mapping")
struct FSEventsMappingTests {
    let url = URL(fileURLWithPath: "/hot/a.txt")

    private func flags(_ values: Int...) -> FSEventStreamEventFlags {
        values.reduce(0) { $0 | FSEventStreamEventFlags($1) }
    }

    @Test("A phantom change is reported as created and deleted (#11)")
    func phantomChange() {
        let changes = FSEventsBackend.changes(
            for: url,
            flags: flags(kFSEventStreamEventFlagItemCreated, kFSEventStreamEventFlagItemModified, kFSEventStreamEventFlagItemRemoved),
            exists: false, seen: false, preexisting: { false }
        )
        #expect(changes == [.created(url), .deleted(url)])
    }

    @Test("A new item is created, a known one modified")
    func createdThenModified() {
        let created = flags(kFSEventStreamEventFlagItemCreated)
        #expect(FSEventsBackend.changes(for: url, flags: created, exists: true, seen: false, preexisting: { false }) == [.created(url)])
        let cumulative = flags(kFSEventStreamEventFlagItemCreated, kFSEventStreamEventFlagItemModified)
        #expect(FSEventsBackend.changes(for: url, flags: cumulative, exists: true, seen: true, preexisting: { false }) == [.modified(url)])
    }

    @Test("An older item moved in place is modified")
    func preexisting() {
        let renamed = flags(kFSEventStreamEventFlagItemRenamed)
        #expect(FSEventsBackend.changes(for: url, flags: renamed, exists: true, seen: false, preexisting: { true }) == [.modified(url)])
    }

    @Test("An item that existed before the stream is deleted")
    func deletedPreexisting() {
        let removed = flags(kFSEventStreamEventFlagItemRemoved)
        #expect(FSEventsBackend.changes(for: url, flags: removed, exists: false, seen: false, preexisting: { true }) == [.deleted(url)])
    }

    @Test("An item replaced within one window is deleted and created (coalesced flags)")
    func replaced() {
        let replaced = flags(kFSEventStreamEventFlagItemRemoved, kFSEventStreamEventFlagItemCreated)
        #expect(FSEventsBackend.changes(for: url, flags: replaced, exists: true, seen: false, preexisting: { false })
            == [.deleted(url), .created(url)])
        // The removal was reported already: the flag is history, the item is just new.
        #expect(FSEventsBackend.changes(for: url, flags: replaced, exists: true, seen: false, reportedGone: true, preexisting: { false })
            == [.created(url)])
        // The same for an item that was reported before, if it is another one now.
        #expect(FSEventsBackend.changes(for: url, flags: replaced, exists: true, seen: true, isOtherItem: true, preexisting: { false })
            == [.deleted(url), .created(url)])
        #expect(FSEventsBackend.changes(for: url, flags: replaced, exists: true, seen: true, preexisting: { false })
            == [.modified(url)])
        // An atomic save moves a new file onto the old one.
        let saved = flags(kFSEventStreamEventFlagItemRenamed, kFSEventStreamEventFlagItemCreated)
        #expect(FSEventsBackend.changes(for: url, flags: saved, exists: true, seen: true, isOtherItem: true, preexisting: { false })
            == [.modified(url)])
        // With debouncing this becomes one modification.
        #expect(Debouncer.merge(.deleted(url), .created(url)) == .modified(url))
    }

    @Test("Symlinks are resolved like FSEvents reports them")
    func canonicalPath() {
        #expect(FSEventsBackend.canonicalPath("/tmp") == "/private/tmp")
    }
}
#endif
