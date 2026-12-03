import SwiftUI

struct EnvironmentEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let collection: PingCollection
    @ViewState private var selected: URL?
    @ViewState private var newName = ""

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("ENVIRONMENTS").font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk).padding(.horizontal, 6)
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(collection.environments) { e in
                            EnvRow(env: e, active: collection.selectedEnvironmentName == e.name, selected: selected == e.fileURL) {
                                withAnimation(.snappy(duration: 0.15)) { selected = e.fileURL }
                            }
                        }
                    }
                }
                HStack(spacing: 6) {
                    TextField("New environment", text: $newName)
                        .textFieldStyle(.plain).font(Theme.rounded(12.5))
                        .padding(.horizontal, 10).frame(height: 28).card(radius: 8)
                        .onSubmit(create)
                    IconButton(symbol: "plus", help: "Create", action: create)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(14)
            .frame(width: 210)
            .background(Theme.sidebar)
            Rectangle().fill(Theme.hairline).frame(width: 1)
            Group {
                if let env = collection.environments.first(where: { $0.fileURL == selected }) {
                    EnvironmentDetail(env: env, collection: collection)
                } else {
                    EmptyState(symbol: Icons.environment, title: "No environment yet",
                               message: "Create one on the left. It's saved to environments/<name>.yml")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .topTrailing) {
            IconButton(symbol: "xmark", help: "Close") { dismiss() }.padding(10)
                .keyboardShortcut(.cancelAction)
        }
        .frame(width: 780, height: 500)
        .background(Theme.canvas)
        .onAppear { selected = (collection.selectedEnvironment ?? collection.environments.first)?.fileURL }
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        state.run {
            try collection.newEnvironment(named: name)
            selected = collection.selectedEnvironment?.fileURL
            newName = ""
        }
    }
}

private struct EnvRow: View {
    let env: PingEnvironment
    let active: Bool
    let selected: Bool
    let tap: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 8) {
                Circle().fill(active ? AnyShapeStyle(Theme.success) : AnyShapeStyle(Theme.mutedInk.opacity(0.3))).frame(width: 7, height: 7)
                Text(env.name).font(Theme.rounded(12.5, selected ? .semibold : .regular)).lineLimit(1)
                Spacer()
                Text("\(env.vars.count)").font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Theme.track : hovering ? Theme.card : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointer()
        .onHover { hovering = $0 }
    }
}

private struct EnvironmentDetail: View {
    @Environment(AppState.self) private var state
    @Bindable var env: PingEnvironment
    let collection: PingCollection
    @ViewState private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(env.name).font(Theme.rounded(18, .bold))
                    Text("environments/\(env.fileURL.lastPathComponent)").font(Theme.mono(10.5)).foregroundStyle(Theme.mutedInk)
                }
                Spacer()
                if collection.selectedEnvironmentName == env.name {
                    Chip(text: "Active", symbol: "checkmark.circle.fill", tint: Theme.success)
                } else {
                    PillButton(title: "Use", symbol: "checkmark.circle.fill", tint: Theme.mutedInk) { collection.selectedEnvironmentName = env.name }
                }
                PrimaryButton(title: saved ? "Saved" : "Save", symbol: saved ? "checkmark.circle.fill" : "square.and.arrow.down", height: 28) {
                    state.run { try env.save() }
                    withAnimation(.snappy) { saved = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(.snappy) { saved = false } }
                }
                .keyboardShortcut("s")
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.trailing, 30)
            KVTable(rows: $env.vars, keyPlaceholder: "Variable", secretKeys: env.secretKeys, addTitle: "Add Variable")
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.system(size: 10))
                Text("Secret values never touch disk. Ping keeps them in memory for this session.")
            }
            .font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
            .padding(.horizontal, 16).padding(.bottom, 14)
        }
    }
}
