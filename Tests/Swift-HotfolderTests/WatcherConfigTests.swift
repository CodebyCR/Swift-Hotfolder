//
//  WatcherConfigTests.swift
//  Swift-Hotfolder
//

import Foundation
@testable import Swift_Hotfolder
import Testing

@Suite("WatcherConfig")
struct WatcherConfigTests {
    @Test("Loads the JSON file")
    func loadsJSONFile() throws {
        let path = try #require(Bundle.module.path(forResource: "watcher_config", ofType: "json"))
        let config = try WatcherConfig.load(from: path).get()
        #expect(config.createNonExistingFolders)
        #expect(config.watchInterval == 1.0)
        #expect(config.maxHotfolderCount == 7)
        #expect(config.enumerationOptions == [])
    }

    @Test("Reports a missing file")
    func missingFile() {
        #expect(throws: WatcherConfigError.self) {
            try WatcherConfig.load(from: "/does/not/exist.json").get()
        }
    }

    @Test("Falls back to the default without a path")
    func fallback() throws {
        let config = try WatcherConfig.load().get()
        #expect(config.createNonExistingFolders)
        #expect(config.watchInterval == 1.0)
        #expect(config.maxHotfolderCount == 5)
        #expect(config.enumerationOptions == [.skipsHiddenFiles])
    }

    @Test("Takes the given parameters")
    func parameters() throws {
        let config = try #require(try WatcherConfig(createNonExistingFolders: false, watchInterval: 0.8, maxHotfolderCount: 260))
        #expect(!config.createNonExistingFolders)
        #expect(config.watchInterval == 0.8)
        #expect(config.maxHotfolderCount == 260)
    }

    @Test("Rejects a watch interval below 0.1 seconds")
    func intervalTooShort() {
        #expect(throws: WatcherConfigError.self) { try WatcherConfig(watchInterval: 0.01) }
    }

    @Test("Rejects a Hotfolder count of 0")
    func countTooSmall() {
        #expect(throws: WatcherConfigError.self) { try WatcherConfig(maxHotfolderCount: 0) }
    }

    @Test("Debouncing is off by default and in config files without the key")
    func debounceDefault() throws {
        #expect(WatcherConfig.default.debounceInterval == 0)
        let json = #"{"create_non_existing_folders": true, "watch_interval": 1, "max_hotfolder_count": 3, "enumeration_options": 0}"#
        #expect(try JSONDecoder().decode(WatcherConfig.self, from: Data(json.utf8)).debounceInterval == 0)
    }

    @Test("Reads the debounce interval", arguments: [(2.5, 2.5), (-1, 0), (0, 0)])
    func debounceInterval(given: Double, expected: Double) throws {
        let config = try #require(try WatcherConfig(debounceInterval: given))
        #expect(config.debounceInterval == expected)
        let json = #"{"create_non_existing_folders": true, "watch_interval": 1, "max_hotfolder_count": 3, "enumeration_options": 0, "debounce_interval": \#(given)}"#
        #expect(try JSONDecoder().decode(WatcherConfig.self, from: Data(json.utf8)).debounceInterval == expected)
    }

    @Test("Encodes and decodes the enumeration options as bitmask")
    func roundTrip() throws {
        let config = try #require(try WatcherConfig(enumerationOptions: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]))
        let decoded = try JSONDecoder().decode(WatcherConfig.self, from: JSONEncoder().encode(config))
        #expect(decoded.enumerationOptions == [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
    }
}
