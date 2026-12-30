//
//  WatcherConfigError.swift
//  Hotfolder_Framework
//
//  Created by Christoph Rohde on 15.08.24.
//

public import Foundation

/// Why a ``WatcherConfig`` could not be created or loaded; each case carries a message.
public enum WatcherConfigError: LocalizedError {
    /// The `watchInterval` is below 0.1 seconds.
    case watcherIntervalTooShort(String)
    /// The `maxHotfolderCount` is 0.
    case maxHotfolderCountTooSmall(String)
    /// There is no readable file at the path.
    case jsonFileNotFound(String)
    /// The file is not a valid configuration.
    case jsonParsingError(String)

    /// The message of the case.
    public var errorDescription: String? {
        switch self {
        case .watcherIntervalTooShort(let message),
             .maxHotfolderCountTooSmall(let message),
             .jsonFileNotFound(let message),
             .jsonParsingError(let message):
            return message
        }
    }
}
