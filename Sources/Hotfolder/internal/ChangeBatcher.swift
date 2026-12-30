//
//  ChangeBatcher.swift
//  Hotfolder
//
//  Collects the changes of whole Hotfolders until they settle, for `changes(settlingFor:)`.
//

import Dispatch
import Foundation

/// Yields everything collected as one batch once `quiet` seconds pass without another change, and at the
/// latest `limit` seconds after the first one, so a folder that never comes to rest is reported, too.
///
/// Unlike the `Debouncer`, which merges the changes of one item, this keeps every change, in order.
final class ChangeBatcher: @unchecked Sendable {
    private let quiet: Double
    private let limit: Double
    private let isIncluded: @Sendable (Change) -> Bool
    private let continuation: AsyncStream<[Change]>.Continuation
    private let queue = DispatchQueue(label: "Hotfolder.ChangeBatcher")
    // Only touched on `queue`.
    private var batch: [Change] = []
    private var firstChange = DispatchTime.now()
    private var lastChange = DispatchTime.now()

    init(
        quiet: Duration,
        limit: Duration,
        isIncluded: @escaping @Sendable (Change) -> Bool,
        continuation: AsyncStream<[Change]>.Continuation
    ) {
        self.quiet = Self.seconds(quiet)
        self.limit = Self.seconds(limit)
        self.isIncluded = isIncluded
        self.continuation = continuation
    }

    func add(_ change: Change) {
        queue.async { self.collect(change) }
    }

    private func collect(_ change: Change) {
        guard isIncluded(change) else { return }
        lastChange = .now()
        batch.append(change)
        // One timer per batch: it moves on by itself while changes keep coming.
        guard batch.count == 1 else { return }
        firstChange = lastChange
        schedule()
    }

    private var deadline: DispatchTime { min(lastChange + quiet, firstChange + limit) }

    private func schedule() {
        queue.asyncAfter(deadline: deadline) { self.yieldIfDue() }
    }

    private func yieldIfDue() {
        guard DispatchTime.now() >= deadline else { return schedule() }
        defer { batch = [] }
        continuation.yield(batch)
    }

    private static func seconds(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return max(0, Double(seconds) + Double(attoseconds) * 1e-18)
    }
}
