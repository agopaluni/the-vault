//
//  Chrome.swift
//  The Vault
//
//  The app's small control vocabulary. Every screen is built from these:
//
//   • PageHeader   — the one bar at the top: title, navigation, actions.
//                    Doubles as the window's drag area (the title bar is hidden).
//   • ContextBar   — a thin line under it: counts, search, filters.
//   • Tray + KeyButton — actions, with their keyboard shortcut written on the
//                    button. One amber (primary) button per screen at most.
//   • Quiet / icon buttons for everything secondary.
//
//  A step inside a project hands its buttons to the project header with
//  `.stepActions { … }`, so the header never grows a second row.
//

import SwiftUI
import AppKit

extension Theme {
    /// Recessed wells: button trays, search fields, segmented tracks.
    static let well = Color(hex: "#141417")!
    static let wellStroke = Color(hex: "#2C2C33")!
    static let headerHeight: CGFloat = 52
    /// Leading inset of a page header while the sidebar is hidden. Measured on
    /// macOS 26: the page then starts ~45pt left of the window edge, and the
    /// traffic lights plus the system sidebar toggle end at x≈118, so content
    /// begins at x≈126. On earlier macOS the gap is simply a little wider.
    static let collapsedHeaderInset: CGFloat = 171
}

// MARK: - Shortcuts

/// A key combination, shown on the button and (optionally) registered on it.
struct Shortcut {
    let key: KeyEquivalent
    let modifiers: EventModifiers

    init(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    /// "⇧⌘S", "⌘↩" — modifiers in the order macOS menus use.
    var glyph: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        switch key {
        case .return: s += "↩"
        case .delete: s += "⌫"
        case .escape: s += "⎋"
        case .leftArrow: s += "←"
        case .rightArrow: s += "→"
        case .upArrow: s += "↑"
        case .downArrow: s += "↓"
        case .space: s += "Space"
        default: s += String(key.character).uppercased()
        }
        return s
    }
}

// MARK: - Key buttons

enum KeyRole { case primary, secondary, standalone }

private struct KeyRoleKey: EnvironmentKey { static let defaultValue: KeyRole = .secondary }
extension EnvironmentValues {
    var keyRole: KeyRole {
        get { self[KeyRoleKey.self] }
        set { self[KeyRoleKey.self] = newValue }
    }
}

/// A text button with its shortcut written on it, after the label, in a
/// dimmer tone of the label colour.
///
/// `registersShortcut: false` when a menu-bar command already owns the key
/// (the button shows it so it can be learned, the menu handles it).
struct KeyButton: View {
    let title: String
    var shortcut: Shortcut?
    var role: KeyRole = .secondary
    var registersShortcut = true
    var help: String?
    let action: () -> Void

    init(_ title: String, shortcut: Shortcut? = nil, role: KeyRole = .secondary,
         registersShortcut: Bool = true, help: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.shortcut = shortcut
        self.role = role
        self.registersShortcut = registersShortcut
        self.help = help
        self.action = action
    }

    var body: some View {
        let button = Button(action: action) {
            HStack(spacing: 9) {
                Text(title).lineLimit(1)
                if let shortcut { ShortcutText(glyph: shortcut.glyph) }
            }
        }
        .buttonStyle(KeyButtonStyle(role: role))
        .help(help ?? shortcut.map { "\(title) (\($0.glyph))" } ?? title)
        .accessibilityLabel(title)
        if let shortcut, registersShortcut {
            button.keyboardShortcut(shortcut.key, modifiers: shortcut.modifiers)
        } else {
            button
        }
    }
}

/// The shortcut half of a key button. Reads its colour from the button's role.
struct ShortcutText: View {
    let glyph: String
    @Environment(\.keyRole) private var role

    var body: some View {
        Text(glyph)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(role == .primary ? Theme.background.opacity(0.72) : Theme.textTertiary)
            .accessibilityHidden(true)
    }
}

struct KeyButtonStyle: ButtonStyle {
    var role: KeyRole = .secondary

    func makeBody(configuration: Configuration) -> some View {
        KeyButtonBody(configuration: configuration, role: role)
    }
}

private struct KeyButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let role: KeyRole
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(.system(size: 13, weight: role == .primary ? .semibold : .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(background))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(stroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .environment(\.keyRole, role)
            .opacity(isEnabled ? 1 : 0.4)
            .focusRing(cornerRadius: 7)
            .onHover { hovering = $0 }
    }

    private var pressed: Bool { configuration.isPressed }

    private var foreground: Color {
        switch role {
        case .primary: return Theme.background
        case .secondary: return hovering ? Theme.textPrimary : Theme.textSecondary
        case .standalone: return Theme.textPrimary
        }
    }

    private var background: Color {
        switch role {
        case .primary:
            return pressed ? Theme.accentMuted : (hovering ? Color(hex: "#FFBC3D")! : Theme.accent)
        case .secondary:
            return pressed ? Theme.surfaceHover : (hovering ? Theme.surfaceRaised : .clear)
        case .standalone:
            return pressed ? Theme.surface : (hovering ? Theme.surfaceHover : Theme.surfaceRaised)
        }
    }

    private var stroke: Color {
        switch role {
        case .primary: return Color(hex: "#FFC65A")!
        case .secondary: return .clear
        case .standalone: return Theme.stroke
        }
    }
}

/// A recessed tray holding a step's buttons (secondary first, primary last).
struct Tray<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 3) { content }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.well))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.wellStroke))
            .fixedSize()
    }
}

/// A pull-down that sits in a tray and looks like a secondary key button.
struct TrayMenu<Items: View>: View {
    let title: String
    var help: String?
    @ViewBuilder let items: Items
    @State private var hovering = false

    var body: some View {
        Menu { items } label: {
            Text(title).font(.system(size: 13, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .foregroundStyle(hovering ? Theme.textPrimary : Theme.textSecondary)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(hovering ? Theme.surfaceRaised : .clear))
        .onHover { hovering = $0 }
        .help(help ?? title)
    }
}

// MARK: - Keyboard focus

/// The keyboard focus ring for the app's custom buttons: 2pt amber, drawn by
/// us so it's identical everywhere (the system's is turned off on macOS 14+
/// so there's never a double ring).
private struct FocusRing: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
                    .strokeBorder(Theme.accent, lineWidth: 2)
                    .padding(-3)
                    .opacity(isFocused ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .modifier(NoSystemFocusEffect())
    }
}

private struct NoSystemFocusEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) { content.focusEffectDisabled() } else { content }
    }
}

extension View {
    func focusRing(cornerRadius: CGFloat) -> some View { modifier(FocusRing(cornerRadius: cornerRadius)) }
}

// MARK: - Quiet & icon buttons

/// Small text actions inside content: "Use slate", "Rename…", "Copy…".
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { QuietBody(configuration: configuration) }

    private struct QuietBody: View {
        let configuration: ButtonStyle.Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovering ? Theme.textPrimary : Theme.textSecondary)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(configuration.isPressed ? Theme.surfaceHover : (hovering ? Theme.surfaceRaised : .clear)))
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.4)
                .focusRing(cornerRadius: 5)
                .onHover { hovering = $0 }
        }
    }
}

/// Icon-only buttons. Callers always add `.help` and an accessibility label.
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 26
    func makeBody(configuration: Configuration) -> some View { IconBody(configuration: configuration, size: size) }

    private struct IconBody: View {
        let configuration: ButtonStyle.Configuration
        let size: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(hovering ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(configuration.isPressed ? Theme.surfaceHover : (hovering ? Theme.surfaceRaised : .clear)))
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.4)
                .focusRing(cornerRadius: 6)
                .onHover { hovering = $0 }
        }
    }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: QuietButtonStyle { QuietButtonStyle() }
}
extension ButtonStyle where Self == IconButtonStyle {
    static var icon: IconButtonStyle { IconButtonStyle() }
}

/// A labelled pull-down for a step's own options ("Slates ▾", "Sketch ▾"),
/// so it never reads as a second copy of the project's ⋯ menu above it.
struct TextMenu<Items: View>: View {
    let title: String
    var help: String?
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: { Text(title).font(.system(size: 12, weight: .medium)) }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .fixedSize()
            .foregroundStyle(Theme.textSecondary)
            .help(help ?? title)
    }
}

/// An icon-only pull-down (⋯ menus).
struct IconMenu<Items: View>: View {
    let systemImage: String
    let label: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: { Image(systemName: systemImage) }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(Theme.textSecondary)
            .frame(width: 26, height: 26)
            .accessibilityLabel(label)
            .help(label)
    }
}

// MARK: - Bars

private struct SidebarCollapsedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True while the window's sidebar is hidden.
    var sidebarCollapsed: Bool {
        get { self[SidebarCollapsedKey.self] }
        set { self[SidebarCollapsedKey.self] = newValue }
    }
}

/// The one bar at the top of a page. The title bar is hidden, so this is also
/// where the window is dragged from.
struct PageHeader<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @Environment(\.sidebarCollapsed) private var sidebarCollapsed

    var body: some View {
        HStack(spacing: 18) {
            leading
            Spacer(minLength: 12)
            trailing
        }
        // With the sidebar hidden, the header runs under the traffic lights and
        // the system's sidebar toggle, so its content starts after them.
        .padding(.leading, sidebarCollapsed ? Theme.collapsedHeaderInset : 20)
        .padding(.trailing, 14)
        .frame(height: Theme.headerHeight)
        .frame(maxWidth: .infinity)
        .background(WindowDragArea().background(Theme.surface))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }
}

/// The thin line under a header: counts on the left, view controls on the right.
struct ContextBar<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            leading
            Spacer(minLength: 12)
            trailing
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, 16)
        .frame(height: 38)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }
}

/// A one-line notice under the bars ("ASG_V60 is disconnected…").
struct NoticeLine<Trailing: View>: View {
    let text: String
    var tone: Color = Theme.textSecondary
    var dot: Color? = nil
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            if let dot { Circle().fill(dot).frame(width: 7, height: 7).accessibilityHidden(true) }
            Text(text).foregroundStyle(tone).lineLimit(2)
            Spacer(minLength: 8)
            trailing
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.stroke))
        .padding(.horizontal, 16).padding(.top, 12)
    }
}

extension NoticeLine where Trailing == EmptyView {
    init(_ text: String, tone: Color = Theme.textSecondary, dot: Color? = nil) {
        self.init(text: text, tone: tone, dot: dot) { EmptyView() }
    }
}

// MARK: - Step actions → project header

/// A step's buttons, lifted into the project header.
struct StepActions {
    let view: AnyView
}

struct StepActionsKey: PreferenceKey {
    static var defaultValue: StepActions? = nil
    static func reduce(value: inout StepActions?, nextValue: () -> StepActions?) {
        value = nextValue() ?? value
    }
}

extension View {
    /// Put these buttons in the project header while this step is showing.
    func stepActions<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
        preference(key: StepActionsKey.self, value: StepActions(view: AnyView(actions())))
    }
}

// MARK: - Window dragging

/// Drags the window (and zooms on double-click) from empty header space.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                // Respect System Settings ▸ Desktop & Dock ▸ double-click a title bar.
                let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                if action == "Minimize" { window?.performMiniaturize(nil) }
                else if action != "None" { window?.performZoom(nil) }
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}
