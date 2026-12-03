import AppKit
import Observation
import SwiftUI

/// Every colour a theme defines. Neutral fills (hover, fields, borders) are derived from `overlay`.
struct ThemeColors {
    var isDark: Bool
    // surfaces
    var sidebar: UInt32      // panels, tab bar, title bar
    var canvas: UInt32       // editor / content background
    var overlay: UInt32      // base for translucent neutrals (white on dark, text colour on light)
    // text
    var ink: UInt32
    var muted: UInt32
    // accent
    var accent: UInt32
    var onAccent: UInt32
    // status
    var success: UInt32
    var warn: UInt32
    var danger: UInt32
    var info: UInt32
    // HTTP methods (others use status colours)
    var patch: UInt32
    var graphql: UInt32
    // syntax
    var key: UInt32
    var string: UInt32
    var number: UInt32
    var literal: UInt32
    var comment: UInt32
    var function: UInt32
    var pathParam: UInt32
}

struct PingTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let colors: ThemeColors
    var isDark: Bool { colors.isDark }

    static func == (a: PingTheme, b: PingTheme) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

// MARK: - Built-in themes

extension PingTheme {
    static let cursorDark = PingTheme(id: "cursor-dark", name: "Cursor Dark", colors: ThemeColors(
        isDark: true, sidebar: 0x141414, canvas: 0x1A1A1A, overlay: 0xFFFFFF,
        ink: 0xD6D6DD, muted: 0x8B8B8B, accent: 0x88C0D0, onAccent: 0x141414,
        success: 0xA3BE8C, warn: 0xEBCB8B, danger: 0xBF616A, info: 0x88C0D0, patch: 0xAAA0FA, graphql: 0xE394DC,
        key: 0x81D2CE, string: 0xE394DC, number: 0xEBC88D, literal: 0x83D6C5, comment: 0x6D6D6D, function: 0xEFB080, pathParam: 0xAAA0FA))

    static let ayuLight = PingTheme(id: "ayu-light", name: "Ayu Light", colors: ThemeColors(
        isDark: false, sidebar: 0xF3F4F5, canvas: 0xFCFCFC, overlay: 0x5C6166,
        ink: 0x5C6166, muted: 0x8A9199, accent: 0xFA8D3E, onAccent: 0xFFFFFF,
        success: 0x86B300, warn: 0xF2AE49, danger: 0xE65050, info: 0x399EE6, patch: 0xA37ACC, graphql: 0xF07171,
        key: 0x399EE6, string: 0x86B300, number: 0xA37ACC, literal: 0xFA8D3E, comment: 0xADAEB1, function: 0xF2AE49, pathParam: 0xA37ACC))

    static let brunoDark = PingTheme(id: "bruno-dark", name: "Bruno Dark", colors: ThemeColors(
        isDark: true, sidebar: 0x252526, canvas: 0x1E1E1E, overlay: 0xFFFFFF,
        ink: 0xCCCCCC, muted: 0x9D9D9D, accent: 0xF4AA41, onAccent: 0x1E1E1E,
        success: 0x8CD656, warn: 0xD69956, danger: 0xF06F57, info: 0x569CD6, patch: 0xD69956, graphql: 0xCD56D6,
        key: 0x9CDCFE, string: 0xCE9178, number: 0xB5CEA8, literal: 0x569CD6, comment: 0x6A9955, function: 0xDCDCAA, pathParam: 0xC586C0))

    static let brunoLight = PingTheme(id: "bruno-light", name: "Bruno Light", colors: ThemeColors(
        isDark: false, sidebar: 0xF3F3F3, canvas: 0xFFFFFF, overlay: 0x343434,
        ink: 0x343434, muted: 0x838383, accent: 0xD97706, onAccent: 0xFFFFFF,
        success: 0x047857, warn: 0xCA7811, danger: 0xB91C1C, info: 0x1D4ED8, patch: 0xCA7811, graphql: 0x8E44AD,
        key: 0x0451A5, string: 0xA31515, number: 0x098658, literal: 0x0000FF, comment: 0x008000, function: 0x795E26, pathParam: 0x8E44AD))

    static let oneDark = PingTheme(id: "one-dark", name: "One Dark", colors: ThemeColors(
        isDark: true, sidebar: 0x21252B, canvas: 0x282C34, overlay: 0xFFFFFF,
        ink: 0xABB2BF, muted: 0x7F848E, accent: 0x61AFEF, onAccent: 0x21252B,
        success: 0x98C379, warn: 0xE5C07B, danger: 0xE06C75, info: 0x61AFEF, patch: 0xC678DD, graphql: 0xC678DD,
        key: 0xE06C75, string: 0x98C379, number: 0xD19A66, literal: 0x56B6C2, comment: 0x5C6370, function: 0x61AFEF, pathParam: 0xC678DD))

    static let nord = PingTheme(id: "nord", name: "Nord", colors: ThemeColors(
        isDark: true, sidebar: 0x2E3440, canvas: 0x323946, overlay: 0xECEFF4,
        ink: 0xD8DEE9, muted: 0x8C96A8, accent: 0x88C0D0, onAccent: 0x2E3440,
        success: 0xA3BE8C, warn: 0xEBCB8B, danger: 0xBF616A, info: 0x81A1C1, patch: 0xB48EAD, graphql: 0xB48EAD,
        key: 0x8FBCBB, string: 0xA3BE8C, number: 0xB48EAD, literal: 0x81A1C1, comment: 0x616E88, function: 0x88C0D0, pathParam: 0xB48EAD))

    static let githubLight = PingTheme(id: "github-light", name: "GitHub Light", colors: ThemeColors(
        isDark: false, sidebar: 0xF6F8FA, canvas: 0xFFFFFF, overlay: 0x1F2328,
        ink: 0x1F2328, muted: 0x656D76, accent: 0x0969DA, onAccent: 0xFFFFFF,
        success: 0x1A7F37, warn: 0x9A6700, danger: 0xCF222E, info: 0x0969DA, patch: 0x8250DF, graphql: 0x8250DF,
        key: 0x0550AE, string: 0x0A3069, number: 0x0550AE, literal: 0xCF222E, comment: 0x6E7781, function: 0x8250DF, pathParam: 0x8250DF))

    static let all: [PingTheme] = [cursorDark, brunoDark, oneDark, nord, ayuLight, brunoLight, githubLight]
    static func named(_ id: String) -> PingTheme? { all.first { $0.id == id } }
}

// MARK: - Active theme

/// Which theme is active. `fixedID == nil` follows the system appearance using `lightID` / `darkID`.
@Observable
final class ThemeManager {
    static let shared = ThemeManager()

    var lightID: String { didSet { save() } }
    var darkID: String { didSet { save() } }
    var fixedID: String? { didSet { save(); applyAppearance() } }
    /// Bumped on every change; root views use it to re-render with the new colours.
    private(set) var version = 0

    private init() {
        lightID = Store.shared.string("theme.light") ?? PingTheme.ayuLight.id
        darkID = Store.shared.string("theme.dark") ?? PingTheme.cursorDark.id
        fixedID = Store.shared.string("theme.fixed")
    }

    var light: PingTheme { PingTheme.named(lightID) ?? .ayuLight }
    var dark: PingTheme { PingTheme.named(darkID) ?? .cursorDark }
    var fixed: PingTheme? { fixedID.flatMap(PingTheme.named) }

    /// The theme for a given appearance (called from dynamic NSColors while drawing).
    func theme(for appearance: NSAppearance) -> PingTheme {
        if let fixed { return fixed }
        return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
    }

    /// Forces system controls (menus, scrollbars, text cursors) to match a fixed theme's darkness.
    func applyAppearance() {
        NSApp?.appearance = fixed.map { NSAppearance(named: $0.isDark ? .darkAqua : .aqua) } ?? nil
    }

    private func save() {
        Store.shared.set("theme.light", lightID)
        Store.shared.set("theme.dark", darkID)
        Store.shared.set("theme.fixed", fixedID)
        version += 1
    }
}

extension ThemeManager {
    /// A dynamic colour resolved from the active theme at draw time.
    static func color(alpha: CGFloat = 1, _ pick: @escaping (ThemeColors) -> UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let c = shared.theme(for: appearance).colors
            return rgb(pick(c), alpha: alpha)
        }
    }

    /// A translucent neutral derived from the theme's overlay colour (different strength on light / dark).
    static func neutral(light: CGFloat, dark: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let c = shared.theme(for: appearance).colors
            return rgb(c.overlay, alpha: c.isDark ? dark : light)
        }
    }

    static func rgb(_ hex: UInt32, alpha: CGFloat) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

// MARK: - Settings UI

struct ThemeSettingsView: View {
    @Bindable private var tm = ThemeManager.shared

    var body: some View {
        ScrollView {
            content.padding(24)
        }
        .frame(width: 620, height: 640, alignment: .topLeading)
        .background(Theme.canvas)
        .foregroundStyle(Theme.ink)
        .id(tm.version)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Appearance").font(Theme.rounded(16, .bold))
            SegmentTabs(selection: Binding(get: { tm.fixedID == nil ? "system" : "fixed" },
                                           set: { tm.fixedID = $0 == "system" ? nil : (tm.fixedID ?? tm.darkID) }),
                        options: [("system", "Follow System", 0), ("fixed", "Always Use One Theme", 0)])
                .fixedSize()
            if tm.fixedID == nil {
                section("Light", themes: PingTheme.all.filter { !$0.isDark }, selected: tm.lightID) { tm.lightID = $0 }
                section("Dark", themes: PingTheme.all.filter(\.isDark), selected: tm.darkID) { tm.darkID = $0 }
            } else {
                section("Theme", themes: PingTheme.all, selected: tm.fixedID ?? "") { tm.fixedID = $0 }
            }
            AppIconPicker()
            MenuIconPicker()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func section(_ title: String, themes: [PingTheme], selected: String, pick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                ForEach(themes) { t in ThemeSwatch(theme: t, selected: t.id == selected).onTapGesture { pick(t.id) }.pointer() }
            }
        }
    }
}

/// A tiny mock of the app in a theme's colours.
struct ThemeSwatch: View {
    let theme: PingTheme
    let selected: Bool

    private func c(_ hex: UInt32, _ a: CGFloat = 1) -> Color { Color(nsColor: ThemeManager.rgb(hex, alpha: a)) }

    var body: some View {
        let t = theme.colors
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(0..<4, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2).fill(c(i == 1 ? t.overlay : t.muted, i == 1 ? 0.25 : 0.6)).frame(width: 26, height: 3)
                    }
                }
                .padding(6).frame(width: 40).frame(maxHeight: .infinity, alignment: .top).background(c(t.sidebar))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 2).fill(c(t.overlay, 0.08)).frame(height: 8)
                        RoundedRectangle(cornerRadius: 2).fill(c(t.accent)).frame(width: 14, height: 8)
                    }
                    HStack(spacing: 2) { bar(t.key, 14); bar(t.string, 22) }
                    HStack(spacing: 2) { bar(t.key, 10); bar(t.number, 12) }
                    HStack(spacing: 2) { bar(t.key, 16); bar(t.literal, 10) }
                }
                .padding(6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(c(t.canvas))
            }
            .frame(height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? Theme.flame : Theme.hairline, lineWidth: selected ? 2 : 1))
            HStack(spacing: 5) {
                if selected { Image(systemName: "checkmark.circle.fill").font(.system(size: 10)).foregroundStyle(Theme.flame) }
                Text(theme.name).font(Theme.rounded(12, selected ? .semibold : .regular))
            }
        }
    }

    private func bar(_ hex: UInt32, _ w: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1.5).fill(c(hex)).frame(width: w, height: 3)
    }
}
