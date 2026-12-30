//
//  ChangeBroadcaster.swift
//  Hotfolder
//
//  Fans the changes of one Hotfolder out to every `changes` sequence.
//

final class ChangeBroadcaster: Sendable {
    private struct State {
        var nextID = 0
        var receivers: [Int: @Sendable (Change) -> Void] = [:]
    }

    private let state = Locked(State())

    /// A new sequence that receives every change published from now on, without dropping any.
    func makeStream() -> AsyncStream<Change> {
        let (stream, continuation) = AsyncStream.makeStream(of: Change.self, bufferingPolicy: .unbounded)
        let id = subscribe { continuation.yield($0) }
        continuation.onTermination = { [weak self] _ in self?.unsubscribe(id) }
        return stream
    }

    /// Calls `receiver` with every change published from now on.
    func subscribe(_ receiver: @escaping @Sendable (Change) -> Void) -> Int {
        state.withLock { state in
            defer { state.nextID += 1 }
            state.receivers[state.nextID] = receiver
            return state.nextID
        }
    }

    func unsubscribe(_ id: Int) {
        state.withLock { _ = $0.receivers.removeValue(forKey: id) }
    }

    func publish(_ change: Change) {
        let receivers = state.withLock { Array($0.receivers.values) }
        for receive in receivers {
            receive(change)
        }
    }
}
