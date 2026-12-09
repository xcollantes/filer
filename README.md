# Filer

A lightweight native macOS file manager for image and video work: real
cut/copy/paste, dense square thumbnails, a large side preview, Quick Move
keys for culling, and RAW+JPEG / Live Photo / sidecar files kept together
as one set. AppKit window shell with SwiftUI panels, Apple frameworks only.

## How it differs from Finder

- **Cut and paste.** Finder has no ⌘X for files. In Filer ⌘X then ⌘V
  moves them, across tabs and windows.
- **Previews on the side.** Finder's Gallery view puts the preview in the
  center. Filer shows it in a side panel and the grid stays in view.
- **Bigger thumbnails, less padding.** Square tiles fill each row edge to
  edge, 80–600 pt, instead of small icons with wide gaps.
- **File sets.** RAW+JPEG pairs, Live Photos and sidecars show as one tile,
  and every action moves, copies or trashes the whole set.
- **Quick Move.** 1–9 move the selection to a numbered folder and select
  the next item, for culling without dragging.
- **Video keys.** J/K/L shuttle and `,` / `.` frame step play a clip in the
  side panel without leaving the grid.
- **App-wide undo.** ⌘Z undoes any file operation from any window.
- **Conflicts first.** Name clashes are settled before anything moves, not
  halfway through a copy.
- **Paste images.** Pasting copied image data saves it as a file.
- **Safe shortcuts.** File keys only act on the grid or list, so ⌘⌫ in a
  rename or search field just edits text.
- **Power Menu.** ⌘K searches every menu command (with its shortcut),
  settings, and files and folders (Spotlight) from one box.

Status: milestone M1 ("daily driver"). Media edits and crop (M2) and the
remaining Finder parity (M3) are not built yet. The
full design lives in `docs/superpowers/specs/2026-12-07-filer-design.md`.

## Requirements

- macOS 26 on Apple Silicon
- Swift 6.2 Command Line Tools (Xcode is not needed)
- A code-signing identity (defaults to "Apple Development")

## Build and run

```sh
make test            # Swift Testing suite (temp folders + the real Trash)
make app             # release build, wraps and signs Filer.app
make run             # make app, then open Filer.app
make install         # copy Filer.app to /Applications
make app SIGN=-      # ad-hoc signing if you have no identity
make app CONFIG=debug
```

Always launch the bundle (`open Filer.app`), not the bare binary: the fixed
bundle id `local.filer.Filer` plus a stable signing identity keep macOS
folder-permission grants across rebuilds. Full Disk Access is optional; it
is only needed for protected folders.

Debug builds include a seam self-test that drives a real window with
synthetic key events and prints PASS/FAIL lines:

```sh
make app CONFIG=debug
open --stdout /tmp/filer.log --stderr /tmp/filer.log \
    --env FILER_SELFTEST=1 Filer.app; sleep 30; cat /tmp/filer.log
```

`FILER_PROBE=1` instead prints what the front window shows (entries,
visible tiles with thumbnails) and quits.

## Download for another Mac

`make dist` builds `Filer.zip`: signed with your Developer ID, hardened
runtime, notarized by Apple and stapled, so it opens on any Mac with macOS
26 on Apple Silicon without a Gatekeeper warning. Notarization needs your
Apple ID once, saved in the keychain (use an app-specific password from
account.apple.com):

```sh
xcrun notarytool store-credentials filer \
    --apple-id YOU@example.com --team-id CF3T9GKVQN
make dist                 # Filer.zip, takes a few minutes
```

Unzip and drag `Filer.app` to Applications. Switching your own copy between
`make install` (Apple Development) and the `make dist` build changes its
signature, so macOS asks for folder access once more.

## Keymap

Finder's standard shortcuts are kept. New or changed:

| Keys                   | Action                                           |
|------------------------|--------------------------------------------------|
| ⌘X / ⌘V                | Cut, then paste moves (Finder can't see our cut) |
| ⌥⌘V                    | Move item here                                   |
| ⌥⌘C                    | Copy path                                        |
| 1 … 9                  | Move to Quick Move slot, select next item        |
| ⌥⇧1 … ⌥⇧9              | Copy to Quick Move slot                          |
| ⌘Z / ⇧⌘Z               | Undo / redo any file operation (app-wide)        |
| Space / ⌘Y             | Quick Look (arrows step through)                 |
| Return                 | Rename inline (base name selected)               |
| ⌘O / ⌘↓ / double-click | Open                                             |
| ⌘E                     | Open in your image or video editor (Settings)    |
| ⇧⌘E                    | Eject the current volume                         |
| ⌘D / ⇧⌘N               | Duplicate / new folder                           |
| ⌘⌫ / ⌥⌘⌫               | Move to Trash / delete immediately (confirmed)   |
| ⌃⌘1 / ⌃⌘2              | Grid / list                                      |
| ⌘+ / ⌘− / pinch        | Tile size (80–600 pt)                            |
| ⇧⌘P / ⌘I               | Side preview / jump to its info                  |
| Esc                    | Leave a metadata field (edits save as you type)  |
| ⇧⌘.                    | Show hidden files                                |
| ⌘[ / ⌘] / ⌘↑           | Back / forward / enclosing folder                |
| ⇧⌘G                    | Go to Folder (Tab completes the path)            |
| ⌘K                     | Power Menu: commands, settings, files, folders   |
| ⌃⌘T                    | Add folder to the sidebar                        |
| ⌘T / ⌘N                | New tab / new window                             |
| ⌘-click / ⌘-double-click | Sidebar / folder: open in a new tab            |
| ⌘1–⌘8 / ⌘9             | Show that tab / the last tab                     |
| ⌘F                     | Filter the current folder                        |

With one video selected in the grid: J / K / L shuttle (−4× … 4×), `,` /
`.` step a frame, Tab moves focus to the player (Space, ←/→), Esc returns to
the grid.

File commands only act while the grid or list has the keyboard, so ⌘C,
⌘V, ⌘⌫ and 1 inside the rename or search field just edit text.

Every shortcut above is a default. Filer › Settings › Shortcuts lists every
command, menu items and grid keys alike (Space, Return, J/K/L…): click one
and press new keys, right-click to clear or restore it. A key already in
use moves to the new command, so no two commands share one.

Filer › Export Settings… saves shortcuts, Favorites, Quick Move and the
General settings to a JSON file; Import Settings… loads one, on this Mac
or another. Shortcuts are keyed by command, so a file from an older Filer
still imports: commands since removed are skipped (and listed), new ones
keep their defaults, and folders missing on this Mac are left out.

## How it behaves

- **File sets.** Same folder + same base name → one tile showing the
  JPEG/HEIC, with a badge (`RAW+JPG`, `LIVE`, `+XMP`). Move, copy, cut,
  paste, drag, trash, rename and Quick Move carry every member; Keep Both
  numbers the whole set (`IMG_1 2.CR3` + `IMG_1 2.JPG`). View › Group File
  Sets off shows members separately.
- **Data safety.** Trash, never silent delete. Name conflicts are settled
  before anything moves (Keep Both / Replace / Skip, apply to all); Replace
  sends the old item to the Trash. Copies never overwrite. A cross-volume
  move deletes the source only after the copy is verified. Cancelling a
  copy removes only its own partial item. Undoing a creation moves it to
  the Trash.
- **Metadata.** The side panel edits a photo's or video's description,
  title, keywords, creator, copyright and date taken, and can remove its
  location. JPEG and HEIC are rewritten in place without re-encoding,
  PNG is re-encoded losslessly, and the values land in XMP, EXIF and
  IPTC alike. RAW files are never touched: edits go to `<name>.xmp`
  beside them (a RAW+JPEG set gets both). MOV/MP4 are re-exported
  without re-encoding, with progress in the toolbar; MP4 can't store
  keywords. TIFF stays read-only. ⌘Z restores the original file; a
  sidecar Filer created goes to the Trash.
- **Strip on drag.** With View › Strip Metadata When Dragging on (the
  default), JPEG, HEIC, PNG and TIFF photos dragged out of Filer (into a
  browser upload, Mail, Finder) are metadata-free copies: no GPS,
  camera, dates, captions or XMP, only orientation and colour profile.
  JPEG keeps its exact image data; PNG and TIFF are re-encoded
  losslessly, HEIC at high quality. Sidecars and Live Photo movies stay
  behind. RAW, video and other files are dragged as originals. A drop
  back into Filer moves or copies the originals; a drop on Finder gets
  the copy, so turn the setting off to drag originals there.
- **Quick Move.** Drop folders into the sidebar's Quick Move section
  (or File › Add to Quick Move), reorder by dragging, remove with a
  right-click.

## Layout

```
Sources/Filer/
  main.swift            app delegate, menu table, tabs restore, Settings
  Window.swift          window controller, split view, toolbar, Go/View
  Model.swift           FileItem, Entry + file sets, BrowserModel, FSEvents
  Content.swift         file commands + validation, Quick Look, rename
  Grid.swift            fill-width layout, thumbnails, tile, grid view
  GridController.swift  grid data source, drag & drop, inline rename
  List.swift            NSOutlineView list
  FileOps.swift         copy engine, moves/trash, undo, conflicts, HUD
  Pasteboard.swift      cut/copy/paste decisions, drop rules, drag-out
                        metadata stripping
  Sidebar.swift         Favorites, Quick Move, Locations
  Inspector.swift       side preview, player keys, metadata editor
  Metadata.swift        info rows, photo + sidecar metadata read/write
  VideoMetadata.swift   MOV/MP4 metadata read/write
  Shortcuts.swift       rebindable shortcuts + Settings tab
  PowerMenu.swift       ⌘K search over commands, settings and files
  SettingsFile.swift    settings export / import
  SelfTest.swift        debug-only seam self-test
Tests/FilerTests/       Swift Testing suite
```
