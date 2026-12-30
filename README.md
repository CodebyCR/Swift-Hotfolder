<h1 align="center">Swift Hotfolder</h1>

<div align="center">  
    <img height="28" src="https://img.shields.io/badge/mac%20os-000000?style=for-the-badge&logo=apple&logoColor=white" alt="macOS" />
    <img height="28" src="https://img.shields.io/badge/Linux-FCC624?style=for-the-badge&logo=linux&logoColor=black" alt="Linux" />
    <img height="28" src="https://img.shields.io/badge/Windows-0078D6?style=for-the-badge&logo=windows&logoColor=white" alt="Windows" />
    <img height="28" height="28" src="https://img.shields.io/badge/Swift-FA7343?style=for-the-badge&logo=swift&logoColor=white" alt="Logo" />
    <br>
    <img height="28" height="28" src="https://img.shields.io/github/license/CodebyCR/Swift-Hotfolder" alt="Logo" />
    <img height="28" height="28" src="https://img.shields.io/github/actions/workflow/status/CodebyCR/Swift-Hotfolder/swift.yml" alt="Logo" />
    <img height="28" src="https://raw.githubusercontent.com/CodebyCR/Swift-Hotfolder/badges/coverage.svg" alt="Coverage" />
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
.package(url: "https://github.com/CodebyCR/Swift-Hotfolder.git", from: "2.2.0")
```

and in your target:

```Swift
.product(name: "Hotfolder", package: "Swift-Hotfolder")
```

> [!IMPORTANT]
> Since 2.1.0 the product and module are called `Hotfolder` (before: `Swift-Hotfolder` / `import Swift_Hotfolder`).
>
> `WatcherConfig(...)` is no longer optional, it only throws: drop the `!` or `?` behind it.
>
> The module shares its name with the `Hotfolder` type, so `Hotfolder.Change` refers to the type, not
> the module. Plain `Change`, `WatcherConfig` and `HotfolderWatcher` work as usual.

Requires Swift 6.2 or later. Runs on macOS 14+, Linux and Windows.

### Documentation

API reference and articles: [documentation on the Swift Package Index](https://swiftpackageindex.com/CodebyCR/Swift-Hotfolder/documentation),
or **Product → Build Documentation** in Xcode. Start with
[Common use cases](Sources/Hotfolder/Hotfolder.docc/CommonUseCases.md) and
[How changes are reported](Sources/Hotfolder/Hotfolder.docc/HowChangesAreReported.md).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Sources/Hotfolder/Hotfolder.docc/Resources/architecture~dark.svg">
  <img src="Sources/Hotfolder/Hotfolder.docc/Resources/architecture.svg" alt="How a change gets from the operating system to your app: one event source and one optional debouncer per Hotfolder, read one by one or in batches">
</picture>

The figures are drawn by `scripts/make_docc_figures.py`.

Coding agents: the skill [`adopting-hotfolder`](.claude/skills/adopting-hotfolder/SKILL.md) covers adding the package to an app
and the usual mistakes. A change to the public API or the behaviour updates it, too.

### Example Usage

```Swift
import Foundation
import Hotfolder

@main
struct HotfolderApp {
    static func main() async throws {
        guard let hotfolder = Hotfolder(atPath: "~/Desktop/Inbox") else { return }

        let watcher = HotfolderWatcher.shared
        try await watcher.setup(WatcherConfig(watchInterval: 0.5, enumerationOptions: [.skipsHiddenFiles]))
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
| macOS | FSEvents | One stream per Hotfolder. |
| Linux, Android | inotify | One instance per Hotfolder, one watch per directory; folders created later are added and scanned at once. The system limits both (`max_user_instances` and `max_user_watches` in `/proc/sys/fs/inotify`). |
| Windows | `ReadDirectoryChangesW` | One handle per Hotfolder, recursive by itself. Hidden means a leading dot or the hidden attribute. |

- `watchInterval` in the `WatcherConfig` is the latency: events within that time are coalesced, and
  repeated modifications of one item are reported at most once per interval.
- **Phantom changes** are reported: an item that is created and deleted within one interval arrives as
  `created` followed by `deleted`.
- An item that is deleted and created again within one interval arrives as `deleted` followed by `created`.
- A rename arrives as `deleted` for the old path and `created` (or `modified`) for the new one.

### Debouncing short-lived files

Applications often write a temporary file and delete or rename it a moment later (atomic saves,
downloads, office lock files). If those should not count, set a `debounceInterval`:

```Swift
let config = try WatcherConfig(watchInterval: 0.5, debounceInterval: 2)
try await HotfolderWatcher.shared.setup(config)
```

Every change of an item is then held back for that many seconds and merged with what follows:

| Within the interval | Reported |
|---|---|
| created → deleted | nothing |
| created → modified | `created` |
| deleted → created (replaced) | `modified` |
| modified → deleted | `deleted` |

The window starts with an item's first change and is not extended, so a file that is written
continuously is still reported once per interval. In a JSON config the key is `"debounce_interval"`
(optional, default `0` = off: every change, including phantom changes, is reported at once).

Debouncing works per item: twenty new files are still twenty changes.

### Waiting until a folder settles

When many changes call for one reaction, such as reloading a list, read the changes in batches:

```Swift
for await batch in hotfolder.changes(settlingFor: .seconds(1)) {
    reload(batch.map(\.url))   // once for twenty new files
}
```

A batch is delivered when nothing in the folder has changed for that long. If the folder never comes to
rest, `atMost` limits the wait (default: ten times as long). A filter decides what counts; other changes
don't prolong the wait:

```Swift
hotfolder.changes(settlingFor: .seconds(1), atMost: .seconds(5)) { $0.url.pathExtension == "pdf" }
```

`Hotfolder.changes(in: [inbox, archive], settlingFor: .seconds(1))` does the same for several folders
together, so a move from one to the other is one batch.

| | `debounceInterval` | `changes(settlingFor:)` |
|---|---|---|
| Works on | each file or folder by itself | the whole Hotfolder, or several |
| Reports | the net effect per item | all changes as one list, in order |
| Set | once for the watcher | per sequence |
| Good for | temporary files, atomic saves | reacting once to many changes |

Both can be combined.

### More on events

- `skipsHiddenFiles` and `skipsSubdirectoryDescendants` in `enumerationOptions` filter the events.
- Hotfolders can be added and removed while the watcher runs, without interrupting the others.
- On macOS and Linux, a change in a nested Hotfolder is reported by the innermost one only. On Windows, every
  Hotfolder around it reports the change.
- If the system's event queue overflows (very many changes at once), changes are lost and a warning is logged.

### Build settings

The package compiles in the Swift 6 language mode with complete concurrency checking,
[strict memory safety](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0458-strict-memory-safety.md),
the upcoming features `ExistentialAny`, `InternalImportsByDefault`, `MemberImportVisibility`,
`NonisolatedNonsendingByDefault` and `InferIsolatedConformances`, and treats all warnings as errors.
None of these are `unsafeFlags`, so the package can be used as a dependency.

### Releasing

The version is the git tag. When `main` is green, run the workflow **Release** (Actions → Release → Run workflow) and
choose `patch`, `minor` or `major`:

```sh
gh workflow run release.yml -f bump=minor -f title="Changes arrive in batches"
```

It checks that every check of the commit passed, sets the tag and publishes the release with the list of merged pull
requests. `-f dry_run=true` only shows the next version.
