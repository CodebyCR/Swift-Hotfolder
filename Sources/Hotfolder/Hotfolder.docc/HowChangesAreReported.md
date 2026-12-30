# How changes are reported

What arrives for a new, changed, replaced or moved item, on which platform, and how to merge or collect it.

## Overview

A change passes four stages on its way to your code:

1. **The operating system** reports it to the event source of the Hotfolder. Within `watchInterval`, repeated
   modifications of an item are reported at most once.
2. **The filter** drops hidden items and the content of subfolders, if `enumerationOptions` say so.
3. **The debouncer** merges the changes of each item, if `debounceInterval` is set.
4. **The reader** gets every change at once with ``Hotfolder/Hotfolder/changes``, or one list with
   ``Hotfolder/Hotfolder/changes(settlingFor:atMost:where:)``.

## What arrives

| What happens | Reported |
|---|---|
| An item is created | `created` |
| A file is written | `modified`; on macOS when the program closes the file |
| A file is saved by moving a new one over it (atomic save) | On macOS `modified`, or `created` if the file was not reported before; on Linux `created` |
| An item is deleted | `deleted` |
| An item is created and deleted within one interval | `created`, then `deleted` |
| An item is deleted and created again within one interval | `deleted`, then `created` |
| An item is renamed or moved within the Hotfolder | `deleted` for the old path, `created` or `modified` for the new one |
| A folder is moved into the Hotfolder | On macOS `created` or `modified` for the folder, nothing for its content |

A `modified` can follow right after a `created`. So treat both as "this item is there, look at it", and don't
count on a `created` for every new item.

A program that saves a file often creates a temporary one beside it. Those changes are reported, too, unless you
debounce or filter them.

> Note: On macOS, ``Change/url`` is the resolved path: a Hotfolder at `/tmp/Inbox` reports
> `/private/tmp/Inbox/…`. Resolve symbolic links before you compare paths.

## Debouncing or batches

| | `debounceInterval` | `changes(settlingFor:)` |
|---|---|---|
| Works on | each file or folder by itself | the whole Hotfolder, or several |
| Reports | the net effect per item | all changes as one list, in order |
| Set | once for the watcher | per sequence |
| Good for | temporary files, atomic saves | reacting once to many changes |

Twenty new files are twenty changes with debouncing and one list in batches. A file that is created and deleted
right away is nothing with debouncing and two entries in a batch. With both, a batch holds the merged changes.

| Within the debounce interval | Reported |
|---|---|
| created → deleted | nothing |
| created → modified | `created` |
| deleted → created | `modified` |
| modified → deleted | `deleted` |

The interval starts with the first change of an item and is not extended: a file that is written all the time is
still reported once per interval.

## Platforms

| Platform | API | Per Hotfolder | Limits |
|---|---|---|---|
| macOS | FSEvents | one stream | – |
| Linux, Android | inotify | one instance, one watch per folder | `max_user_instances` and `max_user_watches` in `/proc/sys/fs/inotify` |
| Windows | `ReadDirectoryChangesW` | one handle and one thread | – |

If very many changes happen at once, the queue of the system can overflow, and changes are lost. On Linux and
Windows a warning is logged then. An app that must not miss anything reads the folder again from time to time.

## Nested Hotfolders

A Hotfolder inside another one can be watched as well. On macOS and Linux, a change below the inner one is
reported by the inner one only. On Windows, both report it.
