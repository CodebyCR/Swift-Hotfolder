//
//  Nesting.swift
//  Hotfolder
//
//  Hotfolders inside other Hotfolders.
//

import Foundation

/// The watched Hotfolders, to tell which one a change belongs to: the innermost.
final class Nesting: Sendable {
    private let roots = Locked<[Hotfolder: String]>([:])

    #if os(Windows)
    // There every Hotfolder reports everything below it, nested or not.
    func add(_ hotfolder: Hotfolder) {}
    func remove(_ hotfolder: Hotfolder) {}
    func owns(_ hotfolder: Hotfolder, _ url: URL) -> Bool { true }
    #else
    func add(_ hotfolder: Hotfolder) {
        let path = WatchBackends.rootPath(of: hotfolder)
        roots.withLock { $0[hotfolder] = path }
    }

    func remove(_ hotfolder: Hotfolder) {
        roots.withLock { $0[hotfolder] = nil }
    }

    /// False if `url` is inside another Hotfolder that is nested in `hotfolder`.
    /// The nested folder itself still belongs to the outer one.
    func owns(_ hotfolder: Hotfolder, _ url: URL) -> Bool {
        roots.withLock { roots in
            guard roots.count > 1, let own = roots[hotfolder] else { return true }
            var path = url.path(percentEncoded: false)
            while path.count > 1, path.hasSuffix("/") { path.removeLast() }
            return !roots.values.contains { $0.count > own.count && path.hasPrefix($0 + "/") }
        }
    }
    #endif
}

/// Passes on only the changes that belong to the Hotfolder itself.
struct NestingSink: ChangeSink {
    let nesting: Nesting
    let sink: any ChangeSink

    func publish(_ change: Change, to hotfolder: Hotfolder) {
        guard nesting.owns(hotfolder, change.url) else { return }
        sink.publish(change, to: hotfolder)
    }

    func flush() { sink.flush() }
}
