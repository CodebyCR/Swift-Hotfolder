# ``Hotfolder``

Watch folders for created, modified and deleted items on macOS, Linux and Windows.

## Overview

Add one or more ``Hotfolder/Hotfolder``s to the shared ``HotfolderWatcher`` and iterate their changes. The
operating system pushes them: FSEvents on macOS, inotify on Linux and `ReadDirectoryChangesW` on Windows.
Nothing is polled, and no folder is enumerated on a timer.

![The operating system reports to one event source per Hotfolder inside the watcher; from there the changes go
through an optional debouncer to the Hotfolder, which is read one by one, in batches, or together with
others.](architecture.svg)

Every Hotfolder has an event source and a debouncer of its own, so folders can be added and removed while the
others keep reporting. How a folder is read is up to each reader: every change at once, or one list as soon as
the folder has come to rest.

```swift
import Hotfolder

guard let inbox = Hotfolder(atPath: "~/Desktop/Inbox") else { return }
let changes = inbox.changes  // before the start, so nothing is missed

let watcher = HotfolderWatcher.shared
try await watcher.setup(
    WatcherConfig(watchInterval: 0.5, enumerationOptions: [.skipsHiddenFiles])
)
_ = try await watcher.add(inbox).get()  // creates the folder if it is missing
try await watcher.startWatching()

for await change in changes {
    switch change {
    case .created(let url): print("Created: \(url.lastPathComponent)")
    case .modified(let url): print("Modified: \(url.lastPathComponent)")
    case .deleted(let url): print("Deleted: \(url.lastPathComponent)")
    }
}
```

## Topics

### Essentials

- <doc:CommonUseCases>
- <doc:HowChangesAreReported>

### Watching

- ``HotfolderWatcher``
- ``Hotfolder/Hotfolder``
- ``Change``

### Configuration

- ``WatcherConfig``
- ``WatcherConfigError``
