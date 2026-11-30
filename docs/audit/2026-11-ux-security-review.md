# The Vault — UX & Security Review (November 2026)

**Build:** `feature/slate-scene-take` working tree, after the "quieter chrome" redesign, 2026-11-25.
**Baseline:** the September audit on `audit/ux-qa-security` (`docs/audit/01–03`). This review re-checks those findings and covers everything added since: slate reading, Ask Claude, Structure from Script, script/shot-list import, NLE hand-off, renamed copies, and the redesign.
**Method:** code review, the running app (Release build, real *More Or Less* project, macOS 26), and targeted tests in a scratch directory (XML entity handling, CSV/XML escaping, the FourCC trap).

**Fixed** items are marked ✅ (a second pass the same day fixed everything except SEC-02, which was then fixed on its own branch, `claude/recursing-mclaren-948f7f`; see SEC-02 below). Open items are listed in priority order.

---

## Security

### Summary

| ID | Rating | Finding | Status |
|---|---|---|---|
| NEW-1 | **Medium** | Script / shot-list import resolves XML external entities (local file disclosure) | ✅ fixed |
| SEC-01 | **Medium** | Crafted media file crashes the app on every mount (carried from September) | ✅ fixed |
| SEC-02 | **Medium** | Untrusted media and documents parsed in an unsandboxed process | ✅ fixed (App Sandbox) |
| NEW-2 | **Low–Medium** | CSV formula injection in SlateLog.csv and the shot list | ✅ fixed |
| NEW-3 | **Low** | Import helper could hang on a chatty tool; no size limit on `unzip` output | ✅ fixed |
| NEW-4 | **Low** (privacy) | Ask Claude sends frames + on-set transcripts with no "what leaves the Mac" line | ✅ fixed |
| SEC-03 | **Low** | Keychain prompt fatigue / item settings | mostly fixed |
| SEC-05 | **Low** (privacy) | GPS sent to Apple's geocoder with no setting | ✅ fixed |
| SEC-06 / NEW-5 | **Low** (privacy) | Plaintext index, now including transcripts of on-set audio | ✅ transcripts clearable; index still plaintext |
| NEW-6 | **Low** | Control characters make XML hand-off files unimportable | ✅ fixed |
| SEC-07 | **Low** | Dormant file-promise code deleted files at the drop target | ✅ removed |
| NEW-7 | Info | Prompt injection now reaches more places; all contained | — |

Still true from September: no server, no listening socket, no web view, no third-party dependencies, the API key never leaves the Keychain except in the `x-api-key` header to `https://api.anthropic.com`, and nothing logs secrets. New and verified good: speech recognition is forced on-device (`requiresOnDeviceRecognition = true`, skipped when unsupported); the `--slate-debug` runner is compiled out of Release (`#if DEBUG`); export file names go through an allow-list (`safeComponent`: letters, digits, `-`, `_`) so model- or user-supplied names can't traverse paths; exports never overwrite (`_2`, `_3`…); subprocesses get an argument list, never a shell.

### NEW-1 · XML external entities in script import (Medium) ✅

**CWE-611.** `ScriptImport` parsed Final Draft `.fdx` files and `.xlsx` shot lists with `XMLDocument(data:)` and default options. **Tested:** a document declaring `<!ENTITY x SYSTEM "file:///…/secret.txt">` came back with the file's contents in place of `&x;`.

A screenplay or shot list is exactly the kind of file a crew member emails you. A crafted one could read any file you can read (SSH keys, documents) into the script or shot list. From there it is shown in the app, written into hand-off exports you might send back, and sent to Anthropic by Structure from Script (the whole screenplay, and up to 300 characters per shot-list entry).

Out-of-band exfiltration (a parameter entity that fetches an attacker's DTD) was tested against a local server and **did not fire** with the default options, so the data doesn't leave the machine by itself.

**Fix applied:** all three `XMLDocument` calls now pass `.nodeLoadExternalEntitiesNever` (`ScriptImport.safeXML`). Re-tested: the entity resolves to nothing.

### SEC-01 · Crafted media crashes the app (Medium) ✅

Still present until this pass: `fourCCString` used `CChar(UInt32)`, which traps on any byte ≥ 0x80, so a crafted `.mov` crashed the app every time its card mounted. **Fixed:** `CChar(truncatingIfNeeded:)`; pixel sizes and durations are checked with `isFinite` and clamped before `Int(...)`. ✅ GPS is now validated at extraction (finite, within ±90/±180, not 0,0) and again before the map fits its region, with the span clamped.

### SEC-02 · Unsandboxed parsing (Medium) ✅

**Fixed 2026-11-26 (branch `claude/recursing-mclaren-948f7f`):** the App Sandbox is on. Entitlements: `app-sandbox`, `files.user-selected.read-write`, `files.bookmarks.app-scope`, `network.client`, plus a read-only temporary exception for the three pre-sandbox locations (index, thumbnails, settings) used once by the migration. A crafted file now reaches only the container, folders the user picked, and the network client.
- `SourceAccess` opens each source's security-scoped bookmark once and holds it while the source is in the library and mounted; every read of a clip (thumbnails, analysis, slates, footage reader, Claude frames, playback, drag-out, copies, hand-off) goes through it. Stale bookmarks are refreshed; moved folders are followed.
- `/usr/bin/unzip` and `/usr/bin/textutil` are gone: `.xlsx` is read by an in-process, bounds-checked `ZipReader` (members capped at 32 MB), Word/RTF/ODT by AppKit's document readers (HTML deliberately excluded).
- Existing libraries: `SandboxMigration` copies the index (plus `VaultIndex.pre-sandbox-backup.json`), settings and thumbnails into the container on first launch and leaves the originals as a backup. A source whose bookmark doesn't open is flagged and a sheet asks the user to **Locate…** it; nothing is removed. (On the real install, bookmarks saved by the unsandboxed app opened fine under the same bundle ID; only a different bundle ID needed Locate.)
- The README's Full Disk Access advice is gone.
- Verified 2026-11-26 on a sandboxed build (separate test bundle ID, copy of the real library):
  - Bookmarks are tied to the bundle ID, not the build's code hash: an ad-hoc rebuild still opens them; a different bundle ID gets `NSCocoaErrorDomain 259`.
  - Migration copied the index (+ backup), 15 settings and 287 thumbnails; pre-sandbox bookmarks don't open, so the present folders were listed for **Locate…** and unplugged drives were treated as offline. Locate (and picking the folder at its new place after it moved) restored them with tags and slates intact.
  - Thumbnails regenerated from originals (43 test clips, 84 card clips), playback, on-device analysis, slate reading on real slate footage (same scene/take and evidence as before, speech included), Final Cut hand-off (`.fcpxml`, 39 assets, well-formed), Map (tiles + pins), a renamed source folder followed by its bookmark. No sandbox denials logged for the app.
  - Installed to /Applications 2026-11-30 with the real bundle ID: library (791 clips, 5 sources, 4 projects), settings and thumbnails migrated; every existing bookmark opened without asking, and a folder the user had moved was followed automatically (128 clips re-pointed). Backups: `VaultIndex.pre-sandbox-backup.json` in the container, the untouched originals, and `~/Documents/TheVault-Backups/pre-sandbox-*`.
  - Script import parsers (in-process) give the same results as the old `unzip`/`textutil` path on .fdx, .fountain, .docx, .rtf, .odt, .pdf and two .xlsx files; a zip bomb and an XXE `.xlsx` are rejected.
- Remaining: drop the temporary exception once everyone has migrated; a Sony sidecar in an `M4ROOT/CLIP` *above* the chosen folder can't be read (timecode falls back to the clip's own track).

Original finding:

Unchanged, and the surface grew: besides ImageIO/AVFoundation/Vision on media, the app now runs `/usr/bin/unzip` and `/usr/bin/textutil` on documents from other people, and PDFKit on PDFs. These are system components and arguments are passed safely, but a parser bug still runs with your full user privileges. Recommendation as before: move parsing (media and documents) into a sandboxed XPC service, or enable the App Sandbox.

### NEW-2 · CSV formula injection (Low–Medium) ✅

**CWE-1236.** `SlateLog.csv` and the Sketch shot list write clip names, insert names, locations, notes and cues. Those can come from an imported script, a shot list, or Claude's output. A field like `=HYPERLINK("http://…","Click")` runs as a formula when the CSV is opened in Excel or Numbers. **Fixed:** `csvField` prefixes `'` to fields starting with `= + - @`, tab or CR, and now also quotes fields containing CR. Tested.

### NEW-3 · Import subprocess robustness (Low, partly fixed)

`ScriptImport.run` gave the child a stderr pipe that was never read. A tool writing more than ~64 KB of warnings would block forever and hang the app. **Fixed:** stderr goes to `/dev/null`; output is read in chunks and the tool is terminated past 32 MB (a zip bomb disguised as `.xlsx`) or after 20 seconds (a malformed document); a terminated tool's output is discarded.

### NEW-4 · What goes to Claude (Low, privacy, open)

- **Ask Claude (N)** in the Log sends frames from the start of each clip plus the on-set transcript (which can include actors' dialogue and names) the moment it's clicked. The tooltip says it uses API credits but not what leaves the Mac.
- **Structure from Script** shows a cost estimate before sending, and the sheet explains the request. It sends the full screenplay text and transcripts to `claude-opus-5-5`.

**Fixed:** all three Claude actions (Ask Claude, Tag Content with Claude, Refine with Claude) now ask first and say exactly what's sent, e.g. *"a few frames from the start of 12 clips and what was said on set as they began"*. "Always Send" turns the question off; Settings ▸ Privacy ▸ *Ask before sending anything to Claude* turns it back on. This also closes September's SEC-04.

### SEC-03 · Keychain (Low, mostly fixed)

- ✅ The launch-time read is gone (presence is checked without reading the secret), so there is no password prompt at launch. The key is read only when a Claude feature runs.
- ✅ New saves use `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. An already-saved key keeps its old setting until you save it again in Settings.
- Open: the service name `com.thevault.apikey` and bundle ID `com.thevault.TheVault` use a domain you don't own. Renaming orphans the stored key, so do it together with a one-time migration.

### SEC-05 / SEC-06 / NEW-5 · Location and stored data (Low, privacy, open)

✅ Settings ▸ Privacy ▸ *Look up place names for GPS-tagged clips* (on by default, as before; off sends no coordinates). ✅ Settings ▸ Privacy ▸ *Saved transcripts ▸ Clear…* removes every stored transcript (slate callouts and dialogue) while keeping scene/take names; script matching listens again when needed. **Open:** the index itself is still plaintext (fine for this threat model; see September's SEC-06 for backup/integrity advice).

### NEW-6 · XML control characters (Low) ✅

`NLEExport` escaped `& < > "` but passed through characters XML 1.0 forbids (U+0000–U+001F except tab/LF/CR). One such character in a note or name makes Premiere/Resolve/Final Cut reject the whole file. **Fixed:** stripped during escaping.

### SEC-07 · Dormant delete-on-drop (Low) ✅

`PromiseDelegate` deleted any existing file at the drop destination. Nothing used it. **Removed**, together with the unused `MediaFilePromiseProvider` and `itemProviders(for:)`.

### NEW-7 · Prompt injection (Info)

Text in frames, scripts, shot lists or spoken on set can steer the model. Its output now becomes slate names, shot descriptions, sketch section titles, cues and notes. All sinks are contained: names pass the file-name allow-list, XML is escaped, CSV is neutralised (NEW-2), SwiftUI `Text` renders verbatim, the model has no tools, and Structure from Script asks you to review before applying. Keep it that way if the AI tier ever gets tools or writes files directly.

---

## UX

### Fixed in this pass

| ID | Finding |
|---|---|
| ✅ UX-1 | **Sidebar toggle overlap.** The app drew its own toggle on top of macOS 26's, and three toggles showed while collapsing. The app now uses only the system toggle, and the page header leaves room for it when the sidebar is hidden. Verified in both states. |
| ✅ UX-2 | **Two "View" menus** in the menu bar. Home and Grid/Timeline/Map now live in the system View menu; Select All / Deselect All moved to the Selection menu. |

### Fixed in the second pass

| ID | Rating | Finding | Recommendation |
|---|---|---|---|
| ✅ UX-3 | Medium | **Hover-only controls are invisible keyboard stops.** The star and pencil on Log rows are fully transparent until hovered, but still reachable by Tab / VoiceOver. A keyboard user lands focus on something they can't see. | Fixed: they show on hover, row selection or keyboard focus. |
| ✅ UX-4 | Medium | **Two ⋯ menus stacked at the top right** in Log and Sketch: the project's (header) and the step's (context line). Same glyph, different scope. | Fixed: the step's menu is now labelled ("Slates ▾", "Sketch ▾"). |
| ✅ UX-5 | Medium | **View ▸ "Show Sidebar" label is inverted:** it reads "Show Sidebar" while the sidebar is visible. Likely an interaction between `SidebarCommands` and the split view's visibility binding on macOS 26. | Fixed: the app owns the command and labels it from the real state (verified both ways). |
| ◐ UX-6 | Medium | **Focus rings on the new buttons.** `KeyButtonStyle`, `QuietButtonStyle` and `IconButtonStyle` are custom styles; with Keyboard Navigation on, check that each shows a visible focus ring. | Added: every custom button draws a 2pt amber ring on keyboard focus (system effect off on macOS 14+ to avoid a double ring). Not yet seen on screen: Keyboard Navigation is off on the test Mac. |
| ✅ UX-7 | Low–Medium | **"Add 10 to Film ⌘↩" with nothing selected adds every clip not yet in the film.** The count is in the label and Edit ▸ Undo works, but it is a bulk action on the primary key. | Fixed: asks before adding more than 25 at once (selected clips are never asked about). |
| ✅ UX-8 | Low | **Library has no disconnected-drive banner.** Footage says it once; the Library shows a grid of camera-slash tiles with no explanation. | Fixed: one notice naming the disconnected sources. |
| — UX-9 | Low (kept) | **Collapsed-sidebar header inset is a measured constant** (171pt, tuned to macOS 26's layout). On earlier macOS the gap is wider than needed. | Acceptable; revisit if the minimum target moves to 26. |
| — UX-10 | Low (kept) | **When the Log has nothing left to do, it has no buttons;** Re-read All Slates and Sort by Scene/Take are only in the step's ⋯. | Intended; mention ⌘R / the ⋯ in the empty state if users ask. |
| ✅ UX-11 | Low | **Home's traffic lights sit at the window's corner**, while every other page centers them on a 52pt header. | Fixed: Home has the same (invisible) toolbar region, so the lights sit at the same height. |

### What works

- One header row per page, lined up with the traffic lights; each step's buttons show their shortcuts, with at most one amber button.
- The Log reads as a logging sheet: scene dot, plain headers, single-line takes; review rows put both readings next to each other.
- One "disconnected" notice in Footage instead of 84 stamped tiles; 16:9 frames.
- Hand Off is a three-field form with one button.
- Every icon-only control has a tooltip and an accessibility label; all text clears AA (the amber shortcut text was raised to ~5:1 during the redesign).
