import AppKit
import SwiftUI

/// Ping's colours. Each one has a light and a dark value.
enum Theme {
    // Every token resolves from the active theme (see ThemeSystem.swift) at draw time.
    private static func t(_ pick: @escaping (ThemeColors) -> UInt32) -> Color { Color(nsColor: ThemeManager.color(pick)) }
    private static func n(_ light: CGFloat, _ dark: CGFloat) -> Color { Color(nsColor: ThemeManager.neutral(light: light, dark: dark)) }

    static var flame: Color { t(\.accent) }
    static var rose: Color { t(\.warn) }
    static var onAccent: Color { t(\.onAccent) }

    // Surfaces
    static var sidebar: Color { t(\.sidebar) }
    static var canvas: Color { t(\.canvas) }
    static var editor: Color { t(\.canvas) }
    static var card: Color { n(0.05, 0.04) }
    static var cardStrong: Color { n(0.08, 0.07) }
    static var field: Color { n(0.06, 0.055) }
    static var fieldFocused: Color { n(0.09, 0.085) }
    static var hairline: Color { n(0.10, 0.05) }
    static var faint: Color { n(0.06, 0.035) }
    static var track: Color { n(0.09, 0.09) }
    static var segment: Color {
        Color(nsColor: NSColor(name: nil) { a in
            let c = ThemeManager.shared.theme(for: a).colors
            return c.isDark ? ThemeManager.rgb(c.overlay, alpha: 0.12) : .white
        })
    }

    // Status
    static var success: Color { t(\.success) }
    static var warn: Color { t(\.warn) }
    static var danger: Color { t(\.danger) }
    static var info: Color { t(\.info) }
    static var varOK: Color { t(\.success) }
    static var varMissing: Color { t(\.danger) }

    // Text
    static var ink: Color { t(\.ink) }
    static var mutedInk: Color { t(\.muted) }

    /// One solid accent; no gradients anywhere.
    static var accent: Color { flame }
    static var hero: Color { card }

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func method(_ m: String) -> Color {
        switch m.lowercased() {
        case "get": success
        case "post": warn
        case "put": info
        case "patch": t(\.patch)
        case "delete": danger
        case "gql", "graphql": t(\.graphql)
        default: mutedInk
        }
    }

    static func status(_ code: Int?) -> Color {
        switch code ?? 0 {
        case 200..<300: success
        case 300..<400: info
        case 400..<500: warn
        default: danger
        }
    }

    static func adaptive(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return rgb(isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }

    static func nsAdaptive(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            rgb(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light, alpha: 1)
        }
    }

    private static func rgb(_ hex: UInt32, alpha: CGFloat) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension View {
    /// A soft rounded card with a hairline border.
    func card(radius: CGFloat = 12, fill: Color = Theme.card) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
    }
}


/// One icon per action, used everywhere (window, menu bar, history, response pane).
enum Icons {
    static let send = "arrow.up"
    static let resend = "arrow.clockwise"
    static let copy = "doc.on.doc"
    static let curl = "chevron.left.forwardslash.chevron.right"
    static let link = "link"
    static let open = "arrow.up.forward.app"
    static let terminal = "apple.terminal"
    static let history = "clock"
    static let delete = "trash"
    static let save = "square.and.arrow.down"
    static let add = "plus"
    static let quit = "power"
    static let reveal = "folder"
    static let environment = "globe"
}
