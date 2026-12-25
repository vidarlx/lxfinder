# lxplore

A small file manager for macOS that works like Windows Explorer. I made it for myself.

## What it does

- Icon or list view, sorting by name, size, type or date
- Several windows, or two panes in one window
- Copy, cut and paste files with Ctrl+C / X / V (or ⌘)
- Drag and drop between windows, panes and the folder tree
- Asks when a name already exists: keep both, replace, skip or cancel
- Delete with Del, always to the Trash
- Rename, new folder, properties with folder sizes
- Sidebar with places and disks, or a folder tree that follows where you are
- Eject external disks, disk images and vaults
- Back, forward, up, and a path you can type
- Show hidden files
- Skins: System, XP Dark, Midnight, Paper (gear icon)

## Keys

| Key | Action |
|---|---|
| Enter | Open |
| F2 | Rename |
| Del or Backspace | Move to Trash |
| Alt+Enter | Properties |
| Alt+Up / Left / Right | Up / Back / Forward |
| F5 | Refresh |
| Ctrl+N | New window |
| Tab | Other pane |
| ⌘1 / ⌘2 | Icons / List |
| ⌘T / ⌘D | Folder tree / Two panes |
| ⌘⇧N | New folder |
| ⌘L | Edit path |
| ⌘E | Eject |

Alt is the Option key. On a laptop, F-keys may need Fn.

## What it doesn't do

I haven't needed these so far:

- Search
- Undo
- Tabs
- Previews: no Quick Look, no image thumbnails
- Merging folders (replacing a folder replaces all of it)
- Zip and unzip
- "Open with"
- Editing permissions or tags
- Connecting to network servers
- Cancelling a copy that has started, or a progress bar (it only shows a file count)

## Install

Needs macOS 15 or later and Apple's command line tools (`xcode-select --install`). Xcode isn't needed.

```sh
git clone https://github.com/vidarlx/lxfinder.git
cd lxfinder
./build.sh
cp -R lxplore.app /Applications/
open /Applications/lxplore.app
```

To update, run `git pull`, `rm -rf /Applications/lxplore.app`, then build and copy again.

macOS may ask for access to Desktop, Documents, Downloads or external disks the first time you open them.

`./test.sh` runs the tests. They use temporary folders and a temporary disk image.
