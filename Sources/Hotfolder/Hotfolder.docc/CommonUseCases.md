# Common use cases

What Hotfolder is for: seven situations from real apps, each with the call that covers it, a picture of what
happens, and the code an app writes.

## Overview

All of them share one ``HotfolderWatcher``. They differ in how the changes are read: one by one, in batches, or
merged per item.

![The operating system reports to one event source per Hotfolder inside the watcher; from there the changes go
through an optional debouncer to the Hotfolder, which is read one by one, in batches, or together with
others.](architecture.svg)

| Use case | You need this when … | Example | Use |
|---|---|---|---|
| Import folder | files dropped into a folder should be processed | scans that land in "Inbox" | ``Hotfolder/Hotfolder/changes(settlingFor:atMost:where:)`` |
| Refresh once | many changes call for one reaction | a file list during a large copy | ``Hotfolder/Hotfolder/changes(settlingFor:atMost:where:)`` |
| Ignore short-lived files | temporary files should not count | downloads, office lock files | `debounceInterval` in ``WatcherConfig`` |
| A file another program writes | your app should follow a file it does not own | settings edited in a text editor | ``Hotfolder/Hotfolder/changes(settlingFor:atMost:where:)`` with a filter |
| Several folders as one | a move between folders should be one event | a library in several folders | ``Hotfolder/Hotfolder/changes(in:settlingFor:atMost:where:)`` |
| Folders that come and go | users add and remove folders while the app runs | a sidebar with chosen folders | ``HotfolderWatcher/add(_:)``, ``HotfolderWatcher/remove(_:)`` |
| A service without a UI | the settings come from a file | a converter on a Linux server | ``WatcherConfig/load(from:)`` |

The examples leave out the setup, which is the same every time:

```swift
let watcher = HotfolderWatcher.shared
try await watcher.setup(
    WatcherConfig(watchInterval: 0.5, enumerationOptions: [.skipsHiddenFiles])
)
_ = try await watcher.add(hotfolder).get()
try await watcher.startWatching()
```

Get the sequence *before* the watcher starts: it delivers the changes from then on, not earlier ones.

## Import folder

You need this when files dropped into a folder should be processed. *Example: a scanner saves to "Inbox", and
the app files every document.*

![Timeline of one file: created, a pause while it is written, modified when it is closed; a batch follows after
each.](usecase-import.svg)

- A batch arrives once the folder has been quiet for the given time, so a group of files is handled together.
- A large file can be in two batches: macOS reports it when it appears and again when the program that writes it
  closes it, but not in between.
- So import what can be read completely. The rest comes back with the next batch.

```swift
for await batch in inbox.changes(settlingFor: .seconds(2)) {
    for file in Set(batch.map(\.url)) {
        // Deleted again, or not complete yet.
        guard let document = try? Document(contentsOf: file) else { continue }
        archive.add(document)
    }
}
```

Files that were in the folder before the watcher started are not reported. List the folder once at launch.

## Refresh once after many changes

You need this when many changes call for one reaction. *Example: a file list that should be read again once after
two hundred files were copied, not two hundred times.*

![Many changes in a row, a quiet second, then one list and one refresh.](usecase-refresh.svg)

- The wait starts again with every change, so a copy that is still running is not interrupted.
- `atMost` limits it for folders that never come to rest: by default ten times the quiet time.
- Every change is in the list, in order.

```swift
struct FileList: View {
    let folder: Hotfolder
    @State private var files: [URL] = []

    var body: some View {
        List(files, id: \.self) { Text($0.lastPathComponent) }
            .task {
                let batches = folder.changes(settlingFor: .seconds(1))
                files = contents(of: folder.path)
                for await _ in batches { files = contents(of: folder.path) }
            }
    }
}
```

The task ends with the view, and with it the sequence.

## Ignore short-lived files

You need this when temporary files should not count. *Example: a program writes `report.tmp` and deletes it a
moment later.*

![A temporary file that is created and deleted within the interval is not reported; another file is reported
after it.](usecase-shortlived.svg)

- Works per item: what happens to one file within the interval is merged to its net effect.
- Created and deleted is nothing, deleted and created is `modified`.
- It applies to every Hotfolder of the watcher, and every change arrives later by the interval.

```swift
try await watcher.setup(WatcherConfig(watchInterval: 0.5, debounceInterval: 2))

for await change in hotfolder.changes {
    print(change)  // without files that lived for less than two seconds
}
```

Debouncing and batches solve different problems and can be combined: <doc:HowChangesAreReported>.

## A file another program writes

You need this when your app should follow a file that it does not own. *Example: settings that users edit in a
text editor, or a database that a command-line tool writes to.*

![Another program writes config.json; the folder reports it, and the app reads the file
again.](usecase-otherprogram.svg)

- Watch the folder, not the file: many programs replace a file when they save it.
- The filter decides what counts. Other changes in the folder are dropped and don't prolong the wait.

```swift
let changes = folder.changes(settlingFor: .milliseconds(300)) { change in
    change.url.lastPathComponent == "config.json"
}
for await _ in changes {
    // Keeps the old settings if the file can't be read.
    settings = (try? Settings(contentsOf: file)) ?? settings
}
```

## Several folders as one

You need this when a move between folders should be one event. *Example: a library in several folders,
where a project is moved from one to another.*

![A project moves from folder A to folder B; both changes arrive in one list.](usecase-severalfolders.svg)

- A move arrives as `deleted` in one folder and `created` or `modified` in the other. Read together, both are in
  the same list. The order is kept within each folder, not between them.
- On macOS, only the folder that was moved is reported, not what is inside it.
- Between two disks nothing is moved: every file is copied and then deleted, and all of that is in the list.

```swift
let batches = Hotfolder.changes(in: [projects, archive], settlingFor: .seconds(1))
for await batch in batches {
    library.rescan(batch.map(\.url))  // once, with both sides of the move
}
```

## Folders that come and go

You need this when users add and remove folders while the app runs. *Example: a sidebar with folders that users
choose themselves.*

![Two folders report without interruption while a third one is added and removed
again.](usecase-comeandgo.svg)

- Adding or removing a folder does not touch the others: each has its own event source.
- Raise `maxHotfolderCount`; the default is 5.
- When the last folder is removed, the watcher stops. Call ``HotfolderWatcher/startWatching()`` after adding the
  next one; it does nothing if the watcher is already running.

```swift
actor WatchedFolders {
    private var tasks: [Hotfolder: Task<Void, Never>] = [:]

    func add(_ folder: Hotfolder) async throws {
        guard tasks[folder] == nil else { return }
        let changes = folder.changes
        tasks[folder] = Task { for await change in changes { handle(change) } }
        _ = try await HotfolderWatcher.shared.add(folder).get()
        try await HotfolderWatcher.shared.startWatching()
    }

    func remove(_ folder: Hotfolder) async {
        tasks.removeValue(forKey: folder)?.cancel()
        await HotfolderWatcher.shared.remove(folder)
    }
}
```

## A service without a UI

You need this when the settings come from a file. *Example: a converter that runs on a Linux server and is set up
by an administrator.*

![A JSON file configures the service; the service watches a folder and writes the results to another
one.](usecase-service.svg)

``WatcherConfig/load(from:)`` reads the settings from JSON:

```json
{
  "create_non_existing_folders": true,
  "watch_interval": 1.0,
  "max_hotfolder_count": 7,
  "enumeration_options": 4,
  "debounce_interval": 2
}
```

`enumeration_options` is the raw value of `FileManager.DirectoryEnumerationOptions`: 1 skips subfolders, 4 skips
hidden files, 5 both. `debounce_interval` is optional.

```swift
let config = try WatcherConfig.load(from: "/etc/converter/watcher.json").get()
try await HotfolderWatcher.shared.setup(config)
_ = try await HotfolderWatcher.shared.add(incoming).get()
try await HotfolderWatcher.shared.startWatching()

for await batch in incoming.changes(settlingFor: .seconds(2)) {
    await convert(batch.map(\.url), to: outgoing)
}
```

Write the results to a folder outside the one you watch, or they arrive as changes, too.
