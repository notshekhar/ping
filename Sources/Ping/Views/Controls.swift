import AppKit
import SwiftUI

/// Shrinks a little while pressed; used by every custom button.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// A small round icon button.
struct IconButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 26
    var tint: Color = Theme.ink
    /// No hover circle — just the glyph brightening (for dense rows).
    var plain = false
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: size * (plain ? 0.52 : 0.5), weight: .medium))
                .foregroundStyle(hovering ? AnyShapeStyle(tint) : AnyShapeStyle(Theme.mutedInk))
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering && !plain ? Theme.track : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .pointer()
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hovering = h } }
        .help(help)
    }
}

/// A tinted capsule with an icon, for secondary actions.
struct PillButton: View {
    let title: String
    var symbol: String? = nil
    var tint: Color = Theme.ink
    /// Smaller, for dense bars (e.g. the JSON path bar).
    var compact = false
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? 4 : 5) {
                if let symbol { Image(systemName: symbol).symbolRenderingMode(.hierarchical).font(.system(size: compact ? 10 : 11.5, weight: .semibold)) }
                Text(title).font(Theme.rounded(compact ? 11 : 12, compact ? .semibold : .bold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, compact ? 9 : 11)
            .frame(height: compact ? 22 : 26)
            .background(Capsule().fill(tint.opacity(hovering ? 0.14 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .pointer()
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hovering = h } }
    }
}

/// The big gradient call-to-action.
struct PrimaryButton: View {
    let title: String
    var symbol: String? = nil
    var height: CGFloat = 32
    var muted = false
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: height * 0.36, weight: .bold)) }
                Text(title).font(Theme.rounded(height * 0.42, .bold))
            }
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, height * 0.5)
            .frame(height: height)
            .background(
                Capsule().fill(muted ? AnyShapeStyle(Color.secondary.opacity(0.5)) : AnyShapeStyle(Theme.flame))
                    .brightness(hovering ? 0.05 : 0)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .pointer()
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hovering = h } }
    }
}

/// Sip-style segmented control with a sliding gradient pill.
struct SegmentTabs<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String, Int)]
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { option, title, count in
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = option }
                } label: {
                    HStack(spacing: 5) {
                        Text(title).lineLimit(1).fixedSize()
                        if count > 0 {
                            Text("\(count)")
                                .font(Theme.rounded(10, .bold))
                                .padding(.horizontal, 5)
                                .frame(minWidth: 16, minHeight: 15)
                                .background(Capsule().fill(Theme.track))
                        }
                    }
                    .font(Theme.rounded(12, .semibold))
                    .foregroundStyle(selection == option ? Theme.ink : Theme.mutedInk)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background {
                        if selection == option {
                            Capsule().fill(Theme.segment)
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .pointer()
            }
        }
        .padding(3)
        .background(Capsule().fill(Theme.field))
    }
}

/// A rounded checkbox in Ping's colours.
struct CheckBox: View {
    @Binding var isOn: Bool
    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.15)) { isOn.toggle() }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isOn ? AnyShapeStyle(Theme.ink.opacity(0.85)) : AnyShapeStyle(Color.clear))
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(isOn ? Color.clear : Theme.mutedInk.opacity(0.45), lineWidth: 1.2)
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.canvas)
                }
            }
            .frame(width: 16, height: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .pointer()
    }
}

/// `GET` / `POST`… as a small coloured tag.
struct MethodBadge: View {
    let method: String
    var compact = false

    var body: some View {
        let m = method.uppercased()
        Text(m == "DELETE" ? "DEL" : m == "OPTIONS" ? "OPT" : m == "GRAPHQL" ? "GQL" : m)
            .font(.system(size: compact ? 9.5 : 10.5, weight: .heavy, design: .rounded))
            .foregroundStyle(Theme.method(method))
            .padding(.horizontal, compact ? 0 : 6)
            .frame(height: compact ? nil : 18)
            .background {
                if !compact { Capsule().fill(Theme.method(method).opacity(0.14)) }
            }
    }
}

/// A search box styled as a soft capsule.
struct SearchField: View {
    @Binding var text: String
    var prompt = "Search"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.mutedInk)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(Theme.rounded(12.5))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.mutedInk.opacity(0.6))
                }
                .buttonStyle(.plain)
                .pointer()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .card(radius: 9)
    }
}

/// A small label chip: `200 OK`, `128 ms`, `2.1 KB`.
struct Chip: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = Theme.mutedInk

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).symbolRenderingMode(.hierarchical).font(.system(size: 10.5, weight: .semibold)) }
            Text(text).font(Theme.rounded(11.5, .semibold)).monospacedDigit()
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(tint.opacity(0.12)))
    }
}

/// A quiet centred message with an icon.
struct EmptyState: View {
    let symbol: String
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(Theme.track).frame(width: 54, height: 54)
                Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.mutedInk)
                    .symbolRenderingMode(.monochrome)
            }
            Text(title).font(Theme.rounded(14, .semibold))
            if let message {
                Text(message).font(Theme.rounded(12)).foregroundStyle(Theme.mutedInk).multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Moves the traffic lights down so they sit centred in a title bar of the given height.
struct TrafficLightsCentered: NSViewRepresentable {
    let height: CGFloat
    func makeNSView(context: Context) -> NSView { V(height: height) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class V: NSView {
        let height: CGFloat
        private var observers: [NSObjectProtocol] = []

        init(height: CGFloat) { self.height = height; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                                              NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in self?.position() }
            }
            DispatchQueue.main.async { self.position() }
        }

        private func position() {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(kind), let bar = button.superview else { continue }
                let top = ((height - button.frame.height) / 2).rounded()
                let y = bar.isFlipped ? top : bar.bounds.height - top - button.frame.height
                if button.frame.origin.y != y { button.setFrameOrigin(NSPoint(x: button.frame.origin.x, y: max(0, y))) }
            }
        }
    }
}

/// Put behind custom title-bar content: dragging moves the window and double-clicking zooms or
/// minimises it, following System Settings › Desktop & Dock › "Double-click a window's title bar to".
/// Hands the drag to the window server, so it is smooth and gets tiling and snapping.
struct TitleBarArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { TitleBarView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class TitleBarView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                let action = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleActionOnDoubleClick"] as? String
                switch action {
                case "Minimize": window.miniaturize(nil)
                case "None": break
                default: window.zoom(nil)
                }
                return
            }
            window.performDrag(with: event)
        }
    }
}

/// The URL bar's Send: solid accent, label + shortcut hint. Turns into a neutral Stop while sending.
struct SendButton: View {
    let sending: Bool
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if sending {
                    Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold))
                    Text("Stop").font(Theme.rounded(13, .bold))
                } else {
                    Text("Send").font(Theme.rounded(13, .bold))
                    Text("⌘↩").font(Theme.rounded(11, .semibold)).opacity(0.7)
                }
            }
            .foregroundStyle(sending ? Theme.ink : Theme.onAccent)
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(
                Capsule().fill(sending ? AnyShapeStyle(Theme.track) : AnyShapeStyle(Theme.flame))
                    .brightness(hovering && !sending ? 0.05 : 0)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .pointer()
        .onHover { hovering = $0 }
        .help(sending ? "Stop" : "Send (⌘↩)")
    }
}

/// A 1pt divider with a wider invisible grab area; drag to resize the neighbouring pane.
struct ResizeHandle: View {
    enum Axis { case horizontal, vertical }
    let axis: Axis
    /// Invisible until hovered (for splits between panes of the same colour).
    var subtle = false
    /// Called with the drag delta since the last change (points).
    let onDrag: (CGFloat) -> Void
    @ViewState private var active = false

    var body: some View {
        let horizontal = axis == .horizontal
        Rectangle()
            .fill(active ? Theme.ink.opacity(0.2) : (subtle ? Theme.faint : Theme.hairline))
            .frame(width: horizontal ? 1 : nil, height: horizontal ? nil : 1)
            .overlay {
                ResizeGrip(horizontal: horizontal, onDrag: onDrag, onActive: { active = $0 })
                    .frame(width: horizontal ? 9 : nil, height: horizontal ? nil : 9)
            }
            .zIndex(10)
    }
}

/// AppKit owns the resize cursor and the drag: a cursor-update tracking area keeps the
/// cursor steady over text views, and the drag keeps it even when the pointer outruns the strip.
private struct ResizeGrip: NSViewRepresentable {
    let horizontal: Bool
    let onDrag: (CGFloat) -> Void
    let onActive: (Bool) -> Void

    func makeNSView(context: Context) -> GripView { GripView() }
    func updateNSView(_ v: GripView, context: Context) {
        v.horizontal = horizontal; v.onDrag = onDrag; v.onActive = onActive
    }

    final class GripView: NSView {
        var horizontal = true
        var onDrag: (CGFloat) -> Void = { _ in }
        var onActive: (Bool) -> Void = { _ in }
        private var lastPoint: NSPoint?
        private var inside = false
        private var cursor: NSCursor { horizontal ? .resizeLeftRight : .resizeUpDown }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero,
                                           options: [.cursorUpdate, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self))
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }
        override func cursorUpdate(with event: NSEvent) { cursor.set() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseEntered(with event: NSEvent) { inside = true; cursor.set(); onActive(true) }
        override func mouseExited(with event: NSEvent) {
            inside = false
            if lastPoint == nil { onActive(false) }
        }
        override func mouseDown(with event: NSEvent) {
            lastPoint = NSEvent.mouseLocation
            cursor.set(); onActive(true)
        }
        override func mouseDragged(with event: NSEvent) {
            guard let last = lastPoint else { return }
            let p = NSEvent.mouseLocation
            // Screen y grows upward; SwiftUI's grows downward.
            let delta = horizontal ? p.x - last.x : last.y - p.y
            lastPoint = p
            cursor.set()
            if delta != 0 { onDrag(delta) }
        }
        override func mouseUp(with event: NSEvent) {
            lastPoint = nil
            window?.invalidateCursorRects(for: self)
            if inside { cursor.set() } else { NSCursor.arrow.set(); onActive(false) }
        }
    }
}

/// Text tabs with a sliding underline — the quiet tab style for panes (Params / Body / … and Response / Headers / …).
struct UnderlineTabs<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String, Int)]
    @Namespace private var line

    var body: some View {
        HStack(spacing: 18) {
            ForEach(options, id: \.0) { option, title, count in
                Button {
                    withAnimation(.snappy(duration: 0.22)) { selection = option }
                } label: {
                    HStack(spacing: 4) {
                        Text(title).lineLimit(1).fixedSize()
                        if count > 0 {
                            Text("\(count)").font(Theme.rounded(10.5, .medium)).foregroundStyle(Theme.mutedInk.opacity(0.85))
                        }
                    }
                    .font(Theme.rounded(12.5, selection == option ? .semibold : .regular))
                    .foregroundStyle(selection == option ? Theme.ink : Theme.mutedInk)
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .bottom) {
                        if selection == option {
                            Capsule().fill(Theme.ink).frame(height: 2).matchedGeometryEffect(id: "line", in: line)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointer()
            }
        }
    }
}

/// A pane header row: tabs on the left, extras on the right, hairline below. Same height everywhere.
struct PaneHeader<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal) { leading.frame(maxHeight: .infinity) }
                .scrollIndicators(.never)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .frame(height: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.faint).frame(height: 1) }
    }
}

/// A plain text button (toolbar style).
struct TextAction: View {
    let title: String
    var prominent = false
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.rounded(12.5, prominent ? .semibold : .regular))
                .foregroundStyle(prominent ? Theme.ink : Theme.mutedInk)
                .padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Theme.card : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointer()
        .onHover { hovering = $0 }
    }
}

// MARK: - Pointer cursor

private struct PointerCursor: ViewModifier {
    @ViewState private var inside = false

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(.link)
        } else {
            content.onHover { h in
                guard h != inside else { return }
                inside = h
                if h { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear { if inside { NSCursor.pop(); inside = false } }
        }
    }
}

extension View {
    /// Shows the pointing-hand cursor while hovering (for anything clickable).
    func pointer() -> some View { modifier(PointerCursor()) }
}
