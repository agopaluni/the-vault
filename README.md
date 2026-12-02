# The Vault

A native macOS media organization and project-management tool for filmmakers and content creators who shoot across multiple cameras, devices, and storage sources.

Built with SwiftUI + AppKit. Dark-mode first — *Final Cut Pro meets Lightroom*.

> **Non-destructive by design.** The Vault only ever *reads* your originals. It never moves, modifies, or deletes source files. The index, thumbnails, and projects live in the app's own Application Support / Caches directories.

---

## Features

### Projects-first workflow
The app opens on a Home screen: **Continue** the project you were last in, start a **New Project** (Film by default), open **All Projects**, or browse the whole **Library**.

A project owns one or more **source folders** (SD card, SSD, internal or external drive). Those sources form a **pool** of available footage; the project itself is the **curated selection** you pick from that pool. Sources can be nicknamed, and a project's sources are kept separate from the library's.

Every project is a few steps, in the order the work happens before the edit (⌘1–⌘5 in a Film; the project remembers where you were):

1. **Footage** — add the card or folder, then pick what belongs: ⊕/✓ on each clip, Add All, or select and Add. Clips on a disconnected drive sink to the end.
2. **Log** — in a Film, Scenes & Takes (below), with the clips the reader was unsure of first. In other projects, flagged clips (To Review / Kept / Discarded) and clips by content, plus a one-click switch to film tools.
3. **Selects** (Films only) — scene by scene, watch the takes and circle the best (below).
4. **Sketch** — block out the cut (below).
5. **Hand Off** — a file your editor opens directly, or renamed copies (below).

Projects that aren't Films have no Selects step, so their Sketch and Hand Off are ⌘3 and ⌘4.

**Read Footage** (⌘R, in the Log step's header) runs the free on-device pass (quality check, plus slates in a Film) on every clip not read yet. Rename, change type and delete live in the project's ⋯ menu and the sidebar; deleting asks first and is undoable.

### AI-assisted logging (two tiers)

**Stage A — on-device, free, no API key.** Samples a handful of frames per clip and analyzes audio locally:

- *Mistake footage*: very short clips, accidental starts, black / lens-cap shots
- *Technical quality*: blur, shake severity, poor exposure, audio clipping, silence
- *Content tags*: talking head (via Vision face detection), B-roll, in-motion, speaking vs silent

**Stage B — AI (optional, opt-in): Claude, GPT or Gemini.** Sends 1–3 downsampled keyframes per clip to the model you chose (structured JSON output) for richer content tagging and a short scene description. Gated to skip mistake footage and already-tagged clips, results cached by file fingerprint, and run only when you choose **Tag Content** in a project's ⋯ menu — so you control when credits are spent. Keys are stored in the macOS Keychain.

All AI output is a **suggestion**, stored alongside the clip and always overridable by hand. "Discard" hides a clip from view; it never touches the file.

### Scenes & Takes (Film projects)
In a Film, the **Log** step identifies each clip's scene and take — "1B T1" is Scene 1B, Take 1 — and groups, sorts, and names footage by it.

- **Free, on-device reading, anchored on the clap.** The Vault finds the slate's clap in the audio, reads the board in the frames just before it (Vision text recognition), and listens to the callout just before it with Whisper running on the Mac (whisper.cpp; macOS's recognizer until the model is downloaded) — high-passed and gain-raised so a quiet 2nd AC on a camera scratch track is still heard, and phrase by phrase so nothing is lost when the speaker pauses. Fast callouts are understood as they're actually heard ("seem to see one" = scene 2C, take 1; "one K one" = 1K T1). Audio never leaves your Mac; without on-device speech, slates are read from the picture only.
- **Tail slates.** If the start of a clip has nothing, the end is checked too, including upside-down tail slates.
- **Cross-checked.** When the slate and the callout agree the clip is marked confident (a callout that drops the letter — "scene one, take two" for 1D — still counts as agreement); when they truly disagree it lands in **Needs Your Eye** (at the top of the Log) with both readings and one-click "Use slate" / "Use audio".
- **Shoot-level check.** Readings are checked against how the shoot names scenes and against the takes shot around them. If every confident scene has a letter, a bare "20" or "1" (a handwritten letter misread, or dropped from the call) is never marked confident: it goes to Needs Review, and when it matches the confirmed takes around it ("20" between 2B takes) it's offered — or, with matches on both sides, set — as that scene. Each clip you confirm helps its neighbours.
- **Add-in scenes** like `1B2` (added after 1B) and letter-prefixed `A12` are understood when typed, read off the slate, or heard ("one B two, take one"), and sort naturally: 1B, 1B2, 1C.
- A complete spoken callout outranks the AI's read of a soft board; a differing AI read is kept as a note.
- **Inserts.** File any clip under a scene as an insert with your own name — "2D Insert — Laptop screen" — listed with that scene after its takes.
- **Locations.** File any shot under one of the project's Locations — right-click ▸ Location (for every selected clip), the edit sheet, or **Set Location for Scene** on a scene header. Renaming a location updates every clip filed there.
- **Room tone.** Detected when it's called ("Room tone, thirty seconds…") or written on the slate, or set by hand. Each room tone is placed at one of the project's **Locations** with a note on where exactly it was recorded, and listed by location.
- **Shot sizes.** Tag clips EWS / WS / MWS / MS / MCU / CU / ECU / OTS / POV / Two-Shot, or your own sizes — from the edit sheet or right-click (⌘/⇧-click to tag several at once).
- **No slate?** Clips are marked *No Slate* and, once AI has seen them, named from a short shot description ("No Slate — Wide street at night").
- **AI fallback (opt-in).** **Ask Claude / GPT / Gemini (N)** sends only the unsettled clips' frames + transcript to the model you chose, and shows the count before you spend credits. A larger model reads hard slates better.
- **Rate every take** Circled / Usable / NG — the star, right-click ▸ Rating, the detail panel, or ⌘K / ⇧⌘K. NG takes are left out of hand-offs (the file is never touched).
- **Keyboard.** The **Log** menu: ⌘] / ⌘[ next / previous clip to check, ⌘E edit slate, ⌘K circle, ⇧⌘K NG, ⌘L location, ⌃1–9 shot size.
- **Detail panel.** For a film clip it shows the scene/take with what the slate and the callout said, and sets rating, shot size and location.
- Every reading is a suggestion: set or fix any clip by hand (type "1B T1" or "scene 1b take 1").

### Selects (choose between takes, Film projects)
One scene at a time: the scenes down the left (★ T3 once one has a circled take), the scene's takes in a row along the bottom, and a big player above them.

- **Every take plays from its clap**, so stepping from T1 to T2 lines the performances up. *Play from* (top right) switches to the slate or the start of the clip.
- **Keys:** ←/→ take, ↑/↓ scene, Space play/pause, R back to the clap, C circle, X NG, ↩ circle and jump to the next scene without a pick. ⌘K / ⇧⌘K, ⌘E and ⌃1–9 from the Log menu work here too.
- **Compare (A)** pins the take you're on as A and plays it beside another take (B), both from their claps, together. Arrow through the other takes as B; click a speaker to choose whose sound you hear. A or ⎋ ends it.
- Circling here is the same circle as everywhere else: the Sketch fills each setup with it and the hand-off marks it. More than one take can be circled. Clips still waiting for a slate check in Log show up once they're named.

### Sketch (rough-edit blocking)
Every project has a **Sketch** step for blocking out the cut before you build it in your editor — not a player, a board of building blocks.

- **Pick the keepers.** Circle the best takes (★) in Selects, Scenes & Takes, the bin, or by right-click.
- **Split into Scenes** makes one section per scene filled with its circled takes, plus its inserts. **Circled takes only** leaves out scenes with nothing circled yet (Add Missing Scenes picks them up later); the other choices use the latest take there, every take, or empty sections.
- **Arrange freely.** Drag blocks into any order and across sections: 1E before 1B, or interlace two scenes by reusing a take as often as you like (Duplicate). Every scene has its own colour, so interlacing reads at a glance.
- **Swap Take** on any block tries another take of the same scene in place; **cards** stand in for titles, VO, or shots you still need; double-click a block for a note ("from 'I can't keep doing this'").
- **Groups.** Bind shots that cut as one unit — a conversation's interlaced OTS coverage, an establishing B-roll run — into a named group (⌘G; quick names like Convo, Establishing, B-roll, Montage). A group moves as one block, collapses to a single block showing its shots' scene colours, takes shots dragged in or out, and breaks back up with Ungroup (⇧⌘G).
- **Keyboard first.** Arrow keys move through blocks, ⌫ removes, ⌥⌘←/→ nudges a block, ⇧⌘N / ⌥⌘N add a section / card, ⌥⌘B hides the bin — all listed in the **Sketch** menu.
- New sections appear at the top. Tick several sections to delete them at once (or ⌘⌫); the bin filters by scene, shot size, location, and circled takes.
- Blocks are sized by clip length (or uniform), with section and total runtimes. Undo with ⌘Z.
- **Out:** **Drag to Editor** drops the whole sketch into your editor in order; the ⋯ menu copies clips in sketch order (`001_1E_T2.mov`, … so they sort into place) or exports a numbered **shot list** CSV; Hand Off can include the sketch as a sequence.

### Structure from Script
In the Sketch, **Structure from Script…** suggests how to structure the film from its screenplay and what was actually shot — at the level of setups (1A, 4B…), never choosing takes.

- **Script:** Final Draft (`.fdx`), PDF (read by its screenplay margins), Fountain, Word/RTF or plain text — scene numbers, headings, who speaks, and INTERCUT cues. **Shot list (optional):** Excel, CSV, PDF, Word or text; columns are found by their headers (Shot, Scene, Size, What we see, Line / cue…).
- **The footage wins.** The Vault listens to one take of each setup with on-device speech and checks its framing (face size and count), then matches what was said to the script's dialogue to find the lines each setup covers. That places a setup even when its slate is off or missing, and when the shoot drifted from the shot list — a shot-list entry that contradicts what a setup was heard saying is set aside (or swapped for the entry whose cue matches).
- **The suggestion (free, on this Mac):** scenes in script order; the widest setup opens; singles and OTS coverage alternate on speaker changes inside a **Convo** group; inserts and POVs go where the script's action or the shot list describes them, else beside their neighbouring setup letters; scenes with no footage get a card. Mis-slated setups are flagged.
- **Refine Structure with AI (optional):** one request with the script text, what each setup covers, its framing, shot-list hints and the draft (optionally one small frame per setup — no audio or video). The button shows the estimated cost when the model's price is known; the model adds line cues and handles intercuts and match cuts.
- **Apply to Sketch** writes it in (undoable): each setup uses its circled take, or the latest (tick **Circled takes only** to leave those out); cues land as block notes.

### Hand Off (to Premiere Pro, DaVinci Resolve, Final Cut Pro)
The last step saves one file your editor imports — no footage copied:

- **Premiere Pro / DaVinci Resolve:** Final Cut Pro 7 XML, laid out the way Premiere writes it. A bin per setup (plus Room Tone, No Slate, Needs Review), clips named `1B T1` with their sound linked, Scene / Take / Good (circled) in the logging columns, circled takes labelled Mango, shot size and location as the log note. Resolve imports one timeline at a time (pick it under Import Timeline).
- **Final Cut Pro:** FCPXML 1.10. Keyword collections per setup, circled takes as Favorites, Scene and Take in FCP's own metadata fields; timelines become projects. Validated against FCP's DTD.
- **Scene timelines** (Film projects): one per scene number. *Scene 1* holds 1, 1A, 1B, 1B2… with every included take in order and a marker where each setup starts, in a **Scene Timelines** bin.
- Each clip carries its **real source timecode**, read from Sony's XAVC XML (inside the MP4, or the `C2471M01.XML` sidecar beside the clip or in the card's `M4ROOT/CLIP`) or a QuickTime timecode track, so Premiere and Resolve find the media. Final Cut doesn't read Sony's MP4 timecode, so its file starts those clips at 0, as Final Cut does.
- Include everything except NG, or circled takes only; optionally add the Sketch as a sequence with section markers.
- Other ways: **Copy renamed files…** (`1B_T1_MCU.mov`, `2D_INS_Laptop-screen.mov`, `RoomTone_Kitchen.mov`, … with a `SlateLog.csv`; never overwrites), the Sketch in order, or its shot list. Originals are never renamed or moved.

### Accessibility & keyboard
- VoiceOver names every clip, take, block and icon button, with actions on Sketch blocks (Edit Note, Move Left/Right, Remove, Expand/Collapse).
- Native list selection everywhere it matters: arrow keys, ⇧/⌘-click, ⌘A. Every library edit is undoable with ⌘Z.
- All text clears WCAG AA contrast; Increase Contrast and Reduce Motion are honoured.
- One bar of chrome per page: the header holds the page's buttons, with each one's keyboard shortcut written on it; there's no separate toolbar or status bar.
- The visual system is documented in [DESIGN.md](DESIGN.md).

### Browsing & review
- **Grid**, **Timeline** (grouped by capture day), and **Map** (GPS-plotted) views
- Stackable filters: media type, orientation, camera, format, date range, location, tags, content tags, quality flags, and AI-analysis state
- Flagged-footage triage with bulk keep / discard (in non-film projects' Log step)
- Detail panel with full-res photo zoom, inline video playback, complete metadata, and manual tag editing
- Finder-style multi-select (click / ⌘-click / ⇧-click / ⌘A)

### Drag & drop to your NLE
Multi-select and drag clips straight into Final Cut Pro, Premiere, Resolve, Lightroom, or Finder. Files transfer **in the order you selected them**, so they land on an NLE timeline in that order. Plus **Copy File Paths** and **Reveal in Finder**.

---

## Requirements

- macOS 13.0 (Ventura) or later
- **Full Xcode** 15 or later — the Command Line Tools alone are not enough, since building the asset catalog requires `actool` (developed against Xcode 26.6)
- Python 3 (ships with macOS) to generate the Xcode project

## Build

```bash
git clone https://github.com/agopaluni/the-vault.git
cd the-vault
./build_and_install.sh
```

This locates Xcode, regenerates the Xcode project, builds Release, installs to `/Applications/The Vault.app`, and launches it.

Both the install location and the toolchain can be overridden:

```bash
INSTALL_DIR=~/Applications ./build_and_install.sh
DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer ./build_and_install.sh
```

Or open `TheVault.xcodeproj` in Xcode and press ⌘R.

A build from source is ad-hoc signed ("Sign to Run Locally"), which is fine when you build it yourself; it runs but can't update itself. Published releases are signed with the project's own release certificate (not an Apple Developer ID, so they aren't notarized and need **Open Anyway** once).

### Updates and releases

The app updates itself with [Sparkle](https://sparkle-project.org) (`Utilities/AppUpdater.swift`, The Vault ▸ Check for Updates…). Once a day it reads `site/appcast.xml` from the project website. Each update is checked twice before it's installed: the download must carry an EdDSA signature matching `SUPublicEDKey` in `TheVault/Info.plist`, and the app inside must be signed with the same certificate as the installed copy. Because every release uses the same certificate, macOS also keeps Keychain access ("Always Allow") across updates.

On the release Mac, once:

```bash
./scripts/setup_signing.sh   # creates the signing certificate and update key
```

They live in `~/Library/Application Support/TheVault-Release/`, outside the repo. **Back that folder up**: without it, installed copies can't accept further updates.

To publish a version: bump `VERSION` and `BUILD_NUMBER` in `gen_pbxproj.py`, write plain-text release notes, then

```bash
./scripts/release.sh notes.txt
```

It builds and signs the DMG, creates the GitHub release, adds the version to the update feed and publishes the site. `./make_dmg.sh` alone builds the signed DMG without publishing.

The app runs in the **macOS App Sandbox** (`TheVault/TheVault.entitlements`). It can read only folders you picked (Add Source, a drop, or Locate…); a security-scoped bookmark per source lets later launches read them again (`Utilities/SourceAccess.swift`). Exports go only to folders you choose. Scripts and shot lists are read in-process (no helper tools). On the first sandboxed launch the existing library, settings and thumbnails are copied into `~/Library/Containers/com.atharvgopaluni.thevault/` (the originals stay put as a backup), and any folder whose saved access no longer opens (or that can't be found) asks once to be located again.

### Project file generation

`TheVault.xcodeproj/project.pbxproj` is generated from the source tree by `gen_pbxproj.py`. After adding or removing Swift files:

```bash
python3 gen_pbxproj.py
```

App icons are generated from a single square PNG:

```bash
./gen_appicon.sh path/to/logo.png
```

---

## Getting started

1. Launch and choose **New Project** (Film is the default).
2. Add the camera card or folders you shot on, and give them nicknames.
3. In **Footage**, pick the clips that belong — ⊕ on a clip, or **Add All**. They're read on this Mac as you add them (**Read Footage** catches any left).
4. In **Log**, check the clips under **Needs Your Eye** (⌘] steps through them) and circle your keepers (⌘K).
5. Block out the cut in **Sketch**, then **Hand Off** a file to your editor.

Everything above works with no account, no key, and no network.

If a source folder can't be read, choose **Locate…** on its notice (or Add Source and pick the same folder) so macOS lets The Vault read it again. The Vault never needs Full Disk Access.

### Optional: enabling AI (Claude, GPT or Gemini)

AI adds richer content tags and scene descriptions, reads slates the on-device pass couldn't settle, and refines the structure from your script. To use it:

1. Create an API key with [Anthropic](https://console.anthropic.com/settings/keys) (Claude), [OpenAI](https://platform.openai.com/api-keys) (GPT) or [Google AI Studio](https://aistudio.google.com/apikey) (Gemini).
2. In the app, press **⌘,** → **AI**, paste the key next to its provider, and **Save**. Keys live in your macOS Keychain — never on disk in this repo or the app's index.
3. Pick a model for each job (Read slates, Tag content, Refine structure). **A better model gets you better results**: small, fast models (Claude Haiku, GPT Luna/mini, Gemini Flash) are cheap and fine for clear slates; larger ones (Claude Opus, GPT Astra, Gemini Pro) read hard slates far more reliably but cost more per clip.
4. In a project, choose **⋯ ▸ Tag Content**, or in a Film's Log **Ask … (N)**. Each shows exactly what will be sent, to whom, before anything goes.

> **API usage is billed separately from chat subscriptions** (Claude Pro/Max, ChatGPT Plus, Gemini Advanced). You need API credit with the provider. Cost is low with the small models: only 1–3 small keyframes per clip are sent, mistake footage is skipped, and results are cached so a clip is never analyzed twice.

---

## Architecture

```
TheVault/
├── TheVaultApp.swift        App entry, menu commands, routing
├── Models/                  MediaItem, Source, Project, Tag, MediaFilter, MediaAnalysis
├── Persistence/             Versioned JSON store behind a VaultStore protocol
├── Stores/                  LibraryStore (single source of truth), AppSettings
├── Ingestion/               Metadata extraction, thumbnails, geocoding, volume monitoring,
│                            on-device analysis, AI enrichment (Claude/GPT/Gemini), Whisper
├── DragDrop/                Multi-file ordered drag-out
├── Utilities/               Theme, Keychain, extensions
└── Views/                   Home, Browser (grid/timeline/map), Filter, Detail,
                             Projects, Sidebar, Settings, Common
```

**Persistence.** The index is a versioned JSON document behind a `VaultStore` protocol — a clean seam to swap in Core Data / SQLite for very large libraries. Thumbnails are cached as JPEGs keyed by path + size.

**Performance.** Thumbnails generate asynchronously for visible cells only (`LazyVGrid` / `LazyVStack`). Indexing and analysis run on background queues and stream results in batches. The filtered-item list is cached and recomputed only when its inputs change.

---

## Known limitations

- On-device analysis thresholds are heuristic and may need tuning for your footage — they're centralized in `OnDeviceAnalyzer.T`, and every decision is backed by a raw score in `AnalysisScores`.
- Wind-noise detection is not auto-flagged: reliably separating low-frequency rumble from ordinary speech needs real spectral analysis. The flag exists for the AI tier and manual use.
- Metadata extraction uses synchronous AVFoundation accessors (deprecated on macOS 13+ but functional); migrating to the async `load(_:)` API is a straightforward follow-up.

## License

Copyright (c) 2026 Atharv Gopaluni. The source is available under the [PolyForm Noncommercial License 1.0.0](LICENSE.md): you may use, build and change it for any noncommercial purpose; selling it or using it in a commercial product needs the author's permission. Third-party components keep their own licenses ([THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)).

Bug reports and feedback: atharv@dusklightmedia.com, or Help ▸ Report a Bug in the app.
