//
//  HotfolderWatcher.swift
//  Hotfolder
//
//  Created by Christoph Rohde on 10.08.24.
//

import Combine
import Foundation
import os.log

@globalActor
public final actor HotfolderWatcher: GlobalActor {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "hotfolder_logger",
        category: String(describing: HotfolderWatcher.self)
    )

    private let fileManager: FileManager
    private var hotfolders: Set<Hotfolder>
    /// FSEvents stream over all Hotfolders while running; rebuilt when Hotfolders are added or removed.
    private var eventStream: EventStream?
    
    /// The WatcherConfiguration which will be used by the HotfolderWatcher.
    /// - Since: 1.0.0
    private(set) var watcherConfig: WatcherConfig

    /// Tells you if the HotfolderWatcher currently watching for changes.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    public private(set) var isRunning: Bool {
        didSet { runTime = isRunning ? Date.now : nil }
    }
    
    /// The time where the HotfolderWatcher begins to start or nil.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    private(set) var runTime: Date?

    /// The count of the currently added Hotfolders.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    public var count: Int {
        hotfolders.count
    }

    @available(macOS, introduced: 14)
    public static let shared = HotfolderWatcher()

    private init() {
        fileManager = FileManager.default
        watcherConfig = WatcherConfig.default
        isRunning = false
        hotfolders = []
    }
    
    /// Set up the HotfolderWatcher with your own WatcherConfg
    /// - Parameter watcherConfig: The new WatcherConfg where will be used to config the HotfolderWatcher.
    /// - Throws: a `hotfolderWatcherCurrentlyRun`Error if the HotfolderWatcher are currently observes the Hotfolders.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    public func setup(_ watcherConfig: WatcherConfig) throws {
        guard !isRunning else {
            throw HotfolderWatcherError.hotfolderWatcherCurrentlyRun("""
            HotfolderWatcher cannot be modified while it is running.
            """)
        }

        self.watcherConfig = watcherConfig
    }

    
    ///  Stops the  HotfolderWatcher to watch the Hotfolders
    /// - Returns: false if the HotfolderWatcher already don#t monitore the Hotfolders or true if it stopps.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    @discardableResult
    public final func stop() -> Bool {
        guard isRunning else {
            Self.logger.warning("""
            \(#file) -> \(#function) \(#line):\(#column)
            No task is running.
            """)
            return false
        }

        eventStream?.invalidate()
        eventStream = nil
        isRunning = false
        Self.logger.info("Background task stopped.")
        return true
    }

    /// Starts the observing processes
    /// - Changes are delivered by FSEvents. The `watchInterval` of your WatcherConfig is the latency:
    ///   events within that time are coalesced (default 1 second).
    /// - Returns: you true if the watcher are running, else false
    /// - Throws: an error if something unexpected happends if Watcher watchs the Hotfolder(s).
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    @discardableResult
    public final func startWatching() async throws -> Bool {
        guard !hotfolders.isEmpty else {
            Self.logger.warning("""
            \(#file) -> \(#function) \(#line):\(#column)
            There are no hotfolders to observe.
            """)
            return false
        }

        guard !isRunning else {
            Self.logger.warning("""
            \(#file) -> \(#function) \(#line):\(#column)
            Task is already running.
            """)
            return true
        }

        try restartEventStream()
        isRunning = true

        Self.logger.info("Background task started.")
        return isRunning
    }

    /// Append a Hotfolder to the monitored Hotfolders
    /// - If the `create_non_existing_folders` in your WatcherConfig is **true** (default) the Hotfolder will be created if it not exists.
    /// - Returns: you a **Result** of the success or an error if the Hotfolder can't be created.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    @discardableResult
    public final func add(_ hotfolder: Hotfolder) -> Result<Bool, Error> {
        guard hotfolders.count < watcherConfig.maxHotfolderCount else {
            return .failure(HotfolderWatcherError.maxHotfolderCountReached("Max hotfolder count reached"))
        }

        if watcherConfig.createNonExistingFolders, !fileManager.fileExists(atPath: hotfolder.path.path) {
            do {
                try fileManager.createDirectory(at: hotfolder.path, withIntermediateDirectories: true, attributes: nil)
                #if DEBUG
                    Self.logger.info("Hotfolder created")
                #endif
            } catch {
                return .failure(HotfolderWatcherError.hotfolderCantBeCreated("Hotfolder can't be created: \(error)"))
            }
        }

        let (inserted, _) = hotfolders.insert(hotfolder)
        if inserted, isRunning {
            do {
                try restartEventStream()
            } catch {
                return .failure(error)
            }
        }
        return .success(inserted)
    }

    /// Removed the given Hotfolder from the HotfolderWatcher
    /// - Returns: **true** if the Hotfolder are removed successfuly else **false**.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    @discardableResult
    public final func remove(_ hotfolder: Hotfolder) -> Bool {
        guard hotfolders.remove(hotfolder) != nil else {
            Self.logger.warning("""
            \(#file) -> \(#function) \(#line):\(#column)
            The given Hotfolder is not contained.
            """)
            return false
        }

        if isRunning {
            if hotfolders.isEmpty {
                stop()
            } else {
                try? restartEventStream()
            }
        }
        return true
    }

    /// Replaces the FSEvents stream so it covers exactly the current Hotfolders.
    private func restartEventStream() throws {
        eventStream?.invalidate()
        eventStream = nil
        guard !hotfolders.isEmpty else { return }
        eventStream = try EventStream(
            hotfolders: hotfolders,
            latency: watcherConfig.watchInterval,
            options: watcherConfig.enumerationOptions
        )
    }
}
