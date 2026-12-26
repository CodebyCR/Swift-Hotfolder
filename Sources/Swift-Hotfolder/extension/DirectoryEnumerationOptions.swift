//
//  DirectoryEnumerationOptions.swift
//  Hotfolder
//
//  Created by Christoph Rohde on 07.09.24.
//

public import Foundation

/// Encoded as its raw bitmask (`UInt`), e.g. `"enumeration_options": 4` for `.skipsHiddenFiles`.
extension FileManager.DirectoryEnumerationOptions: @retroactive Codable {
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(UInt.self))
    }
}
