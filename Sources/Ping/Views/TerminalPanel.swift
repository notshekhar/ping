import AppKit
import SwiftTerm
import SwiftUI

/// One shell per collection folder, kept alive while Ping runs (hiding the panel doesn't kill it).
final class TerminalSessions: NSObject, LocalProcessTerminalViewDelegate {
    static let shared = TerminalSessions()
    private var sessions: [String: LocalProcessTerminalView] = [:]
    /// Folders whose shell has exited; the panel offers a restart.
    private(set) var exited: Set<String> = []
    var onChange: (() -> Void)?

    func session(for dir: URL) -> LocalProcessTerminalView {
        if let s = sessions[dir.path] { return s }
        let tv = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 240))
        tv.processDelegate = self
        tv.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        tv.nativeBackgroundColor = NSColor(Theme.editor)
        tv.nativeForegroundColor = Palette.text
        tv.caretColor = NSColor(Theme.flame)
        tv.optionAsMetaKey = true

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "Ping"
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        tv.startProcess(executable: shell, args: [], environment: env.map { "\($0.key)=\($0.value)" },
                        execName: "-" + (shell as NSString).lastPathComponent, currentDirectory: dir.path)
        sessions[dir.path] = tv
        exited.remove(dir.path)
        return tv
    }

    func restart(_ dir: URL) {
        if let old = sessions.removeValue(forKey: dir.path) { old.removeFromSuperview() }
        exited.remove(dir.path)
        onChange?()
    }

    func hasExited(_ dir: URL) -> Bool { exited.contains(dir.path) }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        DispatchQueue.main.async {
            if let key = self.sessions.first(where: { $0.value === source })?.key { self.exited.insert(key) }
            self.onChange?()
        }
    }
}

/// Hosts the shell for `directory`, swapping views when the active collection changes.
private struct TerminalHost: NSViewRepresentable {
    let directory: URL
    let generation: Int

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) { attach(to: container) }

    private func attach(to container: NSView) {
        let tv = TerminalSessions.shared.session(for: directory)
        tv.nativeBackgroundColor = NSColor(Theme.editor)
        tv.nativeForegroundColor = Palette.text
        tv.caretColor = NSColor(Theme.flame)
        guard tv.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        tv.removeFromSuperview()
        tv.frame = container.bounds
        tv.autoresizingMask = [.width, .height]
        container.addSubview(tv)
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
    }
}

/// The bottom terminal panel: header + live shell in the active collection's folder.
struct TerminalPanel: View {
    @Environment(AppState.self) private var state
    let directory: URL
    let title: String
    @ViewState private var generation = 0

    var body: some View {
        VStack(spacing: 0) {
            ResizeHandle(axis: .vertical) { delta in
                state.terminalHeight = min(700, max(120, state.terminalHeight - delta))
            }
            HStack(spacing: 8) {
                Image(systemName: Icons.terminal).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.mutedInk)
                Text("Terminal").font(Theme.rounded(12, .bold))
                Text(title).font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
                Text(directory.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(Theme.mono(10.5)).foregroundStyle(Theme.mutedInk.opacity(0.8)).lineLimit(1).truncationMode(.head)
                Spacer()
                IconButton(symbol: Icons.resend, help: "Restart shell", size: 22) {
                    TerminalSessions.shared.restart(directory); generation += 1
                }
                IconButton(symbol: Icons.reveal, help: "Reveal in Finder", size: 22) {
                    NSWorkspace.shared.activateFileViewerSelecting([directory])
                }
                IconButton(symbol: "xmark", help: "Hide terminal (⌃`)", size: 22) {
                    withAnimation(.snappy) { state.showTerminal = false }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            TerminalHost(directory: directory, generation: generation)
                .id("\(directory.path)#\(generation)")
                .padding(.leading, 8)
                .background(Theme.editor)
        }
        .frame(height: state.terminalHeight)
        .background(Theme.editor)
        .onAppear { TerminalSessions.shared.onChange = { generation += 1 } }
    }
}
