//
//  Log.swift
//  Hotfolder
//
//  Unified logging on Apple platforms, standard error elsewhere.
//

import Foundation
#if canImport(os)
import os
#endif

enum Log {
    #if canImport(os)
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "hotfolder_logger",
        category: "HotfolderWatcher"
    )
    #endif

    static func info(_ message: String) {
        #if canImport(os)
        logger.info("\(message, privacy: .public)")
        #elseif DEBUG
        write("info", message)
        #endif
    }

    static func warning(_ message: String) {
        #if canImport(os)
        logger.warning("\(message, privacy: .public)")
        #else
        write("warning", message)
        #endif
    }

    static func error(_ message: String) {
        #if canImport(os)
        logger.error("\(message, privacy: .public)")
        #else
        write("error", message)
        #endif
    }

    #if !canImport(os)
    private static func write(_ level: String, _ message: String) {
        FileHandle.standardError.write(Data("[Swift-Hotfolder] \(level): \(message)\n".utf8))
    }
    #endif
}
