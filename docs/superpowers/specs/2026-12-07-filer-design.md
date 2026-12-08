# Filer — a native macOS file manager for image & video work

## Context

Finder slows down image and video work: files can't be cut (⌘X), there are
few hotkeys, previews live in the center (Gallery view), and icon view wastes
space around small icons. You want a lightweight, native replacement with
Finder feature parity, real cut/copy/paste, more hotkeys, a large image/video
preview in a right-hand side panel, dense large thumbnails, and the macOS 26
Liquid Glass look.

Your picks: workflows **photo culling & sorting, video clip wrangling,
web/social prep**; in-app edits **image quick edits, video quick edits, crop
tool, ⌘E to your editor**; grid **square tiles, fill, names underneath**;
hotkeys **Quick Move keys, video keys, command palette**; same-named shots
(RAW+JPEG, Live Photos, sidecars) **kept together as one set**.

Environment (verified): macOS 26.3.1 on Apple Silicon; Command Line Tools
only (Swift 6.2, macOS 26 SDK, Swift Testing; no Xcode, so no SwiftUI
macros like `#Preview`/`@Entry` — `@Observable` works); an "Apple
Development" signing identity exists. `/Users/xavier/docs/filer` is an
empty git repo. APIs below were checked against the installed SDK; an
independent second design pass was merged in.

## Decisions

- **Native Swift, Apple frameworks only, zero third-party dependencies.**
  Rejected: Electron/Tauri (heavier; no real Liquid Glass, Quick Look or
  native drag & drop); an all-SwiftUI app (`WindowGroup` + `.commands`
  shortcuts fire even while typing in a text field — ⌘⌫ could trash a file
  mid-rename — and ⌘T tabs and Quick Look fight it); `LazyVGrid` (no
  marquee, keyboard navigation or cell reuse for 10k+ files).
- **AppKit window shell, SwiftUI panels.** AppKit: app delegate + main menu,
  one `NSWindowController` per tab (native tabs), `NSSplitViewController`
  (sidebar | content | inspector), `NSToolbar`, `NSCollectionView` grid,
  `NSOutlineView` list, `NSBrowser` columns, `AVPlayerView`, Quick Look.
  SwiftUI (hosted): sidebar, side preview, progress HUD, palette, crop
  overlay, Settings. On the macOS 26 SDK the standard AppKit toolbar,
  floating sidebar, tab bar and scroll-edge effect are Liquid Glass
  automatically. Glass only on chrome, never on thumbnails.
- **One keyboard path.** Every command is a main-menu item with no fixed
  target, implemented on the content controller and enabled only when the
  grid/list itself is first responder — so text fields (rename, search,
  palette) always win. Unmodified keys are handled only in the grid's
  `keyDown`. Any shortcut can be remapped in System Settings › Keyboard ›
  App Shortcuts.
- **SwiftPM + Makefile, no Xcode.** `swift build`, then wrap into
  `Filer.app` (Info.plist, .icns), sign with "Apple Development" and a fixed
  bundle id so folder-permission grants survive rebuilds; launch with
  `open`. No SwiftPM `resources:` (`Bundle.module` breaks in hand-made
  bundles); SF Symbols only.
- macOS 26 only; Swift 6.2 with `.defaultIsolation(MainActor.self)` and the
  approachable-concurrency features; disk, thumbnail and media work in
  `@concurrent` functions that pass only Sendable values.
- Not sandboxed. Full Disk Access is optional (protected folders, Trash).
- **Data safety.** Trash, never silent delete. Name conflicts are settled
  before an operation starts (Replace / Keep Both / Skip, "apply to all");
  Replace sends the old item to the Trash. Copies never overwrite. A
  cross-volume move deletes the source only after the copy succeeded and
  sizes match. A cancelled copy removes only its own partial item.
  Dropping a folder into itself is refused. Every file operation is
  undoable; undoing a creation moves it to the Trash, so undo never
  permanently deletes. Edits write a new file next to the original
  (`IMG_0412 (crop).jpg`, selected afterwards) except lossless rotation.
  RAW files are never modified.
- **Undo is app-wide, like Finder's:** every window returns one shared
  `UndoManager`; typing undo inside a text field stays local.
- **Grid: square tiles, aspect-fill, names underneath** (View › Show Names
  toggles). Columns = ⌊(W+g)/(t+g)⌋ and tiles stretch to fill each row
  exactly — no ragged gap; 4 pt gaps; size via slider, pinch, ⌘+/⌘−; Fit
  toggle. Folder tiles show their first image/video as a cover.
- **File sets** (your pick). Same folder + same base name → one tile:
  RAW / JPEG / HEIC / PNG / TIFF, a Live Photo's MOV, and sidecars
  (`.xmp .aae .lrf .thm .srt`). The tile shows the JPEG/HEIC (fast, camera
  rendering) with a badge (`RAW+JPG`, `LIVE`, `+XMP`). Move, copy, cut,
  paste, drag, trash, rename and Quick Move carry every member; Keep Both
  picks one free number for the whole set (`IMG_0412 2.CR3` +
  `IMG_0412 2.JPG`). Edits act on the displayed file only. View › Group
  File Sets off shows members separately (e.g. to trash only the JPEGs).
- **Culling = moving.** Quick Move keys send files to folders; the next
  item is selected after each move; ⌘Z puts it back.
- **Grid letter keys drive video.** With one video selected, J/K/L etc.
  control the side preview without leaving the grid. Type-to-select lives
  in the list and column views (and ⌘K finds any file by name) — camera
  names (`IMG_`, `DSC`, `C0001`) make it weak in a grid anyway.
- **Edit outputs keep metadata** (EXIF, date taken, colour profile;
  orientation baked in). Only "Strip Location & Metadata" removes it.
- **Lightweight, measured:** cold launch < 1 s, idle memory < ~100 MB,
  smooth scrolling in a 10,000-file folder, no background indexing or
  helper processes.

## Layout

```
┌───────────────────────────────────────────────────────────────────────────┐
│ < >  Shoot-Dec-06   [Grid|List|Cols]   [All|Images|Videos]   [ Search    ]│
├─────────────┬──────────────────────────────────────────┬──────────────────┤
│ Favorites   │┌─────┐┌─────┐┌─────┐┌─────┐┌─────┐┌─────┐│ ┌──────────────┐ │
│   Pictures  ││█████││▓▓▓▓▓││▒▒▒▒▒││█████││▓▓▓▓▓││▒▒▒▒▒││ │              │ │
│   Movies    ││█████││▓▓▓▓▓││▒0:42││█████││▓▓▓▓▓││▒▒▒▒▒││ │   preview    │ │
│   Downloads │└─────┘└─────┘└─────┘└─────┘└─────┘└─────┘│ │              │ │
│ Quick Move  │ IMG_01 IMG_02 clip_3 IMG_04 IMG_05 IMG_06│ └──────────────┘ │
│  ⌥1 Keepers │┌─────┐┌─────┐┌─────┐┌─────┐┌─────┐┌─────┐│ IMG_02 RAW+JPG   │
│  ⌥2 Rejects ││▒▒▒▒▒││█████││▓▓▓▓▓││▒▒▒▒▒││█████││▓▓▓▓▓││ 6048×4024 · 24MB │
│  ⌥3 Social  ││▒▒▒▒▒││█████││▓▓▓▓▓││▒▒▒▒▒││█████││▓▓▓▓▓││ f2.8 1/250 ISO100│
│ Locations   │└─────┘└─────┘└─────┘└─────┘└─────┘└─────┘│ [↺][↻][Crop]     │
│   T7 SSD    │ IMG_07 IMG_08 IMG_09 IMG_10 IMG_11 IMG_12│ [Resize][Convert]│
│             ├──────────────────────────────────────────┤                  │
│             │ 214 items, 3 selected (61 MB)    ──●─────│                  │
└─────────────┴──────────────────────────────────────────┴──────────────────┘
```

## Architecture

**State.** Each tab has one `@Observable BrowserModel`, owned by its window
controller: folder, `entries: [Entry]` (Entry = displayed file + set
members), back/forward history, sort, kind filter (All/Images/Videos), view
mode, tile size, grouping on/off, filter text, and a mirror of the
selection (the AppKit view owns selection). SwiftUI panels get it through
`.environment(model)`; AppKit code observes it with `Observations { … }`.
App-wide: `Jobs` (running operations), cut state, thumbnail cache, the
shared `UndoManager`. Settings, favorites (as bookmarks, so they survive
renames) and Quick Move slots live in `UserDefaults`.

**Command routing.** A menu table in `main.swift` (title, selector, key,
menu) builds the main menu. File actions are implemented once on
`ContentController` (the `NSViewController` hosting grid/list/columns,
which sits in the responder chain); its `validateMenuItem` returns false
unless the window's first responder is the browser view itself.
Window-level commands (Go, view mode, zoom, inspector) live on the window
controller; ⌘N, ⌘T and Settings on the app delegate. The command palette
lists the enabled items by walking the main menu — no second command list.

**Files** in `Sources/Filer/`, each under 500 lines:
- `main.swift` — app delegate, menu table, new window / tab
  (`newWindowForTab:`), save + restore open tabs, Settings window (editors
  for ⌘E, new-window folder), pro-video decoder registration.
- `Window.swift` — window controller: `NSWindow` (`.fullSizeContentView`,
  `tabbingMode = .preferred`, `representedURL` → proxy icon and ⌘-click
  path menu), split view, toolbar items, status bar, Go actions.
- `Model.swift` — `FileItem`, `Entry` + file-set grouping, `BrowserModel`,
  background listing, FSEvents watch, sort / filter / history.
- `Content.swift` — `ContentController`: file actions + validation, Quick
  Look panel control, inline rename, Quick Move, ⌘E / Open With, focus
  hand-off between grid and preview.
- `Pasteboard.swift` — cut/copy/paste decisions, pasting image data, drop
  rules (pure functions, unit-tested).
- `Grid.swift` — `NSCollectionView` subclass, tile, fill-width layout,
  thumbnail cache, folder covers, drag source/destination, grid keys.
- `List.swift` — `NSOutlineView` list (M1), `NSBrowser` columns (M3).
- `FileOps.swift` — `Jobs` + HUD, `copyfile` engine, move / trash, conflict
  sheet, undo primitives, set-aware unique names.
- `Sidebar.swift` — SwiftUI sidebar (Favorites, Quick Move 1–9, Locations;
  Tags in M3), persistence, volume watch, eject.
- `Inspector.swift` — SwiftUI side preview (image, `AVPlayerView`,
  `QLPreviewView`), metadata, action buttons, video keys.
- M2: `Media.swift` (image + video edits), `Crop.swift`, `Palette.swift`.

Plus `Package.swift` (tools 6.2, `.macOS(.v26)`, executable + test
target), `Info.plist`, `Makefile`, `README.md` (build steps + keymap),
`Tests/FilerTests/`.

## Milestones

Each milestone ends with a working app you try before the next one starts.

### M1 — Daily driver (replaces Finder for media folders)

1. **Skeleton + spike.** `Package.swift`, `Info.plist` (fixed bundle id,
   folder-access usage strings), `Makefile` (`build`, `app`, `run`, `test`,
   `install`). A bare window with split view, toolbar and menu table that
   proves the risky seams: grid is first responder; Space/Return reach it;
   ⌘⌫ / ⌘A / ⌘C / ⌘V / ⌥1 never touch files while the rename field is
   active; ⌥1 and ⌥⇧1 menu shortcuts fire; ⌘T and the tab bar's + open
   tabs; Quick Look opens from the grid; focus returns to the grid after a
   sidebar click.
2. **Listing.** `contentsOfDirectory(at:includingPropertiesForKeys:)` off
   the main thread; natural sort (`localizedStandardCompare`), folders
   first; file-set grouping. FSEvents with file-level events, debounced →
   re-list keeping the selection and re-thumbnail changed files (a clip
   still being copied in gets a correct thumbnail when it finishes).
   Filer's own operations refresh at once and select the next item.
3. **Grid.** `NSCollectionView` + flow layout. Tile = `CALayer`
   (`resizeAspectFill`, or `resizeAspect` for Fit; 8 pt continuous
   corners) + one-line middle-truncated name + badges (video duration, set
   type); accent selection ring; cut items at 50% opacity. Size 80–600 pt
   (default 200). Thumbnails: `QLThumbnailGenerator` (RAW, HEIC, video,
   PDF; icons for the rest) in 256 / 512 / 1024 / 2048 px buckets, the
   smaller cached bucket shown while the larger loads; `NSCache` limited by
   bytes; cancelled when a tile scrolls off; prefetched. No per-tile
   SwiftUI views; video durations and image sizes never read on the main
   thread. Native marquee and arrow keys; Return renames inline (basename
   selected); double-click / ⌘↓ opens.
4. **List view** (⌘2). `NSOutlineView`: name + small thumbnail, date
   modified, size, kind; sortable headers; built-in type-to-select; inline
   rename; same drop rules.
5. **Side preview** (⇧⌘P; ⌘I jumps to its info). Image → decoded at panel
   size, stale decodes cancelled, previous/next preloaded, so arrow-key
   culling feels instant. Video → `AVPlayerView` (timecode, frame-step
   buttons); from the grid J/K/L shuttle (rate ±1/2/4) and `,` / `.` step a
   frame; Tab focuses the player for its own keys (Space, ←/→), Esc
   returns. Anything else → `QLPreviewView`. Sets list their members.
   Multiple → count, total size, thumbnails. Metadata via ImageIO
   (dimensions, camera, lens, ƒ, shutter, ISO, date taken, profile,
   has-GPS) and AVFoundation (duration, resolution, fps, codec, bitrate,
   audio). At launch `MTRegisterProfessionalVideoWorkflowFormatReaders()` +
   `VTRegisterProfessionalVideoWorkflowVideoDecoders()` so MXF / pro codecs
   and any installed Media Extensions (vendor BRAW/R3D readers) work.
   Panel buttons are non-focusable so the grid keeps the keyboard.
6. **File ops + undo.** `copyfile(3)` with recursive + clone (instant on
   APFS) + no-overwrite flags; its callback writes bytes done into a
   `Mutex` that the HUD reads 10×/s; cancel stops it and removes only this
   job's partial item. Same-volume move = rename (never overwrites);
   cross-volume = copy, verify, then delete source. Trash via
   `FileManager.trashItem`, recording the original path in an extended
   attribute (Filer's own Put Back, UI in M3). Duplicate (⌘D), new folder
   (⇧⌘N), rename, Delete Immediately (⌥⌘⌫, confirmed). Undo primitives:
   reverse a list of moves; move trashed items back.
7. **Cut / copy / paste.** ⌘C writes file URLs (so Finder's ⌘V copies and
   ⌥⌘V moves). ⌘X also records the pasteboard's change count; our ⌘V moves
   only while that count is unchanged; ⌥⌘V always moves. (Finder can't see
   our cut — its ⌘V copies.) Paste prefers file URLs (Finder also puts an
   icon image on the pasteboard); otherwise it saves the image bytes
   unchanged (PNG/JPEG/HEIC; TIFF → PNG) as `Pasted Image <date>`.
   Contents are read only inside `paste:` — menu validation uses types and
   change count only — so macOS never shows its paste-privacy prompt.
   ⌥⌘C copies paths.
8. **Drag & drop.** Out: file URLs with every operation allowed, so Finder
   and other apps apply their own rules. In: ⌥ copies, ⌘ moves, otherwise
   same volume moves and another volume copies; targets are the grid,
   folder tiles, sidebar items and Quick Move slots.
9. **Quick Move.** Sidebar section with up to 9 numbered folders (drag a
   folder in, reorder, remove). ⌥1–⌥9 move the selection there, ⌥⇧1–⌥⇧9
   copy; the next item gets selected; ⌘Z undoes.
10. **Navigation & windows.** Back/forward, enclosing folder, Go menu
    shortcuts, Go to Folder (⇧⌘G, path autocomplete), ⌘N windows, ⌘T
    tabs, open tabs restored at launch, hidden files (⇧⌘.).
11. **Sidebar.** Favorites (Home, Desktop, Documents, Downloads, Pictures,
    Movies, iCloud Drive, Applications; add by drag or ⌃⌘T), Quick Move,
    Locations (mounted volumes, live mount/unmount, eject).
12. **Open.** ⌘O / double-click (default app), Open With submenu, ⌘E opens
    in your chosen image or video editor (Settings), Reveal in Finder,
    Show Package Contents, Quick Look (Space / ⌘Y; arrows step through).
13. **Toolbar + status bar.** Back/forward, view mode, kind filter,
    progress HUD, share picker (AirDrop included), preview toggle, search
    field (filters the current folder as you type). Status bar: item
    count, selection size, free space, tile slider.

### M2 — Media tools

1. **Image edits** (Media menu + side-panel buttons; batch over the
   selection; progress; undo). Rotate ⌘R/⌘L and flip: rewrite only the
   orientation tag where ImageIO supports it
   (`CGImageDestinationCopyImageSource` + `kCGImageDestinationOrientation`;
   JPEG/HEIC/TIFF), rotate the pixels of PNGs (lossless format), refuse
   anything else — never a lossy re-encode in place. Resize (long edge
   1080 / 1600 / 2048 / 3840 / custom) → `name (2048px).jpg`. Convert
   (JPEG / HEIC / PNG / TIFF, quality). Strip location & metadata
   (`kCGImageMetadataShouldExcludeGPS` etc.) → new file. Remove background
   (Vision `VNGenerateForegroundInstanceMaskRequest`) → `name (cutout).png`.
2. **Crop tool** (⇧⌘C). Frame over the side-panel preview with drag
   handles; presets Free / Original / 1:1 / 4:5 / 16:9 / 9:16; Return
   applies the same frame to every selected image → `name (crop).ext`
   (re-encoded: ImageIO has no lossless JPEG crop); Esc cancels.
3. **Video edits.** With one video selected: I/O set in/out (written to
   the player item's `reversePlaybackEndTime` / `forwardPlaybackEndTime`,
   where AVKit's trim stores its result), T opens AVKit's QuickTime-style
   trim handles (`beginTrimming`), confirming exports a passthrough copy
   (no re-encode) `name (trim).mov`; S saves the current frame
   (`AVAssetImageGenerator`, zero tolerance) → `name @ 0m42s.jpg`.
   Compress/convert presets: HEVC 1080p / 4K, H.264 1080p, ProRes 422.
   Remove audio (composition without audio tracks, passthrough).
   Unverified, checked first: handles opening at pre-set I/O (fallback: a
   thin in/out bar under the player) and passthrough frame accuracy at
   non-keyframes (fallback: re-encode the trim).
4. **Command palette** (⌘K). Glass panel; fuzzy search over every enabled
   menu command (with its shortcut), favorites, Quick Move slots, recent
   folders, subfolders, files in the current folder and Spotlight folder
   matches; Return gives focus back to the grid and runs or jumps.

### M3 — Remaining Finder parity

Column view (`NSBrowser`, ⌘3) and list disclosure triangles; Spotlight
search (Return in the search field; this folder / this Mac; image/video
filters; unindexed volumes walked) and Recents; tags (assign via
`URLResourceValues.tagNames`, dots on tiles, sidebar Tags); Open With ›
change default app; aliases (⌃⌘A, Show Original ⌥⌘R); Compress (`ditto`);
accept drags from Photos/Safari/Mail (file promises); path bar
(`NSPathControl`, ⌥⌘P); batch rename (replace / add text / name + index,
live preview); full Get Info (Finder's Show Info service or AppleScript);
Put Back UI (browsing `~/.Trash` needs Full Disk Access); Empty Trash via
Finder (one Automation prompt); Connect to Server (`NetFSMountURLAsync`,
⌥⌘K); spring-loaded folders; Services menu; iCloud status badges; app icon
(.icns — may sit on a grey plate without Xcode's Icon Composer); open
folders from other apps and `open -a Filer <dir>`.

Not doable well, by design: Finder's own Put Back for items Filer trashed
(and vice versa); AirDrop as a sidebar browser (Share › AirDrop, ⇧⌘R);
network neighbourhood browsing (Connect to Server instead); Finder Sync
badges, Finder-only Quick Actions (the Services menu covers Automator and
Shortcuts), comments, per-folder `.DS_Store` view settings. Gallery view
is replaced by grid + side preview.

## Keymap

Finder's standard shortcuts are kept. New or changed:
- ⌘X cut · ⌘V paste (moves after a cut) · ⌥⌘V move here · ⌥⌘C copy path
- ⌥1…⌥9 move to Quick Move slot · ⌥⇧1…⌥⇧9 copy there
- ⌘K command palette (Finder's Connect to Server moves to ⌥⌘K)
- ⌘E open in your editor (Finder's Eject moves to ⇧⌘E)
- ⌘R / ⌘L rotate right / left (Finder's Show Original moves to ⌥⌘R)
- ⇧⌘C crop (Finder's Go › Computer keeps its menu item, no shortcut)
- ⌘+ / ⌘− tile size · ⇧⌘P side preview · ⌘1 / ⌘2 / ⌘3 grid / list / cols
- One video selected in the grid: J/K/L shuttle · `,` / `.` frame step ·
  I/O in/out · T trim · S save frame · Tab → player (Space, ←/→) · Esc back

Resize, Convert, Strip Location, Remove Background, Compress, Remove Audio
and Fit/Fill have no default key: ⌘K and type, or assign one in System
Settings.

## Risks & mitigations

1. **SwiftUI panels steal focus** (sidebar, preview buttons, player) so
   Space/⌘C stop reaching the grid → focus returns to the grid after
   sidebar navigation; panel controls non-focusable; grid focused before
   Quick Look opens.
2. **Menu shortcuts vs text fields** → the single validation rule above,
   tested with the rename field in the M1 spike.
3. **Quick Look panel under Swift 6** (its methods aren't main-actor
   annotated) → `nonisolated override` + `MainActor.assumeIsolated`.
4. **Folder-permission prompts every rebuild** → stable signing identity +
   fixed bundle id; always launch the bundle with `open`.
5. **10k+ items** → nothing per-item in SwiftUI; off-main reads; tested on
   a folder of 10,000 `cp -c` clones; profiled with `sample`.
6. **C callbacks under Swift 6** (FSEvents, `copyfile`) → nonisolated
   callbacks with a raw-pointer context; progress through a `Mutex`;
   `cgImage` taken out inside the Quick Look thumbnail completion.
7. **Quick Look's disk cache for app requests is unverified** → time a
   cold 5,000-photo folder before adding a disk cache of our own.

## Verification

- `make test` — Swift Testing, test-first for the logic, all in temp
  directories:
  - set-aware unique names (`a.jpg` → `a 2.jpg`; `IMG_1.CR3`+`IMG_1.JPG`
    → both `IMG_1 2.*`); set grouping (RAW+JPEG, Live Photo, sidecars,
    displayed-file choice);
  - drop rules and the paste move/copy decision; pasted image bytes
    identical (private `NSPasteboard`, no privacy prompt);
  - copy/move/trash/rename then undo restores the exact tree, including
    the real Trash (tests clean up the returned Trash URLs); copy engine:
    progress only grows, cancel leaves no partial item and an intact
    source, never overwrites;
  - orientation math (4 rotations = identity, 2 flips = identity) and
    lossless rotate keeps pixels; fill-width grid geometry; sort order;
    no duplicate shortcuts in the menu table; FSEvents sees a new file in
    under 1 s.
- `make run` builds, signs and opens `Filer.app`. Each milestone I drive
  it and screenshot it (`screencapture -l`) to check layout and glass; an
  optional `osascript` smoke script (Terminal needs Accessibility) runs
  ⌘X / ⌘V / ⌘Z flows and checks the disk. M1 checklist for you: browse a
  folder of 1,000+ images and resize tiles; arrow through images with the
  preview open (instant); ⌘X in one tab, ⌘V in another; drag to Finder and
  back; Space for Quick Look; ⌥1 moves a RAW+JPEG set and advances, ⌘Z
  restores; copy a multi-GB clip to an external drive (progress; cancel
  leaves nothing behind); ⌘C/⌘V/⌘⌫ inside the rename field only edit text.
- Performance each milestone: cold launch < 1 s (timed from `open`), idle
  memory < ~100 MB (`footprint`), smooth scroll in the 10,000-file folder.

## Working notes

- After approval: save this design to
  `docs/superpowers/specs/2026-12-07-filer-design.md`, break M1 into
  test-first tasks (superpowers:writing-plans), build M1, then hand you the
  app and checklist before starting M2.
- No commits unless you ask; if you do, on a `feature/*` branch per your
  git workflow.
- Known ceilings get `ponytail:` comments (thumbnail cache size, FSEvents
  watching only the open folder, Spotlight-based folder search).
