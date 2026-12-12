@preconcurrency import Combine
import Foundation

public struct Hotfolder {
    // Properties
    @available(macOS, introduced: 14)
    public let path: URL

    @available(macOS, introduced: 14)
    public var name: String? {
        return path.lastPathComponent
    }

    @available(macOS, deprecated: 26, introduced: 14)
    public let createSubject = PassthroughSubject<URL, Never>()

    @available(macOS, deprecated: 26, introduced: 14)
    public let modifySubject = PassthroughSubject<URL, Never>()

    @available(macOS, deprecated: 26, introduced: 14)
    public let deleteSubject = PassthroughSubject<URL, Never>()

    @available(macOS, introduced: 14)
    public init(at path: URL) {
        self.path = path
    }

    @available(macOS, introduced: 14)
    public init?(atPath path: String) {
        // A file system path, not a URL string: `URL(string:)` fails on spaces and drops the file scheme.
        guard !path.isEmpty else { return nil }
        self.path = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// All changes of this Hotfolder as an async sequence, the successor of the three Combine subjects.
    ///
    /// ```swift
    /// for await change in hotfolder.changes {
    ///     if case .created(let url) = change { … }
    /// }
    /// ```
    /// - Since: 2.0.0
    @available(macOS, introduced: 14)
    public var changes: AsyncStream<Change> {
        AsyncStream { continuation in
            let subscriptions = Subscriptions([
                createSubject.sink { continuation.yield(.created($0)) },
                modifySubject.sink { continuation.yield(.modified($0)) },
                deleteSubject.sink { continuation.yield(.deleted($0)) },
            ])
            continuation.onTermination = { _ in subscriptions.cancel() }
        }
    }

    
    /// Published a Change to the specific Subject
    /// - Parameter change: The Change which descrips the kind of change and hold the affected URL.
    @available(macOS, introduced: 14)
    public func publish(change: Change) {
        switch change {
        case .created(let url):
            createSubject.send(url)
        case .modified(let url):
            modifySubject.send(url)
        case .deleted(let url):
            deleteSubject.send(url)
        }
    }
}

//MARK: - Sendable

extension Hotfolder: Sendable {}

//MARK: - Equatable

extension Hotfolder: Equatable {

    @available(macOS, introduced: 1.0.0)
    public static func == (lhs: Hotfolder, rhs: Hotfolder) -> Bool {
        lhs.path == rhs.path
    }
}

// MARK: - Hashable

extension Hotfolder: Hashable {

    @available(macOS, introduced: 14)
    public func hash(into hasher: inout Hasher) {
        hasher.combine(path)
    }
}

/// Keeps the Combine subscriptions behind `changes` alive until the stream ends.
private final class Subscriptions: @unchecked Sendable {
    private var cancellables: [AnyCancellable]
    private let lock = NSLock()

    init(_ cancellables: [AnyCancellable]) {
        self.cancellables = cancellables
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancellables.forEach { $0.cancel() }
        cancellables.removeAll()
    }
}
