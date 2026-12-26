//
//  ChangeBroadcaster.swift
//  Hotfolder
//
//  Fans the changes of one Hotfolder out to every `changes` sequence.
//

final class ChangeBroadcaster: Sendable {
    private struct State {
        var nextID = 0
        var continuations: [Int: AsyncStream<Change>.Continuation] = [:]
    }

    private let state = Locked(State())

    /// A new sequence that receives every change published from now on, without dropping any.
    func makeStream() -> AsyncStream<Change> {
        let (stream, continuation) = AsyncStream.makeStream(of: Change.self, bufferingPolicy: .unbounded)
        let id = state.withLock { state in
            defer { state.nextID += 1 }
            state.continuations[state.nextID] = continuation
            return state.nextID
        }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.continuations.removeValue(forKey: id) }
        }
        return stream
    }

    func publish(_ change: Change) {
        let continuations = state.withLock { Array($0.continuations.values) }
        for continuation in continuations {
            continuation.yield(change)
        }
    }
}
