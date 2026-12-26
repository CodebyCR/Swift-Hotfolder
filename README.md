<h1 align="center">Swift Hotfolder</h1>

<div align="center">  
    <img height="28" height="28" src="https://img.shields.io/badge/mac%20os-000000?style=for-the-badge&logo=apple&logoColor=white" alt="Logo" />
    <img height="28" height="28" src="https://img.shields.io/badge/Swift-FA7343?style=for-the-badge&logo=swift&logoColor=white" alt="Logo" />
    <img height="28" height="28" src="https://img.shields.io/github/license/CodebyCR/Swift-Hotfolder" alt="Logo" />
    <img height="28" height="28" src="https://img.shields.io/github/actions/workflow/status/CodebyCR/Swift-Hotfolder/swift.yml" alt="Logo" />
    <img height="28" height="28" src="https://img.shields.io/github/stars/CodebyCR/Swift-Hotfolder.svg" alt="Logo" />
    <h6>
      <em>Monitor your directories asyncronusly.</em>
    </h6>
</div>

### \#ConstributersWelcome❤️

> [!NOTE]
> This package uses semantic versioning.


### Example Usage

```Swift
import Foundation
import Swift_Hotfolder

@main
struct HotfolderApp {
    static func main() async {
        print("Welcome to Swift Hotfolder🔥")

        guard let hotfolder = Hotfolder(atPath: "/Users/USER_NAME/Desktop/My_firts_Hotfolder") else {
            print("Hotfolder can't be created.")
            return
        }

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
```

### Async sequence (2.0)

Instead of the three Combine subjects you can iterate all changes of a Hotfolder:

```Swift
let hotfolder = Hotfolder(at: URL(fileURLWithPath: "/Users/USER_NAME/Desktop/Inbox"))
await HotfolderWatcher.shared.add(hotfolder)
try await HotfolderWatcher.shared.startWatching()

for await change in hotfolder.changes {
    switch change {
    case .created(let url): print("Created: \(url.path)")
    case .modified(let url): print("Modified: \(url.path)")
    case .deleted(let url): print("Deleted: \(url.path)")
    }
}
```

### How changes are detected

Since 2.0 the watcher uses **FSEvents**: macOS reports changes, nothing is polled and no folder is
enumerated. `watchInterval` in the `WatcherConfig` is the latency, events within that time are coalesced.
Hotfolders can be added and removed while the watcher runs. `skipsHiddenFiles` and
`skipsSubdirectoryDescendants` in `enumerationOptions` filter the events.
