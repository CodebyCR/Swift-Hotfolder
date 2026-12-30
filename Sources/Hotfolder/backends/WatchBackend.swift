//
//  WatchBackend.swift
//  Hotfolder
//
//  The platform's file system notification API behind one interface.
//

import Foundation

/// Delivers the changes of one Hotfolder, pushed by the operating system (no polling).
///
/// Every Hotfolder has a backend of its own, so adding or removing one never interrupts the others.
///
/// - macOS: FSEvents (`FSEventsBackend`)
/// - Linux, Android: inotify (`InotifyBackend`)
/// - Windows: `ReadDirectoryChangesW` (`ReadDirectoryChangesBackend`)
protocol WatchBackend: AnyObject, Sendable {
    /// Stops delivery. No change is published after this returns.
    func invalidate()
}

enum WatchBackends {
    /// Starts the backend of the current platform for the given Hotfolder.
    /// - Parameter latency: Events within this time are coalesced; repeated modifications of one item are
    ///   reported at most once per `latency`.
    static func start(
        hotfolder: Hotfolder,
        latency: Double,
        options: FileManager.DirectoryEnumerationOptions,
        sink: any ChangeSink
    ) throws -> any WatchBackend {
        #if os(macOS)
        try FSEventsBackend(hotfolder: hotfolder, latency: latency, options: options, sink: sink)
        #elseif os(Linux) || os(Android)
        try InotifyBackend(hotfolder: hotfolder, latency: latency, options: options, sink: sink)
        #elseif os(Windows)
        try ReadDirectoryChangesBackend(hotfolder: hotfolder, latency: latency, options: options, sink: sink)
        #else
        throw HotfolderWatcherError.eventStreamCantBeStarted("File system events are not supported on this platform.")
        #endif
    }

    #if !os(Windows)
    /// The path of a Hotfolder the way the backend reports the paths below it.
    static func rootPath(of hotfolder: Hotfolder) -> String {
        #if os(macOS)
        FSEventsBackend.canonicalPath(hotfolder.path.path(percentEncoded: false))
        #else
        InotifyBackend.fileSystemPath(of: hotfolder.path)
        #endif
    }
    #endif
}

/// Applies the `DirectoryEnumerationOptions` of the WatcherConfig to a path below a Hotfolder.
struct PathFilter: Sendable {
    let skipsHiddenFiles: Bool
    let skipsSubdirectoryDescendants: Bool

    init(_ options: FileManager.DirectoryEnumerationOptions) {
        skipsHiddenFiles = options.contains(.skipsHiddenFiles)
        skipsSubdirectoryDescendants = options.contains(.skipsSubdirectoryDescendants)
    }

    /// - Parameter components: The path relative to the Hotfolder, e.g. `["Invoices", "2026.pdf"]`.
    func accepts<Component: StringProtocol>(_ components: [Component]) -> Bool {
        guard !components.isEmpty else { return false }
        if skipsSubdirectoryDescendants, components.count > 1 { return false }
        if skipsHiddenFiles, components.contains(where: { $0.hasPrefix(".") }) { return false }
        return true
    }
}

/// Reports repeated modifications of one item at most once per window, the way FSEvents coalesces them.
///
/// inotify and `ReadDirectoryChangesW` report every single write; a file copied in chunks would
/// otherwise produce hundreds of `modified` changes. Creations and deletions always pass.
struct ModificationThrottle {
    private let window: Duration
    private var lastReport: [String: ContinuousClock.Instant] = [:]
    private static let limit = 50_000

    init(latency: Double) {
        window = .milliseconds(Int64(latency * 1000))
    }

    mutating func admits(_ change: Change, key: String, now: ContinuousClock.Instant = .now) -> Bool {
        switch change {
        case .deleted:
            lastReport[key] = nil
            return true
        case .created:
            remember(key, now)
            return true
        case .modified:
            if let last = lastReport[key], now - last < window { return false }
            remember(key, now)
            return true
        }
    }

    private mutating func remember(_ key: String, _ now: ContinuousClock.Instant) {
        if lastReport.count >= Self.limit { lastReport.removeAll(keepingCapacity: true) }
        lastReport[key] = now
    }
}
