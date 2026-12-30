//
//  WatcherConfig.swift
//  Hotfolder
//
//  Created by Christoph Rohde on 10.08.24.
//

public import Foundation

/// The settings of the ``HotfolderWatcher``, in code or from a JSON file.
///
/// They apply to all Hotfolders. Pass them to ``HotfolderWatcher/setup(_:)`` before the watcher starts.
public struct WatcherConfig: Codable, Sendable {
    let createNonExistingFolders: Bool
    let watchInterval: Double
    let maxHotfolderCount: UInt16
    let enumerationOptions: FileManager.DirectoryEnumerationOptions
    /// How long every change of an item is held back to merge it with what follows; 0 means off.
    ///
    /// An item created and deleted again within this time is not reported at all, e.g. the temporary
    /// file of an atomic save. A deletion followed by a creation becomes `modified`.
    /// - Since: 2.1.0
    let debounceInterval: Double

    enum CodingKeys: String, CodingKey {
        case createNonExistingFolders = "create_non_existing_folders"
        case watchInterval = "watch_interval"
        case maxHotfolderCount = "max_hotfolder_count"
        case enumerationOptions = "enumeration_options"
        case debounceInterval = "debounce_interval"
    }

    /// For the **safe** default one.
    /// - Since: 1.0.0
    private init() {
        self.createNonExistingFolders = true
        self.watchInterval = 1.0
        self.maxHotfolderCount = 5
        self.enumerationOptions = [.skipsHiddenFiles]
        self.debounceInterval = 0
    }

    /// Creates missing folders, reports within a second, skips hidden files, watches up to five Hotfolders and
    /// doesn't debounce.
    public static let `default` = WatcherConfig()

    /// A WatcherConfig with your own values.
    /// - Parameters:
    ///   - createNonExistingFolders: Create the folder of a Hotfolder if it is missing when it is added.
    ///   - watchInterval: Seconds within which repeated changes of an item are reported at most once.
    ///   - maxHotfolderCount: How many Hotfolders can be added.
    ///   - enumerationOptions: `.skipsHiddenFiles` and `.skipsSubdirectoryDescendants` filter the changes.
    ///   - debounceInterval: Seconds every change of an item is held back to merge it with
    ///     what follows; 0 (default) reports every change at once. With e.g. `2`, a file that is
    ///     created and deleted within two seconds is not reported. Negative values count as 0. (Since 2.1.0)
    /// - Throws: `WatcherConfigError.watcherIntervalTooShort` for a `watchInterval` below 0.1 seconds,
    ///   `WatcherConfigError.maxHotfolderCountTooSmall` for a `maxHotfolderCount` of 0.
    ///  - Since: 1.0.0; not optional since 2.1.0 (it only ever failed by throwing).
    public init(
        createNonExistingFolders: Bool = true,
        watchInterval: Double = 1.0,
        maxHotfolderCount: UInt16 = 5,
        enumerationOptions: FileManager.DirectoryEnumerationOptions = [],
        debounceInterval: Double = 0
    ) throws {
        let minWatcherInterval = 0.1
        guard watchInterval >= minWatcherInterval else {
            throw WatcherConfigError.watcherIntervalTooShort("Your watcherInterval is to short ( < 0.01). Set it up to avoid unexpeted overlabs.")
        }

        guard maxHotfolderCount >= 1 else {
            throw WatcherConfigError.maxHotfolderCountTooSmall("Your maxHotfolderCount is smaller than '1' which make no sense.")
        }

        self.createNonExistingFolders = createNonExistingFolders
        self.watchInterval = watchInterval
        self.maxHotfolderCount = maxHotfolderCount
        self.enumerationOptions = enumerationOptions
        self.debounceInterval = Self.validDebounce(debounceInterval)
    }

    /// Negative or non-finite values switch debouncing off.
    private static func validDebounce(_ seconds: Double) -> Double {
        seconds.isFinite && seconds > 0 ? seconds : 0
    }

    /// Custom initializer to decode from any Decoder
    ///  - Since: 1.0.0
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.createNonExistingFolders = try container.decode(Bool.self, forKey: .createNonExistingFolders)
        self.watchInterval = try container.decode(Double.self, forKey: .watchInterval)
        self.maxHotfolderCount = try container.decode(UInt16.self, forKey: .maxHotfolderCount)

        // Bitmask as UInt decoding
        let rawEnumerationOptions = try container.decode(UInt.self, forKey: .enumerationOptions)
        self.enumerationOptions = FileManager.DirectoryEnumerationOptions(rawValue: rawEnumerationOptions)

        // Optional, so config files written for 2.0 still load.
        self.debounceInterval = Self.validDebounce(
            try container.decodeIfPresent(Double.self, forKey: .debounceInterval) ?? 0
        )
    }

    /// Reads the settings from a JSON file, or returns ``default`` if the path is empty.
    ///
    /// <doc:CommonUseCases> shows the keys of the file.
    /// - Returns: The settings, or a ``WatcherConfigError`` if the file is missing or not valid.
    ///  - Since: 1.0.0
    public static func load(from configJsonPath: String = "") -> Result<WatcherConfig, WatcherConfigError> {
        guard !configJsonPath.isEmpty else {
            print("Info: No 'configJsonPath' given. Using default configuration.")
            return .success(.default)
        }

        guard let configData = FileManager.default.contents(atPath: configJsonPath) else {
            return .failure(WatcherConfigError.jsonFileNotFound("Config file not found."))
        }

        do {
            return try .success(JSONDecoder().decode(WatcherConfig.self, from: configData))
        } catch {
            return .failure(WatcherConfigError.jsonParsingError("Failed to parse watcher config file at \(configJsonPath)."))
        }
    }
}
