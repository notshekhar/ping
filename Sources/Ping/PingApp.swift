import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Lets `swift run` behave like a proper app (Dock icon, menu bar, focus).
        NSApp.setActivationPolicy(.regular)
        ThemeManager.shared.applyAppearance()
        AppIconManager.shared.apply()
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(AppState.shared.open)
    }

    /// Keep running in the menu bar after the main window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}


struct PingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @ViewState private var state = AppState.shared
    @ViewState private var theme = ThemeManager.shared

    var body: some Scene {
        Window("Ping", id: "main") {
            ContentView()
                .environment(state)
                .frame(minWidth: 1000, minHeight: 620)
                .onOpenURL { state.open($0) }
                .id(theme.version) // re-render with the new palette when the theme changes
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Request") {
                    if let c = state.activeCollection {
                        state.run { state.selection = try c.newRequest(in: c.root) }
                    }
                }
                .keyboardShortcut("n")
                .disabled(state.activeCollection == nil)
                Button("New Collection…") { state.createCollectionPanel() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Open Folder…") { state.openCollectionPanel() }
                    .keyboardShortcut("o")
            }
            CommandGroup(after: .newItem) {
                Divider()
                Button("Go to Request…") { state.showQuickOpen.toggle() }
                    .keyboardShortcut("p")
                    .disabled(state.collections.isEmpty)
                Button("Close Tab") { if let s = state.selection { state.closeTab(s) } }
                    .keyboardShortcut("w")
                    .disabled(state.selection == nil)
                Button("Next Tab") { state.selectTab(offset: 1) }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                Button("Previous Tab") { state.selectTab(offset: -1) }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
                Button("Next Tab ") { state.selectTab(offset: 1) }
                    .keyboardShortcut(.tab, modifiers: .control)
                Button("Previous Tab ") { state.selectTab(offset: -1) }
                    .keyboardShortcut(.tab, modifiers: [.control, .shift])
                ForEach(1...9, id: \.self) { n in
                    Button("Tab \(n)") { state.selectTab(number: n) }
                        .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command)
                }
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Request") { state.saveSelected() }
                    .keyboardShortcut("s")
                    .disabled(state.selectedRequest == nil)
            }
            CommandMenu("Request") {
                Button("Send") { state.send() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(state.selectedRequest == nil)
                Button("Copy as cURL") { state.copyCurl() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(state.selectedRequest == nil)
                Divider()
                Button("Environments…") { state.showEnvironmentEditor = true }
                    .keyboardShortcut("e")
                    .disabled(state.activeCollection == nil)
            }
            CommandMenu("Theme") {
                Button { theme.fixedID = nil } label: {
                    Text((theme.fixedID == nil ? "✓ " : "   ") + "Follow System (\(theme.light.name) / \(theme.dark.name))")
                }
                Divider()
                ForEach(PingTheme.all) { t in
                    Button { theme.fixedID = t.id } label: { Text((theme.fixedID == t.id ? "✓ " : "   ") + t.name) }
                }
                Divider()
                SettingsLink { Text("Theme Settings…") }
            }
            CommandGroup(after: .toolbar) {
                Button(state.showTerminal ? "Hide Terminal" : "Show Terminal") {
                    withAnimation(.snappy) { state.showTerminal.toggle() }
                }
                .keyboardShortcut("`", modifiers: .control)
                .disabled(state.activeCollection == nil)
            }
            CommandGroup(after: .windowList) {
                HistoryMenuButton()
                MockMenuButton()
            }
        }

        Window("Runner", id: "runner") {
            RunnerView()
                .environment(state)
                .id(theme.version)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100, height: 680)

        Window("Mock Server", id: "mock") {
            MockWindow()
                .environment(state)
                .id(theme.version)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1150, height: 700)

        Window("History", id: "history") {
            HistoryWindow()
                .environment(state)
                .id(theme.version)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100, height: 600)

        MenuBarExtra {
            MenuBarView()
                .environment(state)
                .id(theme.version)
        } label: {
            MenuBarIcon()
                .environment(state)
        }
        .menuBarExtraStyle(.window)

        Settings {
            ThemeSettingsView()
        }
    }
}

private struct MockMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Mock Server") {
            AppState.shared.mockTarget = AppState.shared.activeCollection
            openWindow(id: "mock")
        }
        .keyboardShortcut("m", modifiers: [.command, .shift])
    }
}

private struct HistoryMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("History") { openWindow(id: "history") }
            .keyboardShortcut("y")
    }
}
