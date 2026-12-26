# ``Swift_Hotfolder``

Monitor folders for created, modified and deleted items on macOS, Linux and Windows.

## Overview

Add one or more ``Hotfolder``s to the shared ``HotfolderWatcher`` and iterate their ``Hotfolder/changes``.
The operating system pushes the changes: FSEvents on macOS, inotify on Linux and
`ReadDirectoryChangesW` on Windows. Nothing is polled.

```swift
guard let hotfolder = Hotfolder(atPath: "~/Desktop/Inbox") else { return }
let watcher = HotfolderWatcher.shared
_ = try await watcher.add(hotfolder).get()
try await watcher.startWatching()

for await change in hotfolder.changes {
    print(change)
}
```

## Topics

### Watching

- ``HotfolderWatcher``
- ``Hotfolder``
- ``Change``

### Configuration

- ``WatcherConfig``
- ``WatcherConfigError``
