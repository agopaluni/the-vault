//
//  TutorialView.swift
//  The Vault
//
//  A short guided tour: what The Vault does, the steps of a project, and
//  the one thing that needs setting up yourself (an AI key, optional).
//  Shown once on first launch; reopen it from Help ▸ The Vault Tutorial or
//  the link on Home.
//

import SwiftUI
import AppKit

enum Tutorial {
    static let seenKey = "tutorial.seen.v1"
    static let websiteURL = URL(string: "https://agopaluni.github.io/the-vault/")!

    struct Page: Identifiable {
        let id: Int
        let symbol: String
        let eyebrow: String
        let title: String
        let body: String
        let points: [(String, String)]     // (symbol, text)
    }

    static let pages: [Page] = [
        Page(id: 0, symbol: "film.stack", eyebrow: "Welcome",
             title: "Sort, log and hand off your shoot — before the edit.",
             body: "Point The Vault at a camera card or a folder. It reads your clips where they are, checks them, reads the slates, and hands an organised project to your editor.",
             points: [("lock.shield", "Your footage is never moved, renamed or changed. The Vault only reads it."),
                      ("desktopcomputer", "Everything runs on your Mac. Nothing is uploaded unless you choose an AI action."),
                      ("square.stack.3d.up", "Works with Premiere Pro, DaVinci Resolve and Final Cut Pro."),
                      ("ladybug", "This is an early release. If anything breaks or confuses you, Help ▸ Report a Bug writes the email for you.")]),
        Page(id: 1, symbol: "plus.rectangle.on.folder", eyebrow: "Start",
             title: "Make a project and add your footage.",
             body: "Choose New Project, pick a type (Film turns on scenes and takes), then add a card or folder. You can add more cards at any time.",
             points: [("folder.badge.questionmark", "macOS asks you to pick each folder once. That's the app's sandbox: it can only read what you choose."),
                      ("sdcard", "Unplug a card and its clips stay, with saved frames. Plug it back in to play them."),
                      ("arrow.triangle.branch", "Copied a card to your Mac? Click Locate… on the disconnected notice and pick the copy. Take names and readings carry over.")]),
        Page(id: 2, symbol: "rectangle.grid.2x2", eyebrow: "Step 1 · Footage",
             title: "Pick what belongs in the project.",
             body: "Every clip from your cards shows here. Add the ones you want; leave the rest out. Analyze checks each clip on your Mac.",
             points: [("exclamationmark.triangle", "Flags mistakes: lens cap left on, out of focus, accidental recordings, overexposure, clipped audio."),
                      ("hand.tap", "Click to select, Shift-click for a range, double-click for details and playback.")]),
        Page(id: 3, symbol: "list.bullet.rectangle", eyebrow: "Step 2 · Log",
             title: "Scenes and takes, read for you.",
             body: "Read Footage looks at the clapperboard and listens to the spoken callout (\u{201C}Scene 1B, take 2\u{201D}) — on your Mac — and groups clips by scene.",
             points: [("pencil", "Fix a slate ⌘E; it's undoable and never renames the file."),
                      ("questionmark.circle", "Next clip to check ⌘] jumps to the ones it wasn't sure about."),
                      ("sparkles", "Still unsure? Ask AI can read the slate from a few frames (optional, see the last page).")]),
        Page(id: 4, symbol: "star.square.on.square", eyebrow: "Step 3 · Selects",
             title: "Choose your takes, scene by scene.",
             body: "Each scene's takes line up under a big player, and every take starts at its clap, so you can step through the performances side by side.",
             points: [("star", "C circles a take, X marks it NG, ↩ circles it and moves to the next scene."),
                      ("rectangle.split.2x1", "Compare (A) plays two takes next to each other, started together from the clap."),
                      ("film", "Films only. Other projects go straight from Log to Sketch.")]),
        Page(id: 5, symbol: "rectangle.3.group", eyebrow: "Step 4 · Sketch",
             title: "Lay out a rough cut.",
             body: "Drag takes into sections to sketch the order of the edit. Split into Scenes builds it for you from the log.",
             points: [("doc.text", "Structure from Script reads your screenplay (Final Draft, PDF, Word, Fountain) and shot list (Excel, CSV) and lines clips up with it."),
                      ("arrow.uturn.backward", "Everything is undoable, and nothing touches the files.")]),
        Page(id: 6, symbol: "shippingbox", eyebrow: "Step 5 · Hand Off",
             title: "Give your editor a head start.",
             body: "Save an XML for Premiere Pro, DaVinci Resolve or Final Cut Pro: bins per scene, clips named like 1B T2, circled takes marked, real timecode.",
             points: [("doc.on.doc", "Or copy the clips out with readable names and a SlateLog.csv."),
                      ("hand.draw", "Or drag the Sketch straight into a bin or timeline, in order.")]),
        Page(id: 7, symbol: "key", eyebrow: "Optional · AI",
             title: "Bring your own AI key: Claude, GPT or Gemini.",
             body: "Three extras use an AI model: Ask AI (read unclear slates), Tag Content, and Refine Structure (build the sketch from your script). Everything else works without one. Use whichever provider you already pay for.",
             points: [("1.circle", "Create a key with Anthropic (Claude), OpenAI (GPT) or Google AI Studio (Gemini). They bill you directly, per use."),
                      ("2.circle", "Paste it in Settings ▸ AI and pick a model for each job. A better model gets you better results: larger ones read hard slates far more reliably, and cost more per clip."),
                      ("3.circle", "Before anything is sent, The Vault tells you which provider gets it and exactly what (a few frames, transcripts, script text), and you confirm.")]),
    ]
}

struct TutorialView: View {
    let onClose: () -> Void
    var onNewProject: (() -> Void)? = nil
    @State private var index = 0

    private var page: Tutorial.Page { Tutorial.pages[index] }
    private var isLast: Bool { index == Tutorial.pages.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(page.eyebrow.uppercased())
                    .font(.system(size: 11, weight: .semibold)).tracking(0.8)
                    .foregroundStyle(Theme.accent)
                Spacer()
                Button("Skip Tour") { finish() }
                    .buttonStyle(.quiet)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 28).padding(.top, 22)

            HStack(alignment: .top, spacing: 26) {
                Image(systemName: page.symbol)
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 72, height: 72)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surfaceRaised))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 12) {
                    Text(page.title)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(page.body)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(Array(page.points.enumerated()), id: \.offset) { _, point in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: point.0)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.textTertiary)
                                    .frame(width: 16)
                                    .accessibilityHidden(true)
                                Text(point.1)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, 4)

                    if isLast {
                        HStack(spacing: 10) {
                            Button("Open Settings") { AppSettingsWindow.open(tab: .ai) }
                        }
                        .padding(.top, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxHeight: .infinity, alignment: .top)
            .id(index)
            .accessibilityElement(children: .contain)

            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    ForEach(Tutorial.pages) { p in
                        Circle()
                            .fill(p.id == index ? Theme.accent : Theme.stroke)
                            .frame(width: 6, height: 6)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Page \(index + 1) of \(Tutorial.pages.count)")
                Spacer()
                if index > 0 {
                    Button("Back") { index -= 1 }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                }
                if isLast {
                    if let onNewProject {
                        Button("New Project") { finish(); onNewProject() }
                    }
                    Button("Done") { finish() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Next") { index += 1 }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 16)
            .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
        }
        .frame(width: 640, height: 430)
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: Tutorial.seenKey)
        onClose()
    }
}

/// Presents the tutorial as an AppKit sheet on the main window (reliable at
/// launch, and it queues behind any other sheet, e.g. the folder-access one).
@MainActor
enum TutorialPrompt {
    private static var sheet: NSWindow?

    static func show(onNewProject: (() -> Void)? = nil, attempt: Int = 0) {
        guard sheet == nil else { return }
        guard let host = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" && $0.isVisible })
                ?? NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) && $0.sheetParent == nil })
        else {
            if attempt < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { show(onNewProject: onNewProject, attempt: attempt + 1) }
            }
            return
        }
        let controller = NSHostingController(rootView: TutorialView(onClose: { dismiss() },
                                                                   onNewProject: onNewProject))
        let window = NSWindow(contentViewController: controller)
        sheet = window
        host.beginSheet(window)
    }

    /// First launch only.
    static func showIfFirstLaunch(onNewProject: (() -> Void)? = nil) {
        guard !UserDefaults.standard.bool(forKey: Tutorial.seenKey) else { return }
        show(onNewProject: onNewProject)
    }

    static func dismiss() {
        guard let window = sheet else { return }
        sheet = nil
        window.sheetParent?.endSheet(window)
        window.orderOut(nil)
    }
}

/// Opens the Settings window (⌘,) on a given tab. Uses the app menu's own
/// Settings item, which works on every macOS version this app supports.
@MainActor
enum AppSettingsWindow {
    enum Tab: Int { case analysis = 0, ai = 1, privacy = 2 }

    static func open(tab: Tab? = nil) {
        if let tab {
            UserDefaults.standard.set(tab.rawValue, forKey: "com_apple_SwiftUI_Settings_selectedTabIndex")
        }
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
              let index = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," }) else { return }
        appMenu.performActionForItem(at: index)
    }
}
