import SwiftUI

/// Sheet for a collection's or folder's shared Headers / Auth / Variables / Scripts.
struct ScopeSettingsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Bindable var doc: ScopeDocument
    let collection: PingCollection
    @ViewState private var tab = "Headers"
    @ViewState private var scriptPhase = "pre"

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: doc.isCollection ? "shippingbox" : "folder").foregroundStyle(Theme.mutedInk)
                TextField("Name", text: $doc.name).textFieldStyle(.plain).font(Theme.rounded(15, .semibold))
                Text(doc.url.lastPathComponent).font(Theme.mono(11)).foregroundStyle(Theme.mutedInk)
                Spacer()
                TextAction(title: "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button { save() } label: {
                    Text("Save").font(Theme.rounded(12.5, .semibold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 14).frame(height: 28)
                        .background(Capsule().fill(doc.isDirty ? Theme.flame : Theme.mutedInk.opacity(0.4)))
                }
                .buttonStyle(.plain).pointer()
                .keyboardShortcut("s")
                .disabled(!doc.isDirty)
            }
            .padding(.horizontal, 18).frame(height: 52)

            PaneHeader {
                UnderlineTabs(selection: $tab, options: [
                    ("Headers", "Headers", doc.headers.filter(\.enabled).count),
                    ("Auth", "Auth", 0),
                    ("Vars", "Variables", doc.vars.filter(\.enabled).count),
                    ("Script", "Script", [doc.scripts.pre, doc.scripts.post].filter { !$0.isEmpty }.count),
                    ("Tests", "Tests", doc.scripts.tests.isEmpty ? 0 : 1),
                ])
            } trailing: {
                Text(doc.isCollection ? "Applies to every request in the collection" : "Applies to every request in this folder")
                    .font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
            }

            Group {
                switch tab {
                case "Headers": KVTable(rows: $doc.headers, addTitle: "Add Header")
                case "Vars": KVTable(rows: $doc.vars, keyPlaceholder: "Variable", addTitle: "Add Variable")
                case "Auth": authEditor
                case "Script":
                    VStack(spacing: 0) {
                        HStack {
                            SegmentTabs(selection: $scriptPhase, options: [("pre", "Pre Request", 0), ("post", "Post Response", 0)]).fixedSize()
                            Spacer()
                        }
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        if scriptPhase == "pre" {
                            CodeCard(text: $doc.scripts.pre, placeholder: "// runs before every request here", language: .javascript, codeAssist: true)
                        } else {
                            CodeCard(text: $doc.scripts.post, placeholder: "// runs after every response here", language: .javascript, codeAssist: true)
                        }
                    }
                default:
                    CodeCard(text: $doc.scripts.tests, placeholder: "test(\"ok\", () => expect(response.status).toBe(200));",
                             language: .javascript, codeAssist: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 760, height: 520)
        .background(Theme.canvas)
        .foregroundStyle(Theme.ink)
    }

    private var authEditor: some View {
        VStack(alignment: .leading, spacing: 14) {
            SegmentTabs(selection: $doc.authMode, options: (doc.isCollection ? ["none", "bearer", "basic"] : ["inherit", "none", "bearer", "basic"])
                .map { ($0, AuthMode(rawValue: $0)?.label ?? $0, 0) })
                .fixedSize()
            switch doc.authMode {
            case "bearer":
                field("TOKEN") { VarField(text: $doc.bearerToken, placeholder: "{{token}}", fontSize: 12.5).frame(height: 22) }
            case "basic":
                field("USERNAME") { VarField(text: $doc.basicUser, placeholder: "username", fontSize: 12.5).frame(height: 22) }
                field("PASSWORD") { SecureField("password", text: $doc.basicPass).textFieldStyle(.plain).font(Theme.mono(12.5)) }
            case "inherit":
                Text("Uses the parent folder's or the collection's auth.").font(Theme.rounded(12.5)).foregroundStyle(Theme.mutedInk)
            default:
                Text("Requests here send no Authorization header unless they set their own.").font(Theme.rounded(12.5)).foregroundStyle(Theme.mutedInk)
            }
            Spacer()
        }
        .padding(16)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
            content()
                .padding(.horizontal, 10).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.field))
        }
    }

    private func save() {
        state.run {
            try doc.save()
            collection.reload()
            dismiss()
        }
    }
}
