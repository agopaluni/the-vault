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
rounded:
  row-thumb: "4px"
  thumbnail: "6px"
  control: "8px"
  section: "10px"
  pill: "999px"
spacing:
  hairline: "1px"
  tight: "4px"
  sm: "8px"
  md: "12px"
  bar: "14px"
  lg: "16px"
components:
  button-primary:
    backgroundColor: "{colors.tungsten-amber}"
    textColor: "{colors.edit-bay-black}"
    rounded: "{rounded.control}"
    padding: "3px 10px"
  button-bordered:
    backgroundColor: "{colors.raised-graphite}"
    textColor: "{colors.text-primary}"
    rounded: "{rounded.control}"
    padding: "3px 10px"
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
  action-bar:
    backgroundColor: "{colors.raised-graphite}"
    padding: "8px 14px"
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

A three-column macOS split view: sidebar (220–320pt), content, and an optional 360pt detail panel. The window's minimum is 1040pt, so the content column must work from ~430pt (detail open) upward.

Contextual action bars sit at the top of their content (padding 8×14) and **adapt instead of overflowing**: full labels → icon-only secondary actions → primary actions plus a More menu (`ViewThatFits`). Long counts live on their own status line beneath the bar. Mode pickers fall back from segments to a menu when narrow. The filter bar scrolls horizontally with a trailing fade cue. The Sketch bin (260pt) can be hidden (⌥⌘B).

Rhythm: 4pt between sketch blocks, 8pt grid gaps and control spacing, 12–16pt panel padding, 14pt bar insets.

## Elevation & Depth

Flat by default. Depth is tonal: Edit-Bay Black → Panel Charcoal → Raised Graphite, separated by 1px hairlines. The only shadows are tiny legibility shadows under icons sitting on footage (map pins, the circled star on a block). Selection is shown with Tungsten Amber strokes and low-opacity amber tints (6–18%), never with lift.

### Named Rules
**The Tonal Layers Rule.** A surface above another is one step lighter on the charcoal ladder and divided by a hairline. Panels never cast shadows.

## Shapes

Gentle, small radii that read as tool rather than toy: 4pt row thumbnails, 6pt thumbnails and sketch blocks, 8pt controls and group containers, 10pt sketch sections, capsules for chips. Cards (text placeholders) use a dashed hairline border so they read as "not shot yet".

## Components

### Buttons
- **Shape:** native macOS bordered controls, small control size (8pt radius).
- **Primary:** `.borderedProminent` tinted Tungsten Amber — one per screen at most (Read Footage on Footage/Log, Add to Film, Save for Premiere…). Paid Claude actions are never primary.
- **Secondary:** `.bordered` on Raised Graphite; collapse to icon-only (tooltip + accessibility label kept) when space is tight.
- **Icon-only:** always carry a `.help` tooltip and an `accessibilityLabel` naming the action and its object ("Circle 1B T3").

### Chips
- **Evidence chips:** Raised Graphite capsule, Text Secondary label + SF Symbol ("Slate", "Audio", "Tail slate", "AI", "Manual").
- **Shot-size chip:** Raised Graphite capsule with a hairline, Text Primary 11pt bold ("MCU").
- **NG chip:** Danger outline capsule, Danger bold "NG"; the row dims to 55%.
- **Location chip:** evidence style with the `mappin` symbol — never an emoji.

### Thumbnails & Badges
- 6pt radius tiles with a black-scrim badge row; the scene/take badge is a near-white SF Mono pill ("1B T1 · MCU"), the mistake badge is Danger Fill with white text, the circled star sits on a 50% black disc.

### Project steps
- A numbered step bar under the project header: Footage › Log › Sketch › Hand Off (⌘1–⌘4). The current step has an amber number disc and a Raised Graphite plate; each step shows what's waiting in caption text (Warning when it needs attention: "3 to check").
- The project header is stable — name, type · clips · sources, Read Footage, and a ⋯ menu (Rename, Project Type, Delete, Tag Content with Claude). It never changes shape on selection.

### Lists
- Native `List(selection:)` with the system selection highlight, arrow keys, ⇧/⌘-click and ⌘A. Rows: 72×48 thumbnail (decorative, hidden from VoiceOver), semibold name, filename caption, chips, trailing duration and actions. Selecting one clip opens the detail panel.

### Sketch (signature component)
- **Section:** Panel Charcoal, 10pt radius, hairline (Tungsten Amber 2pt when selected), header with selection circle, title, scene chips, runtime.
- **Block:** Raised Graphite, 6pt radius, a 4pt scene-colour stripe on top, 52pt thumbnail, label + shot size, note or duration; width by clip length (70–560pt) or uniform 130pt. Selected: 2pt Tungsten Amber stroke.
- **Group:** a named run of shots ("Convo — Maya / Jai OTS") in an amber-tinted (6%) container with a 1pt amber stroke; expanded it holds its blocks, collapsed it is one block with a strip of its shots' scene colours.
- **Card:** dashed hairline block with text — a placeholder for titles, VO, missing shots.

## Do's and Don'ts

### Do:
- **Do** keep the footage the brightest thing on screen; chrome stays on the charcoal ladder.
- **Do** use Tungsten Amber (#FFB020) only for the primary action, selection and circled takes.
- **Do** use Text Tertiary (#9696A0) as the lowest text tone — never Offline Gray for words.
- **Do** give every icon-only control a tooltip and an accessibility label that names its object.
- **Do** let action bars step down (labels → icons → More menu) rather than truncate or clip.
- **Do** honour Reduce Motion (cross-fade instead of slide, still placeholders instead of shimmer) and Increase Contrast (lifted text and hairline tokens).
- **Do** register every library edit with the window's undo manager.

### Don't:
- **Don't** add a light appearance or a second accent colour.
- **Don't** put shadows on panels, cards or blocks.
- **Don't** use emoji or Unicode glyphs as icons — SF Symbols only.
- **Don't** set overlay text below 11pt.
- **Don't** use scene colours for anything but which scene a shot belongs to.
- **Don't** build custom tap-to-select rows; use native List selection so keyboard and VoiceOver work.
