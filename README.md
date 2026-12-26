<h1 align="center">Swift Hotfolder</h1>

<div align="center">  
    <img height="28" src="https://img.shields.io/badge/mac%20os-000000?style=for-the-badge&logo=apple&logoColor=white" alt="macOS" />
    <img height="28" src="https://img.shields.io/badge/Linux-FCC624?style=for-the-badge&logo=linux&logoColor=black" alt="Linux" />
    <img height="28" src="https://img.shields.io/badge/Windows-0078D6?style=for-the-badge&logo=windows&logoColor=white" alt="Windows" />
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


### Installation

```Swift
.package(url: "https://github.com/CodebyCR/Swift-Hotfolder.git", from: "2.1.0")
```

Requires Swift 6.2 or later. Runs on macOS 14+, Linux and Windows.

### Example Usage

```Swift
import Foundation
import Swift_Hotfolder

@main
struct HotfolderApp {
    static func main() async throws {
        guard let hotfolder = Hotfolder(atPath: "~/Desktop/Inbox") else { return }

        let watcher = HotfolderWatcher.shared
        try await watcher.setup(WatcherConfig(watchInterval: 0.5, enumerationOptions: [.skipsHiddenFiles])!)
        _ = try await watcher.add(hotfolder).get()   // creates the folder if it is missing
        try await watcher.startWatching()

        for await change in hotfolder.changes {
            switch change {
            case .created(let url): print("Created: \(url.path(percentEncoded: false))")
            case .modified(let url): print("Modified: \(url.path(percentEncoded: false))")
            case .deleted(let url): print("Deleted: \(url.path(percentEncoded: false))")
            }
        }
    }
}
```

Every access to `changes` returns a new sequence that receives every change from then on, so several
consumers can listen to the same Hotfolder.

### Combine (Apple platforms, deprecated)

`createSubject`, `modifySubject` and `deleteSubject` still deliver on Apple platforms, but are deprecated
since macOS 26. Use `changes`, which is available on every platform.

### How changes are detected

Nothing is polled and no folder is enumerated on a timer: the operating system pushes the changes.

| Platform | API | Notes |
|---|---|---|
| macOS | FSEvents | One stream for all Hotfolders. |
| Linux, Android | inotify | One watch per directory; folders created later are added and scanned at once. The number of watches is limited by `/proc/sys/fs/inotify/max_user_watches`. |
| Windows | `ReadDirectoryChangesW` | One handle per Hotfolder, recursive by itself. Hidden means a leading dot or the hidden attribute. |

- `watchInterval` in the `WatcherConfig` is the latency: events within that time are coalesced, and
  repeated modifications of one item are reported at most once per interval.
- **Phantom changes** are reported: an item that is created and deleted within one interval arrives as
  `created` followed by `deleted`.
- A rename arrives as `deleted` for the old path and `created` (or `modified`) for the new one.
- `skipsHiddenFiles` and `skipsSubdirectoryDescendants` in `enumerationOptions` filter the events.
- Hotfolders can be added and removed while the watcher runs.
- If the system's event queue overflows (very many changes at once), changes are lost and a warning is logged.

### Build settings

The package compiles in the Swift 6 language mode with complete concurrency checking,
[strict memory safety](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0458-strict-memory-safety.md),
the upcoming features `ExistentialAny`, `InternalImportsByDefault`, `MemberImportVisibility`,
`NonisolatedNonsendingByDefault` and `InferIsolatedConformances`, and treats all warnings as errors.
None of these are `unsafeFlags`, so the package can be used as a dependency.
