import AppKit
import SwiftUI

// MARK: - Variable context

/// How `{{vars}}` resolve in the current request, and how to set one. Passed down through the environment.
struct VarContext {
    /// Changes whenever any variable that could affect highlighting changes.
    var version: Int
    var environmentName: String?
    var resolve: (String) -> (value: String, source: String)?
    var set: (_ name: String, _ value: String) -> Void
    /// Every variable name in scope, for `{{` completion.
    var names: () -> [String] = { [] }
}

private struct VarContextKey: EnvironmentKey {
    static let defaultValue: VarContext? = nil
}

extension EnvironmentValues {
    var varContext: VarContext? {
        get { self[VarContextKey.self] }
        set { self[VarContextKey.self] = newValue }
    }
}

// MARK: - Highlighting text view

/// NSTextView that colours syntax + `{{vars}}` (resolved / missing), shows a popover on hover to view or set them,
/// and, for code, auto-closes brackets/quotes, keeps indentation, and completes `{{` with variable names.
final class VarTextView: NSTextView {
    var varContext: VarContext?
    var language: SyntaxLanguage = .plain
    var singleLine = false
    /// Auto-pairs, smart indent, Tab = 2 spaces. On for editable code bodies.
    var codeAssist = false
    var placeholder: String?
    var onSubmit: (() -> Void)?
    var onFocusChange: ((Bool) -> Void)?

    private var popover: NSPopover?
    private var hoverToken: NSRange?
    private var hoverWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var trackingArea: NSTrackingArea?
    private var highlightGeneration = 0

    static let varRegex = try! NSRegularExpression(pattern: #"\{\{\s*([^{}]+?)\s*\}\}"#)
    static let pathParamRegex = try! NSRegularExpression(pattern: #"(?<=/):[A-Za-z_][A-Za-z0-9_-]*"#)

    /// Bodies larger than this are highlighted on a background queue.
    private static let asyncThreshold = 60_000
    /// Beyond this, only plain text (keeps multi-MB responses snappy).
    private static let highlightLimit = 8_000_000

    // MARK: Highlight

    func rehighlight() {
        guard let storage = textStorage else { return }
        let text = storage.string
        let length = storage.length
        let baseFont = font ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
        typingAttributes = [.font: baseFont, .foregroundColor: Palette.text]
        highlightGeneration += 1
        let generation = highlightGeneration
        let lang = language
        let ctx = varContext
        let single = singleLine

        let compute: () -> [SyntaxHighlighter.Run] = {
            guard length <= Self.highlightLimit else { return [] }
            var runs = SyntaxHighlighter.runs(for: text, language: lang)
            if single {
                let path = text.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
                for m in Self.pathParamRegex.matches(in: path, range: NSRange(location: 0, length: (path as NSString).length)) {
                    runs.append((m.range, Palette.pathParam))
                }
            }
            if length < 2_000_000 {
                let ns = text as NSString
                for m in Self.varRegex.matches(in: text, range: NSRange(location: 0, length: length)) {
                    let name = ns.substring(with: m.range(at: 1))
                    let color = ctx.map { $0.resolve(name) != nil ? Palette.varOK : Palette.varMissing } ?? Palette.varNeutral
                    runs.append((m.range, color))
                }
            }
            return runs
        }

        let apply: ([SyntaxHighlighter.Run]) -> Void = { [weak self] runs in
            guard let self, let storage = self.textStorage, generation == self.highlightGeneration, storage.length == length else { return }
            storage.beginEditing()
            storage.setAttributes([.font: baseFont, .foregroundColor: Palette.text], range: NSRange(location: 0, length: length))
            for r in runs where NSMaxRange(r.range) <= length {
                storage.addAttribute(.foregroundColor, value: r.color, range: r.range)
                if r.color === Palette.varOK || r.color === Palette.varMissing || r.color === Palette.varNeutral || r.color === Palette.pathParam {
                    storage.addAttribute(.backgroundColor, value: r.color.withAlphaComponent(0.13), range: r.range)
                }
            }
            storage.endEditing()
        }

        if length > Self.asyncThreshold && !isEditable {
            // Show plain text immediately, colour it when ready.
            storage.beginEditing()
            storage.setAttributes([.font: baseFont, .foregroundColor: Palette.text], range: NSRange(location: 0, length: length))
            storage.endEditing()
            DispatchQueue.global(qos: .userInitiated).async {
                let runs = compute()
                DispatchQueue.main.async { apply(runs) }
            }
        } else {
            apply(compute())
        }
    }

    // MARK: Code assist

    private static let pairs: [String: String] = ["{": "}", "[": "]", "\"": "\""]

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        guard codeAssist, let typed = insertString as? String, typed.count == 1, isEditable else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }
        let ns = string as NSString
        let sel = selectedRange()
        let next = sel.location < ns.length ? ns.substring(with: NSRange(location: sel.location, length: 1)) : ""
        // Typing a closer that's already there just steps over it.
        if sel.length == 0, ["}", "]", "\""].contains(typed), next == typed {
            setSelectedRange(NSRange(location: sel.location + 1, length: 0))
            return
        }
        if let close = Self.pairs[typed] {
            let prev = sel.location > 0 ? ns.substring(with: NSRange(location: sel.location - 1, length: 1)) : ""
            // Don't pair a quote right after a word character or backslash.
            let skipQuote = typed == "\"" && (prev.rangeOfCharacter(from: .alphanumerics) != nil || prev == "\\")
            if !skipQuote && (next.isEmpty || next.rangeOfCharacter(from: .whitespacesAndNewlines) != nil || [",", "}", "]", ":"].contains(next)) {
                let selected = ns.substring(with: sel)
                super.insertText(typed + selected + close, replacementRange: sel)
                setSelectedRange(NSRange(location: sel.location + 1, length: (selected as NSString).length))
                return
            }
        }
        super.insertText(insertString, replacementRange: replacementRange)
        if typed == "{", sel.location > 0, ns.substring(with: NSRange(location: sel.location - 1, length: 1)) == "{" {
            complete(nil) // `{{` → suggest variables
        }
    }

    override func insertNewline(_ sender: Any?) {
        guard codeAssist else { super.insertNewline(sender); return }
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let line = ns.substring(with: NSRange(location: lineRange.location, length: sel.location - lineRange.location))
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let prev = line.trimmingCharacters(in: .whitespaces).last
        let next = sel.location < ns.length ? ns.substring(with: NSRange(location: sel.location, length: 1)) : ""
        if prev == "{" || prev == "[" {
            let inner = "\n" + indent + "  "
            if next == "}" || next == "]" {
                insertText(inner + "\n" + indent, replacementRange: sel)
                setSelectedRange(NSRange(location: sel.location + (inner as NSString).length, length: 0))
            } else {
                insertText(inner, replacementRange: sel)
            }
        } else {
            insertText("\n" + indent, replacementRange: sel)
        }
    }

    override func insertTab(_ sender: Any?) {
        if codeAssist { insertText("  ", replacementRange: selectedRange()) } else { super.insertTab(sender) }
    }

    override func deleteBackward(_ sender: Any?) {
        if codeAssist {
            let ns = string as NSString
            let sel = selectedRange()
            if sel.length == 0, sel.location > 0, sel.location < ns.length {
                let pair = ns.substring(with: NSRange(location: sel.location - 1, length: 2))
                if ["{}", "[]", "\"\""].contains(pair) {
                    insertText("", replacementRange: NSRange(location: sel.location - 1, length: 2))
                    return
                }
            }
        }
        super.deleteBackward(sender)
    }

    /// Pasting JSON over an empty (or fully selected) body formats it.
    override func paste(_ sender: Any?) {
        let whole = string.isEmpty || selectedRange().length == (string as NSString).length
        if codeAssist, language == .json, whole, let s = NSPasteboard.general.string(forType: .string),
           let pretty = JSONFormatter.pretty(s) {
            insertText(pretty, replacementRange: NSRange(location: 0, length: (string as NSString).length))
            return
        }
        super.paste(sender)
    }

    // MARK: `{{` completion

    override var rangeForUserCompletion: NSRange {
        let ns = string as NSString
        let loc = selectedRange().location
        let head = ns.substring(to: loc) as NSString
        let open = head.range(of: "{{", options: .backwards)
        guard open.location != NSNotFound else { return super.rangeForUserCompletion }
        let between = head.substring(from: NSMaxRange(open))
        guard !between.contains("}"), !between.contains(" "), !between.contains("\n") else { return super.rangeForUserCompletion }
        return NSRange(location: NSMaxRange(open), length: loc - NSMaxRange(open))
    }

    override func completions(forPartialWordRange range: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        guard let names = varContext?.names() else { return super.completions(forPartialWordRange: range, indexOfSelectedItem: index) }
        let partial = (string as NSString).substring(with: range).lowercased()
        let hits = names.filter { partial.isEmpty || $0.lowercased().hasPrefix(partial) }
            + names.filter { !partial.isEmpty && !$0.lowercased().hasPrefix(partial) && $0.lowercased().contains(partial) }
        index.pointee = hits.isEmpty ? -1 : 0
        return hits
    }

    override func insertCompletion(_ word: String, forPartialWordRange range: NSRange, movement: Int, isFinal flag: Bool) {
        let ns = string as NSString
        let end = NSMaxRange(range)
        let closes = end + 1 < ns.length && ns.substring(with: NSRange(location: end, length: 2)) == "}}"
        super.insertCompletion(flag && !closes ? word + "}}" : word, forPartialWordRange: range, movement: movement, isFinal: flag)
    }

    // MARK: Placeholder & focus

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty, let placeholder {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? .systemFont(ofSize: 12),
                .foregroundColor: NSColor.placeholderTextColor,
            ]
            let origin = textContainerOrigin
            let pad = textContainer?.lineFragmentPadding ?? 0
            (placeholder as NSString).draw(at: NSPoint(x: origin.x + pad, y: origin.y), withAttributes: attrs)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocusChange?(false); if singleLine { setSelectedRange(NSRange(location: 0, length: 0)); scrollRangeToVisible(NSRange(location: 0, length: 0)) } }
        return ok
    }

    /// Single-line fields centre their one line vertically.
    override var textContainerOrigin: NSPoint {
        guard singleLine, let lm = layoutManager, let f = font else { return super.textContainerOrigin }
        let h = enclosingScrollView?.contentSize.height ?? bounds.height
        return NSPoint(x: 0, y: max(0, (h - lm.defaultLineHeight(for: f)) / 2))
    }

    // MARK: Links

    private func link(at event: NSEvent) -> URL? {
        guard !isEditable else { return nil }
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        return LinkDetector.link(at: index, in: string as NSString)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), let url = link(at: event) {
            AppState.shared.linkPreview = LinkPreview(url: url)
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        guard let url = link(at: event) else { return menu }
        let preview = NSMenuItem(title: "Preview Link", action: #selector(previewLink(_:)), keyEquivalent: "")
        preview.representedObject = url
        preview.target = self
        let open = NSMenuItem(title: "Open Link in Browser", action: #selector(openLink(_:)), keyEquivalent: "")
        open.representedObject = url
        open.target = self
        menu.insertItem(.separator(), at: 0)
        menu.insertItem(open, at: 0)
        menu.insertItem(preview, at: 0)
        return menu
    }

    @objc private func previewLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        AppState.shared.linkPreview = LinkPreview(url: url)
    }

    @objc private func openLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let token = tokenAt(convert(event.locationInWindow, from: nil))
        if token?.range == hoverToken { return }
        hoverWork?.cancel()
        hoverToken = token?.range
        if let token {
            closeWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.showPopover(name: token.name, range: token.range) }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (popover?.isShown == true ? 0.05 : 0.35), execute: work)
        } else {
            scheduleClose()
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoverWork?.cancel()
        hoverToken = nil
        scheduleClose()
    }

    private func tokenAt(_ point: NSPoint) -> (name: String, range: NSRange)? {
        guard let lm = layoutManager, let tc = textContainer, !string.isEmpty else { return nil }
        let origin = textContainerOrigin
        let p = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        var fraction: CGFloat = 0
        let glyph = lm.glyphIndex(for: p, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        let glyphRect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
        guard glyphRect.insetBy(dx: -1, dy: -2).contains(p) else { return nil }
        let index = lm.characterIndexForGlyph(at: glyph)
        let ns = string as NSString
        let window = NSRange(location: max(0, index - 200), length: min(ns.length - max(0, index - 200), 400))
        for m in Self.varRegex.matches(in: string, range: window) where NSLocationInRange(index, m.range) {
            return (ns.substring(with: m.range(at: 1)), m.range)
        }
        return nil
    }

    private func showPopover(name: String, range: NSRange) {
        guard let ctx = varContext, let lm = layoutManager, let tc = textContainer, window != nil else { return }
        var rect = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: tc)
        let origin = textContainerOrigin
        rect = rect.offsetBy(dx: origin.x, dy: origin.y)

        popover?.close()
        let p = NSPopover()
        p.behavior = .semitransient
        p.animates = true
        let view = VarPopover(name: name, context: ctx) { [weak p] in p?.close() }
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        p.contentViewController = host
        p.show(relativeTo: rect, of: self, preferredEdge: .maxY)
        popover = p
    }

    private func scheduleClose() {
        closeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let p = self.popover, p.isShown, self.hoverToken == nil else { return }
            // Keep it open while the pointer is over it or the user is typing in it.
            if let w = p.contentViewController?.view.window, w.isKeyWindow || w.frame.contains(NSEvent.mouseLocation) {
                self.scheduleClose()
                return
            }
            p.close()
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}

/// Syntax / variable colours for AppKit text views, resolved from the active theme.
enum Palette {
    private static func t(_ pick: @escaping (ThemeColors) -> UInt32) -> NSColor { ThemeManager.color(pick) }
    static let text = t(\.ink)
    static let varOK = t(\.success)
    static let varMissing = t(\.danger)
    static let varNeutral = t(\.info)
    static let pathParam = t(\.pathParam)
    static let jsonKey = t(\.key)
    static let jsonString = t(\.string)
    static let jsonNumber = t(\.number)
    static let jsonLiteral = t(\.literal)
    static let comment = t(\.comment)
    static let function = t(\.function)
}

// MARK: - Popover

private struct VarPopover: View {
    let name: String
    let context: VarContext
    let close: () -> Void
    @ViewState private var value = ""
    @ViewState private var didLoad = false

    private var resolved: (value: String, source: String)? { context.resolve(name) }
    private var target: String { context.environmentName ?? "this request" }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("{{\(name)}}")
                    .font(Theme.mono(12.5, .semibold))
                    .foregroundStyle(resolved != nil ? Theme.varOK : Theme.varMissing)
                Spacer()
                if let r = resolved {
                    Chip(text: r.source, symbol: "checkmark.circle.fill", tint: Theme.varOK)
                } else {
                    Chip(text: "Not defined", symbol: "questionmark.circle.fill", tint: Theme.varMissing)
                }
            }
            if let r = resolved {
                Text(r.value.isEmpty ? "(empty)" : r.value)
                    .font(Theme.mono(12))
                    .foregroundStyle(r.value.isEmpty ? Theme.mutedInk : Theme.ink)
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .card(radius: 8)
            }
            if name.hasPrefix("process.env.") {
                Text("Comes from the .env file in the collection folder.")
                    .font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(resolved == nil ? "ADD A VALUE" : "CHANGE VALUE")
                        .font(Theme.rounded(9.5, .bold)).foregroundStyle(Theme.mutedInk)
                    HStack(spacing: 8) {
                        TextField("value", text: $value)
                            .textFieldStyle(.plain)
                            .font(Theme.mono(12))
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .card(radius: 8)
                            .onSubmit(save)
                        PrimaryButton(title: resolved == nil ? "Add" : "Save", height: 28, action: save)
                    }
                    Text("Saved to \(context.environmentName.map { "the \($0) environment" } ?? "this request's vars")")
                        .font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk)
                }
            }
        }
        .padding(14)
        .frame(width: 300)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            value = resolved?.value ?? ""
        }
    }

    private func save() {
        context.set(name, value)
        close()
    }
}

// MARK: - Single-line field

/// A one-line text field with `{{var}}` highlighting and hover popovers.
struct VarField: NSViewRepresentable {
    @Binding var text: String
    var placeholder = ""
    var fontSize: CGFloat = 12
    var weight: NSFont.Weight = .regular
    var onSubmit: () -> Void = {}
    var onFocusChange: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = SingleLineScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.borderType = .noBorder

        let tv = VarTextView()
        tv.singleLine = true
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.font = .monospacedSystemFont(ofSize: fontSize, weight: weight)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.insertionPointColor = NSColor(Theme.flame)
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.heightTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.maximumNumberOfLines = 1
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = false
        tv.placeholder = placeholder
        tv.onSubmit = { context.coordinator.parent.onSubmit() }
        tv.onFocusChange = { f in context.coordinator.parent.onFocusChange(f) }
        tv.varContext = context.environment.varContext
        tv.string = text
        scroll.documentView = tv
        tv.rehighlight()
        context.coordinator.lastVersion = context.environment.varContext?.version
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? VarTextView else { return }
        let ctx = context.environment.varContext
        tv.varContext = ctx
        tv.placeholder = placeholder
        var needs = false
        if tv.string != text { tv.string = text; needs = true }
        if ctx?.version != context.coordinator.lastVersion { context.coordinator.lastVersion = ctx?.version; needs = true }
        if needs { tv.rehighlight(); tv.needsDisplay = true }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: VarField
        var lastVersion: Int?
        init(_ p: VarField) { parent = p }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? VarTextView else { return }
            parent.text = tv.string
            tv.rehighlight()
        }

        func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
            switch sel {
            case #selector(NSResponder.insertNewline(_:)):
                (tv as? VarTextView)?.onSubmit?(); return true
            case #selector(NSResponder.insertTab(_:)):
                tv.window?.selectNextKeyView(nil); return true
            case #selector(NSResponder.insertBacktab(_:)):
                tv.window?.selectPreviousKeyView(nil); return true
            default:
                return false
            }
        }

        /// Pasting multi-line text into a one-line field flattens it.
        func textView(_ tv: NSTextView, shouldChangeTextIn range: NSRange, replacementString s: String?) -> Bool {
            guard let s, s.contains(where: \.isNewline) else { return true }
            tv.insertText(s.components(separatedBy: .newlines).joined(), replacementRange: range)
            return false
        }
    }
}

/// Keeps the single-line text view exactly as tall as the field.
private final class SingleLineScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let tv = documentView as? NSTextView else { return }
        let h = contentSize.height
        tv.minSize = NSSize(width: contentSize.width, height: h)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: h)
        if tv.frame.height != h || tv.frame.width < contentSize.width {
            tv.setFrameSize(NSSize(width: max(tv.frame.width, contentSize.width), height: h))
        }
    }
}
