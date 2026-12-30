---
name: adopting-hotfolder
description: Watch folders from a Swift app or service with the Hotfolder package (macOS, Linux, Windows). Use when adding Swift-Hotfolder to a project, writing code that contains `import Hotfolder`, choosing between single changes, batches (`changes(settlingFor:)`) and `debounceInterval`, adding and removing folders at runtime, updating from a version before 2.1, or debugging missing, doubled or late file changes.
---

# Adopting Hotfolder

Hotfolder reports what is created, modified and deleted in folders. The operating system pushes the
changes; nothing is polled. One watcher serves the whole app, and every folder is read as an async
sequence.

Documentation: https://swiftpackageindex.com/CodebyCR/Swift-Hotfolder/documentation. *Common use
cases* has a picture and code for each case below, *How changes are reported* has the exact rules.
The same articles are in `Sources/Hotfolder/Hotfolder.docc`.

## 1. Add the package

```swift
.package(url: "https://github.com/CodebyCR/Swift-Hotfolder.git", from: "2.2.1")
```

```swift
.product(name: "Hotfolder", package: "Swift-Hotfolder")
```

Needs Swift 6.2 and macOS 14, Linux or Windows. Not for iOS. Don't go below 2.2.1: before it,
adding or removing a folder could lose changes in the others.

## 2. Set up, subscribe, start

Keep this order:

```swift
import Foundation
import Hotfolder

let inbox = Hotfolder(at: folderURL)          // or Hotfolder(atPath: "~/Inbox"), nil for an empty path
let watcher = HotfolderWatcher.shared
try await watcher.setup(WatcherConfig(watchInterval: 0.5, enumerationOptions: [.skipsHiddenFiles]))
_ = try await watcher.add(inbox).get()        // creates the folder if it is missing

let changes = inbox.changes                   // before the start
try await watcher.startWatching()
for await change in changes { handle(change) }
```

- `setup` throws while the watcher is running. Its settings apply to every folder.
- `add` returns a `Result`. Call `.get()`, or the error goes unnoticed.
- `startWatching` returns `false` without a folder, and does nothing if the watcher already runs.
- `maxHotfolderCount` is 5 by default. Raise it if users choose the folders.

## 3. Pick how to read

| The app needs … | Use |
|---|---|
| every change at once | `hotfolder.changes` |
| one reaction to many changes (reload a list, scan again, import) | `hotfolder.changes(settlingFor: .seconds(1))` |
| the same for several folders, so a move between them is one batch | `Hotfolder.changes(in: [a, b], settlingFor: .seconds(1))` |
| to follow one file | watch its folder, with the `where:` filter on the file name |
| no temporary files | `debounceInterval` in `WatcherConfig` |

Don't build your own timer around `changes`: `changes(settlingFor:)` is that timer. `atMost:` limits
the wait for a folder that never rests (default: ten times the quiet time).

`debounceInterval` merges the changes of **each item**, for the whole watcher. Batches collect the
changes of **the whole folder**, per sequence. Twenty new files are twenty changes with debouncing
and one batch with `settlingFor`. Both can be combined.

## 4. What goes wrong easily

- **Changes from before the subscription are gone.** List the folder once at launch for what is
  already there.
- **Two `Hotfolder` values for one path are equal but don't share their changes.** Read from the
  value that was added, or from a copy of it. A second `Hotfolder(at:)` for the path stays silent.
- **`created` and `modified` both mean "this item is there, look at it".** An atomic save or a move
  can arrive as either. Don't wait for a `created`.
- **A large file is reported before it is complete.** macOS reports it when it appears and again when
  it is closed. Skip what can't be read yet; it comes back.
- **A moved folder is one change** on macOS, without any for its content. Look inside it yourself.
- **Compare resolved paths.** On macOS a Hotfolder at `/tmp/Inbox` reports `/private/tmp/Inbox/…`.
- **Don't write results into the watched folder,** or they arrive as changes.
- **`remove` and `stop` don't end the sequence.** Cancel the task that reads it. After the last
  folder is removed the watcher stops: call `startWatching()` again after the next `add`.
- **Very many changes at once can overflow the queue of the system,** and changes are lost. If nothing
  may be missed, scan the folder from time to time as well.

## 5. Update from an older version

- Before 2.1.0: product and module were `Swift-Hotfolder` / `Swift_Hotfolder`, now both are
  `Hotfolder`. `WatcherConfig(...)` only throws, so drop the `!` or `?` behind it.
- `createSubject`, `modifySubject` and `deleteSubject` (Combine) are deprecated. Use `changes`.
- Inside the module name, `Hotfolder.Change` looks for a member of the type. Write `Change`.

## 6. Test it

Use a new temporary folder per test and subscribe before `startWatching()`. `HotfolderWatcher.shared`
is one for the whole process, so tests that use it run `.serialized`. Give changes a few seconds to
arrive, and put a time limit on the test instead of waiting for an exact moment.

To test only your handling, no watcher is needed: `hotfolder.publish(change: .created(url))` sends a
change to every sequence of that Hotfolder.
