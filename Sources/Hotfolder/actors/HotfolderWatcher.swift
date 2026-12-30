//
//  HotfolderWatcher.swift
//  Hotfolder
//
//  Created by Christoph Rohde on 10.08.24.
//

import Foundation

@globalActor
public final actor HotfolderWatcher: GlobalActor {
    private let fileManager: FileManager
    private var hotfolders: Set<Hotfolder>
    /// The platform's event source of every Hotfolder while running, and the sink that receives its changes:
    /// immediate, or debounced by `WatcherConfig.debounceInterval`.
    private var sources: [Hotfolder: (backend: any WatchBackend, sink: any ChangeSink)] = [:]
    private let nesting = Nesting()
    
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
            Log.warning("No task is running.")
            return false
        }

        hotfolders.forEach(stopSource)
        isRunning = false
        Log.info("Background task stopped.")
        return true
    }

    /// Starts the observing processes
    /// - Changes are pushed by the operating system: FSEvents on macOS, inotify on Linux and
    ///   `ReadDirectoryChangesW` on Windows. The `watchInterval` of your WatcherConfig is the latency:
    ///   events within that time are coalesced (default 1 second).
    /// - Returns: you true if the watcher are running, else false
    /// - Throws: an error if something unexpected happends if Watcher watchs the Hotfolder(s).
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    @discardableResult
    public final func startWatching() async throws -> Bool {
        guard !hotfolders.isEmpty else {
            Log.warning("There are no hotfolders to observe.")
            return false
        }

        guard !isRunning else {
            Log.warning("Task is already running.")
            return true
        }

        do {
            for hotfolder in hotfolders { try startSource(of: hotfolder) }
        } catch {
            hotfolders.forEach(stopSource)
            throw error
        }
        isRunning = true

        Log.info("Background task started.")
        return isRunning
    }

    /// Append a Hotfolder to the monitored Hotfolders
    /// - If the `create_non_existing_folders` in your WatcherConfig is **true** (default) the Hotfolder will be created if it not exists.
    /// - Returns: you a **Result** of the success or an error if the Hotfolder can't be created.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    @discardableResult
    public final func add(_ hotfolder: Hotfolder) -> Result<Bool, any Error> {
        guard hotfolders.count < watcherConfig.maxHotfolderCount else {
            return .failure(HotfolderWatcherError.maxHotfolderCountReached("Max hotfolder count reached"))
        }

        if watcherConfig.createNonExistingFolders {
            do {
                // Succeeds when the folder already exists.
                try fileManager.createDirectory(at: hotfolder.path, withIntermediateDirectories: true, attributes: nil)
            } catch {
                return .failure(HotfolderWatcherError.hotfolderCantBeCreated("Hotfolder can't be created: \(error)"))
            }
        }

        let (inserted, _) = hotfolders.insert(hotfolder)
        if inserted, isRunning {
            do {
                try startSource(of: hotfolder)
            } catch {
                hotfolders.remove(hotfolder)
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
            Log.warning("The given Hotfolder is not contained.")
            return false
        }

        if isRunning {
            stopSource(of: hotfolder)
            if hotfolders.isEmpty { stop() }
        }
        return true
    }

    /// Starts watching one Hotfolder; the others are not interrupted.
    private func startSource(of hotfolder: Hotfolder) throws {
        let sink: any ChangeSink = watcherConfig.debounceInterval > 0
            ? Debouncer(interval: watcherConfig.debounceInterval)
            : ImmediateSink()
        let backend = try WatchBackends.start(
            hotfolder: hotfolder,
            latency: watcherConfig.watchInterval,
            options: watcherConfig.enumerationOptions,
            sink: NestingSink(nesting: nesting, sink: sink)
        )
        nesting.add(hotfolder)
        sources[hotfolder] = (backend, sink)
    }

    /// Stops watching one Hotfolder and publishes what is still held back for it.
    private func stopSource(of hotfolder: Hotfolder) {
        guard let source = sources.removeValue(forKey: hotfolder) else { return }
        source.backend.invalidate()
        source.sink.flush()
        nesting.remove(hotfolder)
    }
}
