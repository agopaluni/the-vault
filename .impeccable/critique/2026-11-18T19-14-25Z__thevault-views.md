---
target: whole app UX/UI
total_score: 20
max_score: 40
na_heuristics: 
p0_count: 2
p1_count: 16
target_identity: "file:/Users/atharvgopaluni/The Vault/TheVault/Views"
timestamp: 2026-11-18T19-14-25Z
slug: thevault-views
---
Method: dual-agent (A: design review · B: detector + code checks). Target: TheVault/Views (whole app) against PRODUCT.md.

Nielsen: 1 Status 2 · 2 Real world 2 · 3 Control 2 · 4 Consistency 1 · 5 Error prevention 2 · 6 Recognition 2 · 7 Efficiency 2 · 8 Minimalist 2 · 9 Recovery 3 · 10 Help 1 → 20/40 (Acceptable, bottom of band).

Specificity: half-authored. Scenes & Takes + Sketch are film-native; the shell is a generic photo/video library (Vlog default, photo filter bar everywhere, generic tags/content groups, film-blind inspector). Detector: 0 findings (no SwiftUI rules); greps: ~30 jargon strings, 10+ empty states without actions, 3 unlabeled icon controls, 34 unexplained disabled controls.

Priority issues:
1. [P0] Delete Project: one click, no confirm, no undo, destroys all logging (SidebarView.swift:165, LibraryStore deleteProject). harden
2. [P0] Project type permanent, defaults to Vlog, hides Scenes & Takes (NewProjectSheet.swift:25,64; ProjectView modes). onboard
3. [P1] IA ≠ workflow: 6 peer tabs out of order, empty In Project landing, hidden pick step, Needs Review at bottom, 9 analysis entry points (Analyze counts 168 for 84), 3 Add Source controls → 2 destinations, inert filter bar/Sort in projects. → 4-step Footage/Log/Sketch/Hand Off. shape/layout/distill
4. [P1] Misleading status: Flagged "No flagged clips" before analysis; count mismatches; Detect (84) after reading; paid AI as hero. clarify/harden/quieter
5. [P1] Hand-off loses logging (originals dragged, names only via copies); detail panel blind to film. shape

Persona red flags: Jordan (Vlog default, empty landing, AI hero, false all-clear); Alex (Home on every launch, no logging keys, header vanishes on selection, no rename); deadline indie (⌘O to library, forced picking, 168 vs 84, unsure at bottom, names lost in Premiere).

Minor: Source Media dims chosen clips + contradictory menu; ~16-item row menu; amber overloaded; Drag chip looks disabled; Clear Sketch hidden in Hand Off; magnifier icon for Reveal; thin projects list; offline tiles in grid.

Full list: 39 issues (2 P0 · 16 P1 · 17 P2 · 4 P3).
