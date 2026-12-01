---
name: The Vault
description: A native macOS footage organizer for filmmakers — dark edit-bay calm, one warm light.
colors:
  edit-bay-black: "#1A1A1E"
  panel-charcoal: "#222227"
  raised-graphite: "#2B2B31"
  hover-graphite: "#33333A"
  hairline: "#3A3A42"
  hairline-high-contrast: "#5A5A66"
  tungsten-amber: "#FFB020"
  tungsten-amber-muted: "#C98A1A"
  text-primary: "#F2F2F5"
  text-secondary: "#BEBEC8"
  text-secondary-high-contrast: "#D6D6DE"
  text-tertiary: "#9696A0"
  text-tertiary-high-contrast: "#B4B4BE"
  signal-green: "#7DD957"
  offline-gray: "#6E6E78"
  danger: "#FF7A6E"
  danger-fill: "#C7362B"
  warning: "#F5A524"
  scene-01: "#FF8A5B"
  scene-02: "#5BC0EB"
  scene-03: "#9BC53D"
  scene-04: "#E55934"
  scene-05: "#A78BFA"
  scene-06: "#FDE74C"
  scene-07: "#F472B6"
  scene-08: "#34D399"
  scene-09: "#60A5FA"
  scene-10: "#FBBF24"
  scene-11: "#F87171"
  scene-12: "#2DD4BF"
  # Web surface (site/) additions
  tungsten-amber-hover: "#FFBE45"
  recessed-well: "#141417"
typography:
  title:
    fontFamily: "SF Pro (system), -apple-system"
    fontSize: "13px"
    fontWeight: 600
    lineHeight: 1.25
  body:
    fontFamily: "SF Pro (system), -apple-system"
    fontSize: "13px"
    fontWeight: 400
    lineHeight: 1.35
  label:
    fontFamily: "SF Pro (system), -apple-system"
    fontSize: "10px"
    fontWeight: 500
    lineHeight: 1.3
  badge:
    fontFamily: "SF Pro (system), -apple-system"
    fontSize: "11px"
    fontWeight: 600
    lineHeight: 1.2
  scene-take:
    fontFamily: "SF Mono (system monospaced)"
    fontSize: "11px"
    fontWeight: 700
    lineHeight: 1.2
  # Web surface (site/) ramp
  web-display:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Display, system-ui, sans-serif"
    fontSize: "clamp(38px, 5.4vw, 76px)"
    fontWeight: 700
    lineHeight: 1.02
    letterSpacing: "-0.035em"
  web-headline:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Display, system-ui, sans-serif"
    fontSize: "clamp(28px, 3.2vw, 44px)"
    fontWeight: 700
    lineHeight: 1.08
    letterSpacing: "-0.03em"
  web-title:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, system-ui, sans-serif"
    fontSize: "18px"
    fontWeight: 700
    lineHeight: 1.25
    letterSpacing: "-0.01em"
  web-lede:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, system-ui, sans-serif"
    fontSize: "clamp(15px, 1.25vw, 17.5px)"
    fontWeight: 400
    lineHeight: 1.55
  web-body:
    fontFamily: "-apple-system, BlinkMacSystemFont, SF Pro Text, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.55
  web-mono:
    fontFamily: "SF Mono, ui-monospace, Menlo, Consolas, monospace"
    fontSize: "12.5px"
    fontWeight: 700
    lineHeight: 1.2
rounded:
  row-thumb: "4px"
  thumbnail: "6px"
  control: "8px"
  section: "10px"
  pill: "999px"
  web-kbd: "5px"
  web-key: "7px"
  web-key-big: "9px"
  web-viewer: "12px"
spacing:
  hairline: "1px"
  tight: "4px"
  sm: "8px"
  md: "12px"
  bar: "14px"
  lg: "16px"
  web-gutter: "clamp(16px, 4.4vw, 64px)"
  web-section: "104px"
components:
  key-button-primary:
    backgroundColor: "{colors.tungsten-amber}"
    textColor: "{colors.edit-bay-black}"
    rounded: "7px"
    height: "26px"
    padding: "0 10px"
  key-button-secondary:
    backgroundColor: "transparent"
    textColor: "{colors.text-secondary}"
    rounded: "7px"
    height: "26px"
    padding: "0 10px"
  tray:
    backgroundColor: "#141417"
    rounded: "10px"
    padding: "3px"
  page-header:
    backgroundColor: "{colors.panel-charcoal}"
    height: "52px"
  context-bar:
    backgroundColor: "{colors.edit-bay-black}"
    height: "38px"
  chip-evidence:
    backgroundColor: "{colors.raised-graphite}"
    textColor: "{colors.text-secondary}"
    rounded: "{rounded.pill}"
    padding: "1px 6px"
  chip-shot-size:
    backgroundColor: "{colors.tungsten-amber}"
    textColor: "{colors.edit-bay-black}"
    typography: "{typography.badge}"
    rounded: "{rounded.pill}"
    padding: "1px 6px"
  badge-scene-take:
    backgroundColor: "{colors.text-primary}"
    textColor: "{colors.edit-bay-black}"
    typography: "{typography.scene-take}"
    rounded: "3px"
    padding: "2px 5px"
  badge-mistake:
    backgroundColor: "{colors.danger-fill}"
    textColor: "{colors.text-primary}"
    typography: "{typography.badge}"
    rounded: "{rounded.pill}"
    padding: "2px 4px"
  sketch-block:
    backgroundColor: "{colors.raised-graphite}"
    textColor: "{colors.text-primary}"
    rounded: "{rounded.thumbnail}"
    height: "96px"
  sketch-section:
    backgroundColor: "{colors.panel-charcoal}"
    rounded: "{rounded.section}"
    padding: "10px"
  web-header:
    backgroundColor: "{colors.panel-charcoal}"
    height: "52px"
  web-key-primary:
    backgroundColor: "{colors.tungsten-amber}"
    textColor: "{colors.edit-bay-black}"
    rounded: "{rounded.web-key}"
    height: "28px"
    padding: "0 12px"
  web-key-primary-hover:
    backgroundColor: "{colors.tungsten-amber-hover}"
    textColor: "{colors.edit-bay-black}"
  web-key-primary-active:
    backgroundColor: "{colors.tungsten-amber-muted}"
  web-key-big:
    backgroundColor: "{colors.tungsten-amber}"
    textColor: "{colors.edit-bay-black}"
    rounded: "{rounded.web-key-big}"
    height: "44px"
    padding: "0 20px"
  web-key-secondary:
    backgroundColor: "{colors.raised-graphite}"
    textColor: "{colors.text-primary}"
    rounded: "{rounded.web-key-big}"
    height: "44px"
    padding: "0 20px"
  web-kbd:
    backgroundColor: "{colors.raised-graphite}"
    textColor: "{colors.text-secondary}"
    rounded: "{rounded.web-kbd}"
    padding: "0 5px"
  web-viewer:
    backgroundColor: "{colors.recessed-well}"
    rounded: "{rounded.web-viewer}"
    height: "clamp(420px, 58vh, 620px)"
  web-viewer-handle:
    backgroundColor: "{colors.tungsten-amber}"
    textColor: "{colors.edit-bay-black}"
    rounded: "{rounded.pill}"
    size: "40px"
  web-setup-step:
    backgroundColor: "{colors.panel-charcoal}"
    rounded: "{rounded.section}"
    padding: "22px 24px 20px 72px"
---

# Design System: The Vault

## Overview

**Creative North Star: "The Dark Edit Bay"**

The Vault is the quiet room an editor sits in to judge picture. The walls are near-black, the light is low and steady, and the footage is always the brightest thing on screen. Everything the app draws — panels, chips, labels — stays a step below the image, so a thumbnail or a slate reads before the interface around it. Warmth comes from a single source, Tungsten Amber, the colour of a practical bulb, and it marks only what the editor is acting on: the primary action, the circled take, the selection.

The mood is quiet and precise. Controls are native macOS controls on tonal charcoal layers separated by hairlines, never by shadows; density is that of a logging tool, where a row carries a clip's whole identity (scene/take, shot size, location, evidence of how it was read) without shouting. Personality lives in the details that belong to film: the monospaced "1B T1" badge, the per-scene colours that make an interlaced cut readable at a glance, the circled-take star.

Dark is chosen from the use scene — dim rooms, colour-critical viewing — not as a category default. Light appearance is intentionally not offered; Increase Contrast is honoured instead.

**Key Characteristics:**
- Footage is the brightest element; UI stays tonal and low.
- One warm accent (Tungsten Amber) for action, selection and keepers — nothing decorative.
- Tonal layering + 1px hairlines for depth; no shadows on panels.
- Native macOS controls, SF Pro and SF Symbols throughout.
- Film-native signifiers: scene/take badges, scene colours, circled takes, slate evidence chips.
- Every text tier clears WCAG AA (4.5:1) on every surface, including a selected row.

## Colors

A charcoal ladder lit by one tungsten source, with a small data palette that colours scenes, never chrome.

### Primary
- **Tungsten Amber** (#FFB020): the step's one primary action (Read Footage, Add to Film, Save for Premiere…), the circled-take star, the current step number, selection rings and tints, focused section strokes. Not for warnings (Warning) or neutral labels (shot sizes, location pills). 9.5:1 on Edit-Bay Black; black text on it reads at 11.5:1.
- **Tungsten Amber, Muted** (#C98A1A): pressed/secondary amber where full amber would compete.

### Neutral
- **Edit-Bay Black** (#1A1A1E): window background, list backgrounds — the room.
- **Panel Charcoal** (#222227): panels, cards, sketch sections, the filter bar.
- **Raised Graphite** (#2B2B31): action bars, status lines, chips, sketch blocks, raised controls.
- **Hover Graphite** (#33333A): hover only; never behind body text.
- **Hairline** (#3A3A42 · Increase Contrast #5A5A66): 1px dividers and borders between layers.
- **Text Primary** (#F2F2F5): names, titles, scene/take labels (15.5:1).
- **Text Secondary** (#BEBEC8 · IC #D6D6DE): supporting text, notes, chip labels.
- **Text Tertiary** (#9696A0 · IC #B4B4BE): metadata — filenames, durations, counts, hints. ≥4.68:1 even on a selected row.

### Status
- **Signal Green** (#7DD957): online sources, "in sketch" usage, export success.
- **Offline Gray** (#6E6E78): disconnected dots and icons only — never text.
- **Danger** (#FF7A6E): error text, mistake flags on dark surfaces (≥4.9:1).
- **Danger Fill** (#C7362B): behind white text (mistake badge on thumbnails, 5.3:1).
- **Warning** (#F5A524): needs-attention text ("Couldn't read that").

### Scene Palette (data, not chrome)
Twelve hues (`scene-01`…`scene-12`) assigned to a scene by a stable hash, so "2D" is the same colour everywhere: the bin's scene headers, a block's top stripe, a group's collapsed strip, a section's scene chips. Black text on them is ≥4.68:1.

### Named Rules
**The One Light Rule.** Tungsten Amber is the only warm UI colour. It marks what the editor is acting on — never decoration, never large fills behind text-heavy areas.

**The Scene Colours Are Data Rule.** The scene palette only ever encodes which scene a shot belongs to. It never styles chrome, states, or emphasis.

**The No Gray Text Below AA Rule.** Text uses the three text tokens only. Offline Gray and Hairline never carry words.

## Typography

**Body Font:** SF Pro (system)
**Label/Mono Font:** SF Mono (system monospaced), for scene/take only

**Character:** One family, native macOS sizes. Hierarchy comes from weight and tone before size, the way a logging sheet works.

### Hierarchy
- **Title** (600, 13pt, `.headline`): section headers ("Scene 2D"), sheet titles, project name.
- **Body** (400–600, 13pt, `.body`): clip names in rows; semibold for the in-app name.
- **Callout / Caption** (400, 11–12pt): filenames, notes, counts (`.caption`, monospaced digits for runtimes).
- **Label** (500, 10pt, `.caption2`): chip text, minor metadata.
- **Badge** (600–700, 11pt fixed): thumbnail and block overlays; never below 11pt.
- **Scene/Take** (700, 11pt, SF Mono): the "1B T1 · MCU" badge — a measurement, so monospaced.

### Named Rules
**The Eleven-Point Floor Rule.** Overlay text on thumbnails, blocks and chips is never smaller than 11pt; icons beside it may be 9–10pt.

**The Mono Means Measurement Rule.** Monospace is only for scene/take codes and runtimes (via monospaced digits) — never as a "technical" costume.

## Layout

A macOS split view with a hidden title bar: sidebar (200–300pt, floating on macOS 26), the page, and an optional 360pt detail panel. The window's minimum is 1040pt.

**One bar of chrome per page.** Every page starts with a 52pt **page header** (Panel Charcoal, hairline below) that is also the window's drag area: title, navigation (a project's steps), and that page's buttons in a tray on the right. Under it, at most one 38pt **context line** (Edit-Bay Black) for counts on the left and view controls on the right (search, filters, scope, ⋯). There is no window toolbar and no status bar; progress shows inside the primary button.

A step hands its buttons to the project header (`.stepActions`), so the header never grows a second row. Notices ("ASG_V60 is disconnected…") are a single bordered line under the bars, said once, never stamped on every item.

Rhythm: 4pt between sketch blocks, 10pt grid gaps, 16pt page insets, 18pt between header groups.

## Elevation & Depth

Flat by default. Depth is tonal: Edit-Bay Black → Panel Charcoal → Raised Graphite, separated by 1px hairlines. The only shadows are tiny legibility shadows under icons sitting on footage (map pins, the circled star on a block). Selection is shown with Tungsten Amber strokes and low-opacity amber tints (6–18%), never with lift.

### Named Rules
**The Tonal Layers Rule.** A surface above another is one step lighter on the charcoal ladder and divided by a hairline. Panels never cast shadows.

## Shapes

Gentle, small radii that read as tool rather than toy: 4pt row thumbnails, 6pt thumbnails and sketch blocks, 8pt controls and group containers, 10pt sketch sections, capsules for chips. Cards (text placeholders) use a dashed hairline border so they read as "not shot yet".

## Components

### Buttons
One vocabulary, defined in `Views/Common/Chrome.swift`:
- **Key button** (`KeyButton`): a text label with its keyboard shortcut written after it in a dimmer tone ("Read Footage ⌘R", "Save for Premiere Pro… ⇧⌘S"). No icon. 26pt tall, 7pt radius. The shortcut shown is the shortcut registered — or, when a menu command owns the key, shown only so it can be learned.
- **Primary**: Tungsten Amber fill, Edit-Bay Black label, shortcut at 72% (≈5:1). **One per page, and it is that page's own action**: Add to Film (Footage), Read Footage (Log), New Section (Sketch), Save for … (Hand Off), Add Source (Library). When there's nothing to do, it disappears rather than sitting disabled.
- **Secondary**: transparent, Text Secondary label; Raised Graphite on hover. Lives beside the primary in a **tray** (recessed #141417 well, 10pt radius, 3pt padding).
- **Standalone**: Raised Graphite with a hairline, for buttons in content (Reveal in Finder, Add to Sketch).
- **Quiet**: 12pt text buttons for small in-content actions ("Use slate", "Rename…", "Copy…").
- **Icon-only**: 26pt, no border, hover plate; always a `.help` tooltip and an accessibility label. ⋯ menus are icon menus.
- **Focus**: every custom button draws a 2pt Tungsten Amber ring on keyboard focus. Controls revealed on hover also reveal on selection and on focus, so nothing focusable is ever invisible.
- **Menus**: the page's ⋯ is the project's; a step's own options use a labelled menu ("Slates ▾"), never a second ⋯.
- **Claude**: any action that sends data asks first and names exactly what is sent (frames, transcripts, script text).
- Sheets keep native default/cancel buttons.

### Metadata
- **Plain text, not pills.** Counts, filenames, locations and shot sizes are tertiary/secondary text. Capsules are reserved for things that are themselves marks (NG, the quality-flag badge on a frame).
- **How a clip was read** is a row of small SF Symbols in a quiet grey (slate, audio, tail slate, AI, pencil for "named by you"), each with a tooltip; the inspector has the detail.
- **NG**: Danger bold "NG" after the name; the row dims to 55%.

### Thumbnails
- 16:9 tiles (6pt radius), because footage is 16:9. A soft bottom scrim carries what it is on the left (scene/take in SF Mono, "Room tone", or the time) and the runtime on the right. Only marks that need noticing sit at the top: quality flags (left), NG and the circled star (right). Selection is a 2pt amber ring.

### Project steps
- Plain tabs in the page header after the project name: Footage, Log, Selects (Films only), Sketch, Hand Off (⌘1–⌘5; ⌘1–⌘4 without Selects). The current tab is Text Primary with a 2pt amber underline on the header's bottom edge; others are Text Tertiary. A tab only gets a label when something needs attention ("3 to check", Warning).
- The project's ⋯ menu (rename, type, delete, Claude tagging) is the last item in the header.

### Lists
- Native `List(selection:)`. Log rows: 64×36 frame, name (SF Mono for scene/take codes) over the filename, then whatever still needs a decision (review picks as quiet buttons), read-by icons, shot size, runtime. The star shows on hover and stays on circled takes; the pencil shows on hover (⌘E always works).
- Section headers: a 7pt dot (the scene's colour, Warning for Needs Your Eye, grey otherwise), the title, the location in tertiary, the count trailing.

### Sketch (signature component)
- **Section:** Panel Charcoal, 10pt radius, hairline (Tungsten Amber 2pt when selected), header with selection circle, the scene in the title weight and its slugline in tertiary beside it, runtime, ⋯. No scene chips: the block stripes carry that.
- **Block:** Raised Graphite, 6pt radius, a 4pt scene-colour stripe on top, 52pt thumbnail, label + shot size, note or duration; width by clip length (70–560pt) or uniform 130pt. Selected: 2pt Tungsten Amber stroke.
- **Group:** a named run of shots ("Convo — Maya / Jai OTS") in an amber-tinted (6%) container with a 1pt amber stroke; expanded it holds its blocks, collapsed it is one block with a strip of its shots' scene colours.
- **Card:** dashed hairline block with text — a placeholder for titles, VO, missing shots.

## Do's and Don'ts

### Do:
- **Do** keep the footage the brightest thing on screen; chrome stays on the charcoal ladder.
- **Do** use Tungsten Amber (#FFB020) only for the primary action, selection and circled takes.
- **Do** use Text Tertiary (#9696A0) as the lowest text tone — never Offline Gray for words.
- **Do** give every icon-only control a tooltip and an accessibility label that names its object.
- **Do** put a page's buttons in the header tray with their shortcuts written on them; keep the primary to the page's own action.
- **Do** honour Reduce Motion (cross-fade instead of slide, still placeholders instead of shimmer) and Increase Contrast (lifted text and hairline tokens).
- **Do** register every library edit with the window's undo manager.

### Don't:
- **Don't** add a second bar of buttons, a status bar, or icons inside text buttons.
- **Don't** stamp the same notice on every item; say it once.
- **Don't** add a light appearance or a second accent colour.
- **Don't** put shadows on panels, cards or blocks.
- **Don't** use emoji or Unicode glyphs as icons — SF Symbols only.
- **Don't** set overlay text below 11pt.
- **Don't** use scene colours for anything but which scene a shot belongs to.
- **Don't** build custom tap-to-select rows; use native List selection so keyboard and VoiceOver work.

---

## Web Surface (site/)

Everything above is the app. This section records how the same Dark Edit Bay is carried onto the static website (`site/index.html`, `site/style.css`, `site/app.js`). It is an extension of the same world: one room, one light, the same charcoal ladder and text tones. Where the web needs something the app does not, the tokens are prefixed `web-` in the frontmatter. Anything not restated here follows the app rules above.

### Overview

The site is a single dark page that proves the product with one piece of evidence: a real camera card as the camera named it, against the same card after The Vault logged it, split by an amber line the visitor drags. The interface around it is the app's own chrome: a 52px charcoal header with a recessed tray holding the download key, tabs with the amber underline, hairline-ruled lists. No product screenshots, no frames from the film, no decorative imagery.

### Colors

The app's palette, unchanged, defined once as CSS custom properties in `style.css` (`--bay`, `--panel`, `--raised`, `--hover`, `--hair`, `--amber`, `--amber-dim`, `--t1`–`--t3`), with Increase Contrast mapped to `prefers-contrast: more` (lifted hairline and text tones). Two additions:
- **Tungsten Amber, Hover** (`tungsten-amber-hover`): the primary key's hover fill only. Pressed returns to Tungsten Amber, Muted.
- **Recessed Well** (`recessed-well`): the app's tray well, used on the web as a surface for the header tray, the viewer's "as shot" pane, and the hand-off XML sample.

**The Web Light Rule.** On the site, Tungsten Amber marks only: the Download for Mac key (header tray and the large key under the viewer), the viewer's drag line and round handle, circled-take stars, the current tab's 2px underline, the 2px keyboard focus ring, the skip link, link underlines (55% amber at rest, full on hover) and text selection (32% tint). It never fills a panel, a section background or a card.

**The One Headline Exception.** The hero headline's second line ("A logged film out.") is set in Tungsten Amber. It is the only amber text on the page and the only headline exception; no other heading, label or paragraph takes amber colour.

**The Dots Only Rule.** Scene colours appear on the web only as 7px round dots: before a scene heading in the viewer's logged pane, before a scene heading in the Log demo, and before each block label in the Sketch demo. No stripes, fills, tints or text in scene colour. Unslated groups (no slate, inserts, room tone) take Offline Gray.

### Typography

Same family as the app: the system sans (SF Pro on a Mac), and SF Mono. Hierarchy on the web adds size for a reading page, with tight negative tracking on the large sizes.
- **Display** (`web-display`): the hero headline only, centred, balanced, max 20ch.
- **Headline** (`web-headline`): section headings, balanced.
- **Title** (`web-title`): headings inside panels and setup steps.
- **Lede / Intro**: the hero line (`web-lede`, max 62ch) and section intros (16.5px, Text Secondary, max 64ch); "Help test it" lead at 17px; use-case terms at 600/17px.
- **Body** (`web-body`): Text Secondary for running copy, 58–72ch measures; asides and captions 12–14px in Text Tertiary. Tabular numerals throughout.
- **Mono** (`web-mono`): only for clip names and codes: camera filenames (C2471, 400 weight in the "as shot" list), scene/take labels (2D T3, 700), `TheVault.dmg`, and the hand-off XML sample. Never for headings, labels or decoration.
- **Keys** (`web-kbd`): shortcuts are written as kbd marks (⌘1, ⌘K, ⌘,), in the sans at 0.86em, Text Secondary on Raised Graphite with a hairline.

### Layout

A sticky 52px header (wordmark, section nav, tray on the right; the nav hides under 900px). The hero is centred: headline, one line, then the full-width viewer filling the rest of the first viewport (`clamp(420px, 58vh, 620px)`, 480px on phones), a source note, and the large download key with its plain facts line. Sections below sit in a 1240px column with the `web-gutter` side padding and `web-section` top spacing; scroll offset clears the header (72px). Panels are two columns (copy, then a demo at 1.1fr) collapsing to one under 900px; the facts grid goes from two columns to one at the same point. Under 600px the viewer lists go to one column, secondary key labels and kbd marks inside tabs are hidden, and setup step numbers move above the text.

### Elevation & Depth

Flat and tonal, as in the app: panels are Panel Charcoal on Edit-Bay Black with a 1px hairline; the viewer's "as shot" side is the darker Recessed Well and the logged side is Edit-Bay Black. Two legibility shadows exist, both on the viewer's one control that floats over content: a 1px dark halo around the amber drag line, and a soft shadow under the round handle. No other web element casts a shadow.

### Shapes

The app's small radii, plus a few web steps: 5px for kbd marks, take rows and the wordmark icon; 7px key buttons, 9px large keys; 10px panels (demos, Sketch sections, setup steps, the report box, the header tray); 12px for the viewer, the largest object on the page; 6px thumbnail tiles and sketch blocks; circles for scene dots, step numbers and the handle; capsules for mistake flags. Optional things are dashed: the optional setup step and its number, and placeholder cards in the Sketch demo.

### Components

**Before/after viewer (signature component).** One bordered 12px-radius card holding two panes and an amber divider. Left, "As shot": the real card's camera filenames in SF Mono, three columns, hairline rows. Right, the same card logged: scene groups with a scene dot, title and location in Text Tertiary, then take rows (SF Mono 700 label, a circle-able star, and small icons for how each take was read: slate, callout, AI, you), with a legend in the pane caption. The divider is a 2px amber line with a 40px amber round handle carrying a two-way arrow, a 44px drag target, and slider semantics (arrow keys step 5%, Shift 25%, Home/End to the ends); it grows to 1.08 on hover/drag and shows a Text Primary focus ring. Clicking a pane moves the line there. On first view the line sweeps across once (to 14%, 86%, then rests at 58%), skipped under Reduce Motion and cancelled by any interaction. Clicking a take toggles its amber star, as ⌘K circles a take in the app. Both list bottoms fade into their pane colour.

**Key buttons.** The app's key button on the web: text label, 7px radius, transparent with Text Secondary, Raised Graphite on hover. The primary is the only amber fill (`web-key-primary`, `-hover`, `-active`); the large variant is used once, under the viewer. A secondary large key (Raised Graphite with a hairline, Hover Graphite on hover) carries the bug-report mail action. Icons in keys are inline SVG line icons.

**Step tabs.** The app's four project tabs as a tablist: Text Tertiary, Text Primary when selected with a 2px amber underline on the hairline below, shortcut kbd beside each label, arrow-key navigation. The panel's demo rises 8px in on change (skipped under Reduce Motion). Demos are mock app surfaces built in HTML (mistake-flag tiles, log rows, sketch sections, a hand-off XML), not screenshots.

**Setup step cards.** A numbered list of Panel Charcoal cards (10px radius, hairline, `web-setup-step` padding) with a 30px circular number, Edit-Bay Black on a Text Primary disc. The optional step is transparent with a dashed border and a dashed, hollow number. Asides inside a step are Text Tertiary at 14px.

**Fact lists and FAQ.** Hairline-ruled rows, no cards: use cases as a two-column definition list, privacy facts in a two-column grid with a bold lead line, FAQ as native details with a drawn chevron that rotates on open.

### Do's and Don'ts

#### Do:
- **Do** keep amber to the Web Light Rule's list; the only amber text is the hero headline's second line.
- **Do** show the product with the real card, real names and the measured numbers it produced; label demos as what they are.
- **Do** say plainly that the app isn't notarized by Apple yet, and show the Open Anyway steps, wherever first launch is discussed.
- **Do** give every interactive web element the 2px amber focus ring (Text Primary on the amber handle), and honour Reduce Motion and Increase Contrast.

#### Don't:
- **Don't** show frames from unreleased footage, people or addresses; say why frames are missing instead of substituting stock or generated images.
- **Don't** invent claims, testimonials, user counts or numbers that the build or the card did not produce.
- **Don't** use scene colours for anything but a scene dot.
- **Don't** use SF Mono outside clip names, codes and file samples.
- **Don't** add shadows beyond the viewer handle's legibility shadow and the divider halo.
