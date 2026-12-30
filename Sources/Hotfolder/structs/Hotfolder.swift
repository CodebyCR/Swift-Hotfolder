#if canImport(Combine)
// PassthroughSubject locks internally; Combine just does not declare it Sendable.
@preconcurrency @unsafe public import Combine
#endif
public import Foundation

/// A folder whose changes the `HotfolderWatcher` reports.
///
/// Copies share their change streams; two Hotfolders are equal when their paths are.
public struct Hotfolder: Sendable {
    /// The folder that is watched.
    @available(macOS, introduced: 14)
    public let path: URL

    /// The name of the folder, without the path to it.
    @available(macOS, introduced: 14)
    public var name: String? {
        return path.lastPathComponent
    }

    private let broadcaster = ChangeBroadcaster()

    #if canImport(Combine)
    @available(macOS, deprecated: 26, introduced: 14, message: "Use `changes`, available on every platform.")
    /// Sends the URL of every created item.
    public let createSubject = PassthroughSubject<URL, Never>()

    @available(macOS, deprecated: 26, introduced: 14, message: "Use `changes`, available on every platform.")
    /// Sends the URL of every modified item.
    public let modifySubject = PassthroughSubject<URL, Never>()

    @available(macOS, deprecated: 26, introduced: 14, message: "Use `changes`, available on every platform.")
    /// Sends the URL of every deleted item.
    public let deleteSubject = PassthroughSubject<URL, Never>()
    #endif

    /// Creates a Hotfolder for a folder. It is watched as soon as it is added to the ``HotfolderWatcher``.
    /// - Parameter path: A file URL.
    @available(macOS, introduced: 14)
    public init(at path: URL) {
        self.path = path
    }

    /// Creates a Hotfolder for a file system path; a leading `~` stands for the home folder.
    /// - Returns: nil if the path is empty.
    @available(macOS, introduced: 14)
    public init?(atPath path: String) {
        // A file system path, not a URL string: `URL(string:)` fails on spaces and drops the file scheme.
        guard !path.isEmpty else { return nil }
        self.path = URL(fileURLWithPath: Self.expandingTilde(in: path), isDirectory: true)
    }

    /// All changes of this Hotfolder as an async sequence, on every platform.
    ///
    /// Each access returns a new sequence that receives every change from then on; none are dropped.
    ///
    /// ```swift
    /// for await change in hotfolder.changes {
    ///     if case .created(let url) = change { … }
    /// }
    /// ```
    /// - Since: 2.0.0
    @available(macOS, introduced: 14)
    public var changes: AsyncStream<Change> {
        broadcaster.makeStream()
    }

    /// The changes of the whole Hotfolder in batches: each one arrives once nothing has changed for `quiet`.
    ///
    /// For work that is due once after many changes, such as reloading a list or scanning the folder:
    ///
    /// ```swift
    /// for await batch in hotfolder.changes(settlingFor: .seconds(1)) {
    ///     reload(batch.map(\.url))
    /// }
    /// ```
    ///
    /// A batch keeps every change, in order. To merge the changes of one item, set a `debounceInterval` in the
    /// `WatcherConfig`; both can be combined. Each sequence has its own times, so one Hotfolder can be read at
    /// once and another one in batches.
    /// - Parameters:
    ///   - quiet: How long nothing may change before a batch is delivered.
    ///   - limit: The longest a change is held back while others keep coming. Defaults to ten times `quiet`.
    ///   - isIncluded: Changes for which this returns false are dropped and don't prolong the wait.
    ///     Called on a background queue.
    /// - Since: 2.2.0
    @available(macOS, introduced: 14)
    public func changes(
        settlingFor quiet: Duration,
        atMost limit: Duration? = nil,
        where isIncluded: @escaping @Sendable (Change) -> Bool = { _ in true }
    ) -> AsyncStream<[Change]> {
        Self.changes(in: [self], settlingFor: quiet, atMost: limit, where: isIncluded)
    }

    /// Like ``changes(settlingFor:atMost:where:)`` for several Hotfolders together: a move from one to
    /// another is one batch. The order of the changes is kept within each Hotfolder, not between them.
    /// - Since: 2.2.0
    @available(macOS, introduced: 14)
    public static func changes(
        in hotfolders: [Hotfolder],
        settlingFor quiet: Duration,
        atMost limit: Duration? = nil,
        where isIncluded: @escaping @Sendable (Change) -> Bool = { _ in true }
    ) -> AsyncStream<[Change]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [Change].self, bufferingPolicy: .unbounded)
        let batcher = ChangeBatcher(
            quiet: quiet, limit: limit ?? quiet * 10, isIncluded: isIncluded, continuation: continuation
        )
        let subscriptions = hotfolders.map { hotfolder in
            WeakSubscription(hotfolder.broadcaster, id: hotfolder.broadcaster.subscribe { batcher.add($0) })
        }
        continuation.onTermination = { _ in subscriptions.forEach { $0.cancel() } }
        return stream
    }

    /// Doesn't keep the Hotfolder alive, like `changes`.
    private struct WeakSubscription: Sendable {
        private let unsubscribe: @Sendable () -> Void

        init(_ broadcaster: ChangeBroadcaster, id: Int) {
            unsubscribe = { [weak broadcaster] in broadcaster?.unsubscribe(id) }
        }

        func cancel() { unsubscribe() }
    }

    /// Publishes a change to `changes` (and on Apple platforms to the matching Combine subject).
    /// - Parameter change: The kind of change and the affected URL.
    @available(macOS, introduced: 14)
    public func publish(change: Change) {
        broadcaster.publish(change)
        #if canImport(Combine)
        switch change {
        case .created(let url): createSubject.send(url)
        case .modified(let url): modifySubject.send(url)
        case .deleted(let url): deleteSubject.send(url)
        }
        #endif
    }

    private static func expandingTilde(in path: String) -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        let rest = path.dropFirst(path == "~" ? 1 : 2)
        return rest.isEmpty ? home : (home.hasSuffix("/") ? home : home + "/") + rest
    }
}

// MARK: - Equatable

extension Hotfolder: Equatable {
    public static func == (lhs: Hotfolder, rhs: Hotfolder) -> Bool {
        lhs.path == rhs.path
    }
}

// MARK: - Hashable

extension Hotfolder: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(path)
    }
}
