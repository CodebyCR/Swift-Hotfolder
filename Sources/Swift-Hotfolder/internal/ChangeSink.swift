//
//  ChangeSink.swift
//  Hotfolder
//
//  Where the backends deliver their changes: straight to the Hotfolder, or debounced.
//

import Dispatch
import Foundation

protocol ChangeSink: Sendable {
    func publish(_ change: Change, to hotfolder: Hotfolder)
    /// Publishes what is still held back. Nothing is published after this returns.
    func flush()
}

/// Publishes every change at once.
struct ImmediateSink: ChangeSink {
    func publish(_ change: Change, to hotfolder: Hotfolder) {
        hotfolder.publish(change: change)
    }

    func flush() {}
}

/// Holds every change of an item back for `interval` and merges what follows within that time.
///
/// - created, then deleted: nothing (a short-lived item, e.g. the temporary file of an atomic save)
/// - created, then modified: created
/// - deleted, then created: modified (the item was replaced)
/// - modified, then deleted: deleted
///
/// The window starts with the first change of an item and is not extended, so an item that is
/// written continuously is still reported once per interval.
final class Debouncer: ChangeSink, @unchecked Sendable {
    private struct Pending {
        let hotfolder: Hotfolder
        var change: Change
        let generation: Int
    }

    private let interval: Double
    private let queue = DispatchQueue(label: "Swift-Hotfolder.Debouncer")
    // Only touched on `queue`.
    private var pending: [String: Pending] = [:]
    private var generation = 0
    private var flushed = false

    init(interval: Double) {
        self.interval = interval
    }

    func publish(_ change: Change, to hotfolder: Hotfolder) {
        queue.async { self.hold(change, of: hotfolder) }
    }

    func flush() {
        let remaining = queue.sync {
            flushed = true
            defer { pending.removeAll() }
            return pending.values.sorted { $0.generation < $1.generation }
        }
        for item in remaining {
            item.hotfolder.publish(change: item.change)
        }
    }

    private func hold(_ change: Change, of hotfolder: Hotfolder) {
        guard !flushed else { return }
        let key = change.url.standardizedFileURL.path(percentEncoded: false)

        if var existing = pending[key] {
            if let merged = Self.merge(existing.change, change) {
                existing.change = merged
                pending[key] = existing
            } else {
                pending[key] = nil
            }
            return
        }

        generation += 1
        let current = generation
        pending[key] = Pending(hotfolder: hotfolder, change: change, generation: current)
        queue.asyncAfter(deadline: .now() + interval) { [weak self] in
            self?.release(key, generation: current)
        }
    }

    private func release(_ key: String, generation: Int) {
        // A newer entry for the same item has its own timer.
        guard let item = pending[key], item.generation == generation else { return }
        pending[key] = nil
        item.hotfolder.publish(change: item.change)
    }

    /// The net effect of `earlier` followed by `later` on one item, or nil if nothing is left.
    static func merge(_ earlier: Change, _ later: Change) -> Change? {
        let url = later.url
        switch (earlier, later) {
        case (.created, .deleted): return nil
        case (.created, _): return .created(url)
        case (.deleted, .deleted): return .deleted(url)
        case (.deleted, _): return .modified(url)
        case (.modified, .deleted): return .deleted(url)
        case (.modified, _): return .modified(url)
        }
    }
}
