# Filer

A lightweight native macOS file manager for image and video work: real
cut/copy/paste, dense square thumbnails, a large side preview, Quick Move
keys for culling, and RAW+JPEG / Live Photo / sidecar files kept together
as one set. AppKit window shell with SwiftUI panels, Apple frameworks only.

![Filer showing a folder of photos as square tiles, with the side panel
open](docs/screenshots/hero.png)

**[Download Filer.zip](https://github.com/xcollantes/filer/releases/latest/download/Filer.zip)**
(macOS 26, Apple Silicon, notarized). Unzip and drag `Filer.app` to
Applications.

## Highlights

- **File sets.** Turn on View › Group File Sets and RAW+JPEG pairs, Live
  Photos and sidecars show as one tile, marked with a stack icon, and
  every action moves, copies or trashes the whole set.
- **Quick Move.** 1–9 move the selection to a numbered folder and select
  the next item, for culling without dragging.
- **Cut and paste.** ⌘X then ⌘V moves files, across tabs and windows.
- **Big square tiles.** 80–600 pt, edge to edge, with no wide gaps. Folder
  tiles show up to four of the photos inside.
- **Side panel.** A large preview beside the grid, in the picture's own
  shape: it plays video with J/K/L and `,` / `.` frame step, loops clips
  of up to 30 seconds, and edits a photo's or video's metadata.
- **Convert images.** File › Image › Convert to JPEG, PNG, HEIC or TIFF
  writes an upright copy of each selected photo, RAW included, with its
  metadata.
- **Watermark photos.** File › Image › Add Watermark… stamps white or
  black text in four sizes, or your logo, in the corner of a copy of each
  selected photo.
- **Strip all metadata.** Right-click › Strip All Metadata writes a
  metadata-free copy of each selected photo beside it, as
  `IMG_1-stripped.jpg`.
- **Save a video's frame.** ⌘L writes the final frame of each selected
  video, or the one in the side player, as a PNG beside it. ⇧⌘L writes
  the frame the side player is showing, as `clip @ 0m03s.png`.
- **Power Menu.** ⌘K searches every menu command (with its shortcut),
  settings, and files and folders (Spotlight) from one box, and changes
  settings in place.
- **Quick Open.** ⌘P fuzzy-finds any file or folder below the current
  folder by name, most recently modified or added first.
- **Home Page.** Go › Home Page shows the Filer logo embossed on gray,
  and Settings can open every new window there.
- **Safe by default.** Name clashes are settled before anything moves,
  Replace sends the old item to the Trash, and ⌘Z undoes any file
  operation from any window. File keys only act on the grid or list, so
  ⌘⌫ in a rename or search field just edits text.

## Filer vs Finder

| What you can do                                   | Filer | Finder                 |
|---------------------------------------------------|:-----:|------------------------|
| Cut with ⌘X, then paste with ⌘V to move files     |   ✅   | ❌ ⌘C, then ⌥⌘V         |
| See RAW+JPEG, Live Photo and sidecars as one item |   ✅   | ❌ one icon per file    |
| Move the selection to a folder with one key (1–9) |   ✅   | ❌                      |
| Square thumbnails up to 600 pt, edge to edge      |   ✅   | ❌ icons up to 512 pt   |
| See the photos inside a folder on its tile        |   ✅   | ❌                      |
| Shuttle video with J/K/L, step frames with , / .  |   ✅   | ❌                      |
| Edit caption, title, keywords, creator, date      |   ✅   | ❌ read-only            |
| Remove a photo's location                         |   ✅   | ❌                      |
| Strip GPS and camera data from photos dragged out |   ✅   | ❌                      |
| Settle name clashes before anything moves         |   ✅   | ❌ asks during a copy   |
| Keep a replaced item in the Trash                 |   ✅   | ❌                      |
| Paste copied image data as a file                 |   ✅   | ❌                      |
| Watermark many photos at once                     |   ✅   | ❌                      |
| Search commands, settings and files in one box    |   ✅   | ❌ Help menu, Spotlight |
| Fuzzy-find a file or folder by name (⌘P)          |   ✅   | ❌ substring only (⌘F)  |
| Rebind every shortcut, grid keys included         |   ✅   | ❌ menu items only      |
| Blur every thumbnail and preview (⇧⌘B)            |   ✅   | ❌                      |

## A closer look

### Power Menu

<img src="docs/screenshots/power-menu.png" width="640"
  alt="Power Menu: a search box above menu commands with their shortcuts">

⌘K opens one box for every menu command (with its shortcut), every
setting, and files and folders from Spotlight, most recently modified or
added first. Settings change right there: on/off settings flip in place
(the checkmark shows their state), and the editor, terminal and
new-window folder rows open a chooser.

⌘P opens the same box for files and folders alone: everything below the
current folder (hidden files and package contents aside), matched
fuzzily so `phto` finds `photo.jpg`. A name that starts with what you
type comes first, then names that contain its letters in order, then
paths, each most recently modified or added first; matched letters show
in bold. Before you type, it lists the 10 most recent.
Spaces split the query into pieces that must all match, and a `/` matches
against the path.

### Quick Move and folder tiles

![Sidebar with Quick Move folders numbered 1 to 3, beside folder tiles that
show the photos inside](docs/screenshots/quick-move.png)

Press 1, 2 or 3 to move the selection into Keepers, Maybe or Rejects; the
next item is selected, so culling is one key per photo. ⌥⇧1–9 copy
instead. Folder tiles show up to four of the photos inside.

### Strip EXIF and metadata on drag

Drag a photo out of Filer (into a browser upload, Mail, Finder) and what
lands there is a copy with everything revealing removed:

- **Location:** GPS coordinates, altitude, direction and speed.
- **Camera and lens:** make, model, serial numbers, lens and exposure
  settings, and the maker notes where cameras hide extra data.
- **Dates:** when the photo was taken, digitized and edited.
- **Words:** captions and descriptions, title, keywords, creator,
  copyright, and editing software.
- **XMP and IPTC:** Lightroom and Photoshop edit history, ratings, face
  regions and every other embedded field.
- **Hidden images:** the embedded preview, extra frames, depth and
  portrait mattes, and HDR gain maps.
- **Companions:** a RAW+JPEG set or Live Photo sends only the photo,
  not its sidecars or movie.

Only the pixels, orientation (so it isn't sideways) and colour profile
stay. Works for JPEG, HEIC, PNG and TIFF; RAW and video files are dragged
as they are. If a photo can't be cleaned, it's left out of the drag
rather than sent with its metadata.

On by default; turn it off in Settings or View › Strip Metadata When
Dragging.

### Metadata and video in the side panel

<table>
  <tr>
    <td><img src="docs/screenshots/metadata.png" width="300"
      alt="Side panel editing a photo's caption, title, keywords, creator,
      copyright, date taken and location"></td>
    <td><img src="docs/screenshots/video.png" width="300"
      alt="Side panel playing a video, with duration, resolution, frame
      rate and codec below"></td>
  </tr>
  <tr>
    <td>Edits save as you type, into XMP, EXIF and IPTC. RAW files get an
      XMP sidecar and are never touched. Remove strips the location.</td>
    <td>J/K/L shuttle from −4× to 4×, <code>,</code> / <code>.</code> step
      a frame, and the grid keeps the keyboard.</td>
  </tr>
</table>

### Rebind anything

<img src="docs/screenshots/shortcuts.png" width="420"
  alt="Settings, Shortcuts tab: every command with its shortcut">

Settings › Shortcuts lists every command, grid keys included. Click one and
press new keys.

### Blur for screen sharing

![The grid with every thumbnail blurred](docs/screenshots/blur.png)

View › Blur Images (⇧⌘B) blurs every thumbnail and preview, and Settings
can turn it on whenever Filer opens.

Status: milestone M1 ("daily driver"). Media edits and crop (M2) and the
remaining Finder parity (M3) are not built yet. The
full design lives in `docs/superpowers/specs/2026-12-07-filer-design.md`.

### File sets

![Tiles with RAW+JPG, LIVE and +XMP badges; the side panel lists both files
of the selected set](docs/screenshots/file-sets.png)

`Royale with Cheese.JPG` and `Royale with Cheese.CR3` are one tile with a
`RAW+JPG` badge, and the side panel lists both. `Mia Wallace` adds an XMP
sidecar (`RAW+JPG +XMP`) and `Five Dollar Shake` is a Live Photo (`LIVE`).
Moving, copying, renaming or trashing the tile takes every file with it.
Pairing is off until you turn on View › Group File Sets (or the setting
in Settings › General); the choice covers every window and is
remembered.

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

Publish it as the release the README's download link points at:

```sh
gh release create v0.1 Filer.zip --title "Filer 0.1"
```

Unzip and drag `Filer.app` to Applications. Switching your own copy between
`make install` (Apple Development) and the `make dist` build changes its
signature, so macOS asks for folder access once more.

## Keymap

Finder's standard shortcuts are kept. New or changed:

| Keys                     | Action                                           |
|--------------------------|--------------------------------------------------|
| ⌘X / ⌘V                  | Cut, then paste moves (Finder can't see our cut) |
| ⌥⌘V                      | Move item here                                   |
| ⌥⌘C                      | Copy path                                        |
| 1 … 9                    | Move to Quick Move slot, select next item        |
| ⌥⇧1 … ⌥⇧9                | Copy to Quick Move slot                          |
| ⌘Z / ⇧⌘Z                 | Undo / redo any file operation (app-wide)        |
| Space / ⌘Y               | Quick Look (arrows step through)                 |
| Return                   | Rename inline (base name selected)               |
| ⌘O / ⌘↓ / double-click   | Open                                             |
| ⌘E                       | Open in your image or video editor (Settings)    |
| ⌘L                       | Save the last frame of a video as a PNG          |
| ⇧⌘L                      | Save the frame the side player is showing        |
| ⌥⌘T                      | Open a terminal at the selection (Settings)      |
| ⇧⌘E                      | Eject the current volume                         |
| ⌘D / ⇧⌘N                 | Duplicate / new folder                           |
| ⌘⌫ / ⌥⌘⌫                 | Move to Trash / delete immediately (confirmed)   |
| ⌃⌘1 / ⌃⌘2                | Grid / list                                      |
| ⌘+ / ⌘− / pinch          | Tile size (80–600 pt)                            |
| ⇧⌘P / ⌘I                 | Side preview / jump to its info                  |
| ⌥⌘1 / ⌥⌘2 / ⌥⌘3          | Focus sidebar / files / side preview             |
| ⌥⌘E                      | Edit the description in the side preview         |
| Esc                      | Leave a metadata field (edits save as you type)  |
| ⇧⌘.                      | Show hidden files                                |
| ⌘[ / ⌘] / ⌘↑             | Back / forward / enclosing folder                |
| ⇧⌘G                      | Go to Folder (Tab completes the path)            |
| ⌘K / click title icon    | Power Menu: commands, settings, files, folders   |
| ⌘P                       | Quick Open: files and folders below this folder  |
| ⌃⌘T                      | Add folder to the sidebar                        |
| ⌘T / ⌘N                  | New tab / new window                             |
| ⌘-click / ⌘-double-click | Sidebar / folder: open in a new tab              |
| ⌘1–⌘8 / ⌘9               | Show that tab / the last tab                     |
| ⌘F                       | Filter the current folder                        |

With one video selected in the grid: J / K / L shuttle (−4× … 4×), `,` /
`.` step a frame, Tab moves focus to the player (Space, ←/→), Esc returns to
the grid.

File commands only act while the grid or list has the keyboard, so ⌘C,
⌘V, ⌘⌫ and 1 inside the rename or search field just edit text.

Every shortcut above is a default. Filer › Settings › Shortcuts lists every
command, menu items and grid keys alike (Space, Return, J/K/L…): click one
and press new keys, right-click to clear or restore it. A key already in
use moves to the new command, so no two commands share one.

The current shortcuts also show in the right-click menu, the toolbar's
tooltips and Sort menu, the filter field, and beside sidebar folders.

Filer › Export Settings… saves shortcuts, Favorites, Quick Move and the
General settings to a JSON file; Import Settings… loads one, on this Mac
or another. Shortcuts are keyed by command, so a file from an older Filer
still imports: commands since removed are skipped (and listed), new ones
keep their defaults, and folders missing on this Mac are left out.

## How it behaves

- **File sets.** Same folder + same base name → one tile showing the
  JPEG/HEIC, with a stack icon and a badge (`RAW+JPG`, `LIVE`, `+XMP`).
  Move, copy, cut, paste, drag, trash, rename and Quick Move carry every
  member; Keep Both numbers the whole set (`IMG_1 2.CR3` + `IMG_1 2.JPG`).
  Off by default: View › Group File Sets (or Settings) turns it on for
  every window, and Filer remembers it.
- **Opens as you left it.** New tabs, windows and the next launch start
  with the last tile size, sort, grid or list, names and Fit Whole Image,
  and windows with the last size and panel widths. The Images / Videos
  switch and the name filter are not kept; opening another folder clears
  the name filter.
- **Data safety.** Trash, never silent delete. Name conflicts are settled
  before anything moves (Keep Both / Replace / Skip, apply to all); Replace
  sends the old item to the Trash. Copies never overwrite. A cross-volume
  move deletes the source only after the copy is verified. Cancelling a
  copy removes only its own partial item. Undoing a creation moves it to
  the Trash.
- **Metadata.** The side panel edits a photo's or video's description,
  title, keywords, creator, copyright and date taken, and can remove its
  location. Pictures are never re-encoded, and the values land in XMP,
  EXIF and IPTC alike. JPEG and PNG keep everything else in the file:
  prompts, workflows, comments and Content Credentials (which will report
  that the file changed after signing). Removing the location drops
  those too, since they may repeat it. RAW files are never touched: edits go to `<name>.xmp`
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
- **Convert.** File › Image › Convert to JPEG / PNG / HEIC / TIFF (also in
  ⌘K) writes a copy beside each selected image under the same name with the
  new extension (`IMG_1.png`, or `IMG_1 2.png` when taken); the original
  stays. The orientation is applied to the pixels, so the copy is upright
  everywhere, and EXIF, GPS, IPTC and XMP come along. JPEG and HEIC are
  saved at 90% quality. RAW files are developed with macOS defaults; a
  GIF or multi-page TIFF gives its first frame. ⌘Z moves the copies to
  the Trash. With Group File Sets on, a copy with the same base name
  joins the original's file set.
- **Watermark.** File › Image › Add Watermark… (also in ⌘K) stamps white
  or black text (Small, Medium, Large or Extra Large) or a logo image (a
  PNG with transparency works best) in the bottom-right corner at 60%
  opacity, sized to the photo, and writes `IMG_1 watermark.jpg` beside
  each selected image (`IMG_1 watermark 2.jpg` when taken); the original
  stays. JPEG, PNG, HEIC and TIFF keep their format; RAW, GIF and the
  rest become JPEG. The copy is upright and keeps EXIF, GPS, IPTC and
  XMP, like Convert. Filer remembers the last text, size, choice and
  logo. ⌘Z moves the copies to the Trash.
- **Strip All Metadata.** Right-click a photo (also File › Image and ⌘K)
  to write `IMG_1-stripped.jpg` beside each selected JPEG, HEIC, PNG or
  TIFF (`IMG_1-stripped 2.jpg` when taken), cleaned the same way as Strip
  on drag; the original stays. A photo that can't be cleaned gives an
  error, not a copy. ⌘Z moves the copies to the Trash.
- **Home Page.** Go › Home Page swaps the files for the Filer logo,
  embossed on gray. The sidebar and toolbar stay, nothing is selected (so
  file commands are off), and opening any folder from the sidebar, the Go
  menu or ⌘K brings the files back. Settings › New windows open on the
  Home Page starts every new window and ⌘T tab there; restored tabs still
  open their folders.
- **Quick Move.** Drop folders into the sidebar's Quick Move section
  (or File › Add to Quick Move), reorder by dragging, remove with a
  right-click.

## Layout

```
Sources/Filer/
  main.swift            app delegate, menu table, tabs restore, Settings
  Window.swift          window controller, split view, toolbar, Go/View
  Model.swift           FileItem, Entry + file sets, BrowserModel, FSEvents
  Content.swift         file commands + validation, Quick Look, rename,
                        Home Page
  Grid.swift            fill-width layout, thumbnails, tile, grid view
  GridController.swift  grid data source, drag & drop, inline rename
  List.swift            NSOutlineView list
  FileOps.swift         copy engine, moves/trash, undo, conflicts, HUD
  Pasteboard.swift      cut/copy/paste decisions, drop rules, drag-out
                        metadata stripping
  Convert.swift         File › Convert to JPEG / PNG / HEIC / TIFF
  Watermark.swift       File › Add Watermark: drawing the mark, sheet
  Sidebar.swift         Favorites, Quick Move, Locations
  Inspector.swift       side preview, player keys, metadata editor
  Metadata.swift        info rows, photo + sidecar metadata read/write
  VideoMetadata.swift   MOV/MP4 metadata read/write
  Shortcuts.swift       rebindable shortcuts + Settings tab
  PowerMenu.swift       ⌘K search over commands, settings and files;
                        sets settings in place
  QuickOpen.swift       ⌘P fuzzy file and folder search
  SettingsFile.swift    settings export / import
  SelfTest.swift        debug-only seam self-test
Tests/FilerTests/       Swift Testing suite
```
