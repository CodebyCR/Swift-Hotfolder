#if canImport(Combine)
// PassthroughSubject locks internally; Combine just does not declare it Sendable.
@preconcurrency @unsafe public import Combine
#endif
public import Foundation

/// A folder whose changes the `HotfolderWatcher` reports.
///
/// Copies share their change streams; two Hotfolders are equal when their paths are.
public struct Hotfolder: Sendable {
    // Properties
    @available(macOS, introduced: 14)
    public let path: URL

    @available(macOS, introduced: 14)
    public var name: String? {
        return path.lastPathComponent
    }

    private let broadcaster = ChangeBroadcaster()

    #if canImport(Combine)
    @available(macOS, deprecated: 26, introduced: 14, message: "Use `changes`, available on every platform.")
    public let createSubject = PassthroughSubject<URL, Never>()

    @available(macOS, deprecated: 26, introduced: 14, message: "Use `changes`, available on every platform.")
    public let modifySubject = PassthroughSubject<URL, Never>()

    @available(macOS, deprecated: 26, introduced: 14, message: "Use `changes`, available on every platform.")
    public let deleteSubject = PassthroughSubject<URL, Never>()
    #endif

    @available(macOS, introduced: 14)
    public init(at path: URL) {
        self.path = path
    }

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
