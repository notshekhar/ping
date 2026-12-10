import AppKit
import SwiftUI

/// The bar along the bottom of the main window: history and terminal on the left,
/// the collection's mock server and environment on the right.
struct StatusBar: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    static let height: CGFloat = 32

    var body: some View {
        HStack(spacing: 4) {
            StatusBarButton(symbol: Icons.history, title: "History", count: state.history.entries.count) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "history")
            }
            StatusBarButton(symbol: Icons.terminal, title: "Terminal", active: state.showTerminal) {
                withAnimation(.snappy) { state.showTerminal.toggle() }
            }
            .help("Toggle terminal (⌃`)")
            Spacer(minLength: 8)
            MockPill()
            EnvironmentPicker(compact: true)
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .background(Theme.sidebar)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1).allowsHitTesting(false) }
    }
}

private struct StatusBarButton: View {
    let symbol: String
    let title: String
    var count: Int = 0
    var active = false
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                Text(title).font(Theme.rounded(12))
                if count > 0 { Text(count.formatted()).font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk.opacity(0.8)) }
            }
            .foregroundStyle(active ? Theme.ink : Theme.mutedInk)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(active ? Theme.track : hovering ? Theme.card : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointer()
        .onHover { hovering = $0 }
    }
}
