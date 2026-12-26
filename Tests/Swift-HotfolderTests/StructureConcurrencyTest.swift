//
//  StructureConcurrencyTest.swift
//  Swift-Hotfolder
//
//  Created by Christoph Rohde on 09.02.26.
//

import Foundation
import Swift_Hotfolder

public struct StructureConcurrencyTest {


    public func interfaceTest() async {
            print("Welcome to Swift Hotfolder🔥")

            let hotfolderUrl = URL
                .userDirectory
                .appendingPathComponent("Desktop/My_firts_Hotfolder")


            let hotfolder = Hotfolder(at: hotfolderUrl)

            let modifyCancellable = hotfolder.modifySubject.sink { modifiedUrl in
                print("Modified: \(modifiedUrl.path(percentEncoded: false))")
            }

            let deleteCancellable = hotfolder.deleteSubject.sink { deletedUrl in
                print("Deleted: \(deletedUrl.path(percentEncoded: false))")
            }

            let createCancellable = hotfolder.createSubject.sink { createdUrl in
                print("Created: \(createdUrl.path(percentEncoded: false))")
            }

            let watcher = HotfolderWatcher.shared
            await watcher.add(hotfolder)

            // Start watching
            do {
                try await watcher.startWatching()
            } catch {
                print("Error in 'HotfolderWatcher.startWatching': \(error)")
            }

            try? await Task.sleep(for: .seconds(120))
    }
}
