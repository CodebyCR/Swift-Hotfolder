//
//  Change.swift
//  Hotfolder
//
//  Created by Christoph Rohde on 15.08.24.
//

public import Foundation

/// One change in a Hotfolder.
public enum Change: Sendable, Hashable {
    case created(URL)
    case modified(URL)
    case deleted(URL)

    /// The affected file or folder.
    /// - Since: 2.1.0
    public var url: URL {
        switch self {
        case .created(let url), .modified(let url), .deleted(let url):
            url
        }
    }
}
