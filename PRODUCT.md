# Product

<!-- impeccable:product-schema 1 -->

## Platform

macos

Native macOS (SwiftUI + AppKit, macOS 13+). None of Impeccable's `web` / `ios` / `android` / `adaptive` values fit; design against the macOS Human Interface Guidelines.

## Users

**Primary: the indie filmmaker sorting their own shoot.** A solo or small-crew filmmaker who shoots, logs and edits their own projects (e.g. the short film *More Or Less*: ~90 Sony clips on one card, slated scenes like 1A–4I, add-in scenes like 1B2, inserts and room tone). They are their own assistant editor: nobody else has logged the footage.

Other audiences (casual creators, crew assistant editors) are not the design target.

## Product Purpose

The Vault turns a pile of camera files into an organized, edit-ready project **before the edit starts**: get the footage in, see what was shot, identify every clip's scene and take, pick the keepers, block out the cut, and hand it to the NLE (Premiere Pro, DaVinci Resolve, Final Cut Pro).

Success: the filmmaker sits down at their NLE with every clip named, sorted and chosen, in a fraction of the time manual logging takes.

## Positioning

It reads the footage itself — the slate in the picture, the 2nd AC's spoken callout, the clap — on the Mac, for free, then cross-checks those readings against how the shoot names scenes. It never touches the original files.

## Operating Context

- **Moment of use:** before editing. The card has already been shot; the job is sort → select → sketch → hand off.
- **Workflow in order:** add the card/folder → pick what belongs in the film → read slates → fix the clips that need review → tag shot sizes and locations → choose between takes scene by scene (circle keepers / mark NG) → sketch the cut (sections, groups, interlacing) → hand off an XML/FCPXML to the NLE.
- **Information architecture (2026-11 UX pass, Selects added 2026-12):** every project is a few steps, each with one primary action — Footage → Log → Selects → Sketch → Hand Off (⌘1–⌘5) for Films; non-film projects have no Selects (⌘1–⌘4).
- **Environment:** a dim edit room; footage judged on screen; external drives and SD cards mount and unmount.
- **Tools beside it:** Premiere Pro, DaVinci Resolve, Final Cut Pro, Finder.

## Capabilities and Constraints

- Non-destructive: originals are only read; names are in-app; exports are copies.
- On-device by default (Vision OCR, on-device speech); Claude (paid API credits) only when the user asks.
- Projects own source folders; a project's clips are a curated selection from that pool.
- Film projects (the default) add Scenes & Takes (slate detection, inserts, room tone, shot sizes, locations, Circled / Usable / NG ratings); every project has the Sketch.
- Hand-off is a file the NLE imports (FCP7 XML for Premiere/Resolve, FCPXML 1.10 for Final Cut) carrying scene bins, take names, circled marks and real source timecode; copies are the secondary route.
- Detection is a suggestion; the user's choice always wins and every edit is undoable.
- **Known pain (from the owner):** getting started with projects, finding/organizing clips across many tabs, and the order of the film-tool steps were not obvious. The 2026-11 UX pass answered these with the four-step project, a Continue-first Home and a film-first New Project; UX research is still light, so validate with real shoots.

## Brand Commitments

- Name: **The Vault**. Visual system recorded in DESIGN.md ("The Dark Edit Bay").
- Film-native vocabulary: scene/take ("1B T1"), slate, callout, circled take, insert, room tone, OTS, MCU.

## Evidence on Hand

- Real footage: the *More Or Less* card (`/Volumes/ASG_V60/PRIVATE/More Or Less`), 94 clips, with the owner's 31 manual corrections used to measure detection accuracy.
- No user research, testimonials or usage data exist; do not invent them.

## Product Principles

1. **One obvious next step.** At every point the filmmaker should know what to do next in the sort → select → sketch → hand-off path.
2. **The footage does the logging.** Read it automatically; ask the human only where the machine is unsure.
3. **Never lose work, never touch originals.** Everything is reversible and non-destructive.
4. **Film language, not software language.** Takes, slates, inserts, circled takes — not "items", "analysis", "enrichment".
5. **Fast for someone who does this every shoot.** Keyboard paths and bulk actions for repeated work.

## Accessibility & Inclusion

WCAG AA contrast; VoiceOver and full keyboard operation; Reduce Motion and Increase Contrast honoured (established in the 2026-11 audit).
