import AppKit
import SwiftUI

enum Format {
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .short; return f
    }()
    static func relative(_ d: Date) -> String {
        Date().timeIntervalSince(d) < 5 ? "just now" : relativeFormatter.localizedString(for: d, relativeTo: Date())
    }
    static func duration(_ t: TimeInterval) -> String {
        t < 1 ? "\(Int(t * 1000)) ms" : String(format: "%.2f s", t)
    }
    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// Multi-line code editor: monospaced, no smart quotes, JSON + `{{var}}` highlighting with hover popovers.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    var editable = true
    var language: SyntaxLanguage = .json
    var codeAssist = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder

        let tv = VarTextView()
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.drawsBackground = false
        tv.insertionPointColor = NSColor(Theme.flame)
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isEditable = editable
        tv.language = language
        tv.codeAssist = codeAssist && editable
        tv.layoutManager?.allowsNonContiguousLayout = true
        tv.varContext = editable ? context.environment.varContext : nil
        tv.string = text
        scroll.documentView = tv
        tv.rehighlight()
        context.coordinator.lastVersion = context.environment.varContext?.version
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? VarTextView else { return }
        tv.isEditable = editable
        let ctx = editable ? context.environment.varContext : nil
        tv.varContext = ctx
        var needs = false
        if tv.string != text {
            let sel = tv.selectedRanges
            tv.string = text
            if editable { tv.selectedRanges = sel.filter { $0.rangeValue.upperBound <= (text as NSString).length } }
            needs = true
        }
        if ctx?.version != context.coordinator.lastVersion { context.coordinator.lastVersion = ctx?.version; needs = true }
        if needs { tv.rehighlight() }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        var lastVersion: Int?
        init(_ p: CodeEditor) { parent = p }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? VarTextView else { return }
            parent.text = tv.string
            tv.rehighlight()
        }
    }
}

/// A code editor framed as a card, with an optional placeholder.
struct CodeCard: View {
    @Binding var text: String
    var editable = true
    var placeholder: String? = nil
    var language: SyntaxLanguage = .json
    var codeAssist = false

    var body: some View {
        CodeEditor(text: $text, editable: editable, language: language, codeAssist: codeAssist)
            .overlay(alignment: .topLeading) {
                if text.isEmpty, let placeholder {
                    Text(placeholder).font(Theme.mono(12)).foregroundStyle(Theme.mutedInk.opacity(0.6))
                        .padding(.leading, 15).padding(.top, 10).allowsHitTesting(false)
                }
            }

    }
}

/// Editable name / value rows, like Bruno's params & headers grids.
struct KVTable: View {
    @Binding var rows: [KV]
    var keyPlaceholder = "Name"
    var valuePlaceholder = "Value"
    var secretKeys: Set<String> = []
    var addTitle = "Add"
    /// Set false when embedding in an outer ScrollView.
    var scrolls = true
    var onChange: () -> Void = {}

    var body: some View {
        if scrolls {
            ScrollView { content }.scrollIndicators(.automatic).onChange(of: rows) { onChange() }
        } else {
            content.onChange(of: rows) { onChange() }
        }
    }

    private var content: some View {
            VStack(spacing: 0) {
                if !rows.isEmpty {
                    HStack(spacing: 10) {
                        Color.clear.frame(width: 16)
                        Text(keyPlaceholder.uppercased()).frame(maxWidth: .infinity, alignment: .leading)
                        Text(valuePlaceholder.uppercased()).frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(width: 22)
                    }
                    .font(Theme.rounded(10, .bold))
                    .foregroundStyle(Theme.mutedInk.opacity(0.8))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                }
                ForEach($rows) { $row in
                    KVRow(row: $row, keyPlaceholder: keyPlaceholder, valuePlaceholder: valuePlaceholder,
                          secret: secretKeys.contains(row.key)) {
                        withAnimation(.snappy) { rows.removeAll { $0.id == row.id } }
                    }
                    .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .trailing).combined(with: .opacity)))
                }
                HStack {
                    Button { withAnimation(.snappy) { rows.append(KV()) } } label: {
                        Label(addTitle, systemImage: "plus").font(Theme.rounded(12)).foregroundStyle(Theme.mutedInk)
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.plain)
                    .pointer()
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }
            .padding(.vertical, 12)
    }
}

private struct KVRow: View {
    @Binding var row: KV
    let keyPlaceholder: String
    let valuePlaceholder: String
    let secret: Bool
    let delete: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            CheckBox(isOn: $row.enabled)
            TextField(keyPlaceholder, text: $row.key)
                .textFieldStyle(.plain)
                .font(Theme.mono(12, .medium))
                .frame(maxWidth: .infinity)
            Rectangle().fill(Theme.faint).frame(width: 1, height: 16)
            Group {
                if secret {
                    SecureField(valuePlaceholder, text: $row.value).textFieldStyle(.plain).font(Theme.mono(12))
                } else {
                    VarField(text: $row.value, placeholder: valuePlaceholder).frame(height: 22)
                }
            }
            .frame(maxWidth: .infinity)
            Button(action: delete) {
                Image(systemName: Icons.delete)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovering ? Theme.danger : Theme.mutedInk.opacity(0.3))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .pointer()
            .help("Remove")
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.card : .clear).padding(.horizontal, 8))
        .opacity(row.enabled ? 1 : 0.55)
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hovering = h } }
    }
}
