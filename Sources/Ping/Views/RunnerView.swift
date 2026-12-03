import SwiftUI

/// Collection / folder runner window.
struct RunnerView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if let runner = state.runner {
            RunnerContent(runner: runner)
        } else {
            EmptyState(symbol: "play.circle", title: "Nothing to run",
                       message: "Right-click a collection or folder in the sidebar and choose Run…")
                .frame(minWidth: 700, minHeight: 420)
        }
    }
}

private struct RunnerContent: View {
    @Environment(AppState.self) private var state
    @Bindable var runner: RunnerState
    @ViewState private var tab = "Response"

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header.padding(.horizontal, 16).padding(.top, 36).padding(.bottom, 12).background(TitleBarArea())
                summary.padding(.horizontal, 16).padding(.bottom, 10)
                Rectangle().fill(Theme.faint).frame(height: 1)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(runner.items) { item in
                            RunnerRow(item: item, selected: runner.selected == item.id, locked: runner.isRunning)
                                .onTapGesture { runner.selected = item.id }
                                .pointer()
                        }
                    }
                    .padding(8)
                }
            }
            .frame(width: 440)
            .background(Theme.sidebar)
            Rectangle().fill(Theme.faint).frame(width: 1)
            detail.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 960, minHeight: 560)
        .foregroundStyle(Theme.ink)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "play.circle").font(.system(size: 18)).foregroundStyle(Theme.mutedInk)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Run \(runner.title)").font(Theme.rounded(15, .semibold))
                    Text("\(runner.included.count) of \(runner.items.count) requests · \(runner.collection.selectedEnvironmentName ?? "no environment")")
                        .font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                }
                Spacer()
                if runner.isRunning {
                    Button { runner.stop() } label: {
                        Label("Stop", systemImage: "stop.fill").font(Theme.rounded(12.5, .semibold))
                            .padding(.horizontal, 14).frame(height: 30)
                            .background(Capsule().fill(Theme.fieldFocused))
                    }
                    .buttonStyle(.plain).pointer()
                } else {
                    Button { runner.start(history: state.history) } label: {
                        Label("Run", systemImage: "play.fill").font(Theme.rounded(12.5, .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 16).frame(height: 30)
                            .background(Capsule().fill(Theme.flame))
                    }
                    .buttonStyle(.plain).pointer()
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(runner.included.isEmpty)
                }
            }
            HStack(spacing: 14) {
                Toggle("Stop on failure", isOn: $runner.stopOnFailure).toggleStyle(.checkbox).font(Theme.rounded(12))
                HStack(spacing: 6) {
                    Text("Delay").font(Theme.rounded(12)).foregroundStyle(Theme.mutedInk)
                    TextField("0", value: $runner.delayMs, format: .number)
                        .textFieldStyle(.plain).font(Theme.mono(12)).frame(width: 46)
                        .padding(.horizontal, 6).frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.field))
                    Text("ms").font(Theme.rounded(12)).foregroundStyle(Theme.mutedInk)
                }
                Spacer()
                TextAction(title: "All") { runner.items.forEach { $0.include = true } }
                TextAction(title: "None") { runner.items.forEach { $0.include = false } }
            }
            .disabled(runner.isRunning)
        }
    }

    private var summary: some View {
        let total = max(runner.included.count, 1)
        return VStack(spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 0) {
                    Rectangle().fill(Theme.success).frame(width: g.size.width * CGFloat(runner.passed) / CGFloat(total))
                    Rectangle().fill(Theme.danger).frame(width: g.size.width * CGFloat(runner.failed) / CGFloat(total))
                    Rectangle().fill(Theme.track)
                }
                .clipShape(Capsule())
            }
            .frame(height: 5)
            .animation(.snappy, value: runner.done)
            HStack(spacing: 12) {
                Label("\(runner.passed) passed", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
                Label("\(runner.failed) failed", systemImage: "xmark.circle.fill").foregroundStyle(runner.failed > 0 ? Theme.danger : Theme.mutedInk)
                Spacer()
                if runner.startedAt != nil {
                    Text("\(runner.done)/\(runner.included.count) · \(Format.duration(runner.totalTime))").foregroundStyle(Theme.mutedInk)
                        .monospacedDigit()
                }
            }
            .font(Theme.rounded(11.5, .medium))
        }
    }

    @ViewBuilder private var detail: some View {
        if let item = runner.items.first(where: { $0.id == runner.selected }) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(item.request.method.uppercased()).font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.method(item.request.method))
                    Text(item.request.name).font(Theme.rounded(14, .semibold)).lineLimit(1)
                    Spacer()
                    TextAction(title: "Open in Ping") {
                        state.selection = item.request.fileURL
                    }
                }
                .padding(.horizontal, 16).padding(.top, 36).frame(height: 70)
                .background(TitleBarArea())
                PaneHeader {
                    UnderlineTabs(selection: $tab, options: [
                        ("Response", "Response", 0),
                        ("Tests", item.report.map { $0.tests.isEmpty ? "Tests" : "Tests \($0.passed)/\($0.tests.count)" } ?? "Tests", 0),
                        ("Console", "Console", (item.report?.logs.count ?? 0) + (item.report?.errors.count ?? 0)),
                    ])
                } trailing: {
                    if let r = item.response, r.error == nil {
                        Text("\(r.status) \(r.statusText) · \(Format.duration(r.duration)) · \(Format.size(r.body.count))")
                            .font(Theme.rounded(12, .medium)).foregroundStyle(Theme.status(r.status)).monospacedDigit()
                    }
                }
                switch tab {
                case "Tests": TestsResultView(report: item.report)
                case "Console": ConsoleView(report: item.report)
                default:
                    if let r = item.response {
                        if let err = r.error { EmptyState(symbol: "exclamationmark.octagon.fill", title: "Request failed", message: err) }
                        else if let doc = item.doc { ResponseBody(response: r, doc: doc).id(item.id) }
                    } else {
                        EmptyState(symbol: "hourglass", title: item.status == .running ? "Running…" : "Not run yet")
                    }
                }
            }
        } else {
            EmptyState(symbol: "list.bullet.rectangle", title: "Pick a request", message: "Results show up here as the run goes.")
        }
    }
}

private struct RunnerRow: View {
    @Bindable var item: RunnerState.Item
    let selected: Bool
    let locked: Bool
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            CheckBox(isOn: $item.include).disabled(locked)
            statusIcon.frame(width: 16)
            Text(item.request.method.uppercased() == "DELETE" ? "DEL" : item.request.method.uppercased())
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.method(item.request.method))
                .frame(width: 38, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.request.name).font(Theme.rounded(12.5)).lineLimit(1)
                Text(item.relPath).font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if let r = item.response {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(r.error == nil ? "\(r.status)" : "ERR").font(Theme.rounded(11.5, .semibold))
                        .foregroundStyle(r.error == nil ? Theme.status(r.status) : Theme.danger)
                    if let rep = item.report, !rep.tests.isEmpty {
                        Text("\(rep.passed)/\(rep.tests.count) tests").font(Theme.rounded(10)).foregroundStyle(rep.failed > 0 ? Theme.danger : Theme.mutedInk)
                    } else {
                        Text(Format.duration(r.duration)).font(Theme.rounded(10)).foregroundStyle(Theme.mutedInk)
                    }
                }
                .monospacedDigit()
            }
        }
        .opacity(item.include ? 1 : 0.5)
        .padding(.horizontal, 10).frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Theme.track : hovering ? Theme.card : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    @ViewBuilder private var statusIcon: some View {
        switch item.status {
        case .pending: Image(systemName: "circle").foregroundStyle(Theme.mutedInk.opacity(0.5))
        case .running: ProgressView().controlSize(.mini)
        case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.danger)
        case .error: Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(Theme.danger)
        case .skipped: Image(systemName: "forward.circle").foregroundStyle(Theme.mutedInk)
        }
    }
}
