//
//  HotfolderWatcher.swift
//  Hotfolder
//
//  Created by Christoph Rohde on 10.08.24.
//

import Foundation

/// Watches all Hotfolders of the app and delivers their changes.
///
/// There is one, ``shared``. Set it up, add Hotfolders and start it; Hotfolders can be added and removed while
/// it runs.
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

    /// Whether the watcher is running.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    public private(set) var isRunning: Bool {
        didSet { runTime = isRunning ? Date.now : nil }
    }
    
    /// The time where the HotfolderWatcher begins to start or nil.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    private(set) var runTime: Date?

    /// How many Hotfolders have been added.
    /// - Since: 1.0.0
    @available(macOS, introduced: 14)
    public var count: Int {
        hotfolders.count
    }

    /// The watcher of the app.
    @available(macOS, introduced: 14)
    public static let shared = HotfolderWatcher()

    private init() {
        fileManager = FileManager.default
        watcherConfig = WatcherConfig.default
        isRunning = false
        hotfolders = []
    }
    
    /// Sets the watcher up. Without a call it uses ``WatcherConfig/default``.
    /// - Parameter watcherConfig: The settings for all Hotfolders.
    /// - Throws: An error if the watcher is running.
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

    
    /// Stops watching. The Hotfolders stay added, and debounced changes that are still held back are delivered.
    /// - Returns: false if the watcher was not running.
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

    /// Starts watching all added Hotfolders.
    ///
    /// The operating system pushes the changes: FSEvents on macOS, inotify on Linux and `ReadDirectoryChangesW`
    /// on Windows. The `watchInterval` of the ``WatcherConfig`` is the latency: events within that time are
    /// coalesced (default 1 second).
    /// - Returns: true if the watcher is running, false if there is no Hotfolder to watch.
    /// - Throws: An error if the system refuses to watch one of the Hotfolders. None is watched then.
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

    /// Adds a Hotfolder. If the watcher is running, it is watched right away, without interrupting the others.
    ///
    /// A missing folder is created, unless `createNonExistingFolders` in the ``WatcherConfig`` is false.
    /// - Returns: true if it was added, false if it was there already, or an error if there are too many
    ///   Hotfolders or the folder can't be created or watched.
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

    /// Removes a Hotfolder without interrupting the others. The watcher stops with the last one.
    /// - Returns: false if the Hotfolder was not added.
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
