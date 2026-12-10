import AppKit
import SwiftUI

/// WebSocket / Socket.IO / UDP request: connect, compose and emit messages, watch the timeline.
struct SocketScreen: View {
    @Environment(AppState.self) private var state
    let collection: PingCollection
    @Bindable var request: PingRequest

    var body: some View {
        VStack(spacing: 0) {
            SocketURLBar(collection: collection, request: request)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            GeometryReader { geo in
                let w = geo.size.width
                let left = min(max(w * state.splitRatio, 360), w - 320)
                HStack(spacing: 0) {
                    SocketEditor(collection: collection, request: request).frame(width: left)
                    ResizeHandle(axis: .horizontal, subtle: true) { d in
                        state.splitRatio = min(max((left + d) / max(w, 1), 0.25), 0.75)
                    }
                    SocketTimeline(request: request).frame(maxWidth: .infinity)
                }
            }
        }
    }
}

// MARK: - URL bar

private struct SocketURLBar: View {
    @Environment(AppState.self) private var state
    let collection: PingCollection
    @Bindable var request: PingRequest
    @ViewState private var focused = false

    private var label: String { request.type == "udp" ? "UDP" : request.socketIO ? "SIO" : "WS" }

    var body: some View {
        let s = request.socket
        HStack(spacing: 0) {
            Menu {
                if request.type == "websocket" {
                    Button { request.socketIO = false } label: { Text((request.socketIO ? "   " : "✓ ") + "WebSocket") }
                    Button { request.socketIO = true } label: { Text((request.socketIO ? "✓ " : "   ") + "Socket.IO (v4)") }
                } else {
                    Text("UDP datagrams")
                }
            } label: {
                HStack(spacing: 5) {
                    Text(label).font(.system(size: 12.5, weight: .heavy, design: .rounded)).foregroundStyle(Theme.info)
                    if request.type == "websocket" {
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.mutedInk)
                    }
                }
                .frame(width: 70, height: 44)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().pointer()
            .help(request.type == "udp" ? "UDP" : "Plain WebSocket or Socket.IO")
            Rectangle().fill(Theme.faint).frame(width: 1, height: 22)
            VarField(text: $request.url,
                     placeholder: request.type == "udp" ? "udp://127.0.0.1:9000" : request.socketIO ? "https://api.example.com (namespace in the path)" : "wss://echo.websocket.org",
                     fontSize: 13, onSubmit: { state.toggleSocket(request, in: collection) }, onFocusChange: { focused = $0 })
                .frame(height: 30)
                .padding(.horizontal, 12)
            if let s {
                HStack(spacing: 5) {
                    Circle().fill(dot(s.state)).frame(width: 7, height: 7)
                    Text(stateText(s.state)).font(Theme.rounded(11.5, .medium)).foregroundStyle(Theme.mutedInk).lineLimit(1)
                }
                .padding(.trailing, 10)
            }
            CopyAsMenu(request: request).padding(.trailing, 6)
            Button { state.toggleSocket(request, in: collection) } label: {
                let active = s?.isActive == true
                Text(active ? "Disconnect" : "Connect")
                    .font(Theme.rounded(12.5, .semibold))
                    .foregroundStyle(active ? Theme.ink : Theme.onAccent)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(Capsule().fill(active ? Theme.fieldFocused : Theme.flame))
            }
            .buttonStyle(PressableStyle()).pointer()
            .padding(.trailing, 6)
            .help(s?.isActive == true ? "Disconnect" : "Connect (⌘↩)")
        }
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(focused ? Theme.fieldFocused : Theme.field))
    }

    private func dot(_ s: SocketSession.State) -> Color {
        switch s {
        case .open: Theme.success
        case .connecting: Theme.warn
        case .failed: Theme.danger
        case .closed: Theme.mutedInk.opacity(0.5)
        }
    }

    private func stateText(_ s: SocketSession.State) -> String {
        switch s {
        case .open: "Connected"
        case .connecting: "Connecting…"
        case .failed: "Failed"
        case .closed: "Closed"
        }
    }
}

// MARK: - Left: compose / saved / headers / auth / mock

private struct SocketEditor: View {
    @Environment(AppState.self) private var state
    let collection: PingCollection
    @Bindable var request: PingRequest
    @ViewState private var tab = "Message"

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader {
                UnderlineTabs(selection: $tab, options: tabs)
            } trailing: { EmptyView() }
            Group {
                switch tab {
                case "Saved": SavedMessages(collection: collection, request: request, onLoad: { tab = "Message" })
                case "Headers": KVTable(rows: $request.headers, addTitle: "Add Header")
                case "Auth": AuthEditor(request: request)
                case "Mock": SocketMockEditor(request: request, collection: collection)
                case "Vars": KVTable(rows: $request.vars, keyPlaceholder: "Variable", addTitle: "Add Variable")
                case "Docs": CodeCard(text: $request.docs, placeholder: "Notes about this socket (Markdown)…", language: .plain)
                default: Composer(collection: collection, request: request)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var tabs: [(String, String, Int)] {
        var t: [(String, String, Int)] = [("Message", "Message", 0), ("Saved", "Saved", request.messages.count)]
        if request.type == "websocket" {
            t += [("Headers", "Headers", request.headers.filter(\.enabled).count), ("Auth", "Auth", 0)]
        }
        t += [("Vars", "Vars", request.vars.filter(\.enabled).count),
              ("Mock", "Mock", request.socketMock.replies.count + request.socketMock.onConnect.count), ("Docs", "Docs", 0)]
        return t
    }
}

private struct TypeMenu: View {
    @Binding var type: String
    var body: some View {
        Menu {
            ForEach(["json", "text", "hex"], id: \.self) { t in Button(t.uppercased()) { type = t } }
        } label: {
            HStack(spacing: 4) {
                Text(type.uppercased()).font(Theme.rounded(11.5, .semibold))
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Theme.mutedInk)
            }
            .padding(.horizontal, 9).frame(height: 26)
            .background(Capsule().fill(Theme.field))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().pointer()
    }
}

private struct Composer: View {
    @Environment(AppState.self) private var state
    let collection: PingCollection
    @Bindable var request: PingRequest

    var body: some View {
        let open = request.socket?.isOpen == true
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TypeMenu(type: $request.socketDraft.type)
                if request.socketIO {
                    HStack(spacing: 5) {
                        Text("emit").font(Theme.mono(11.5)).foregroundStyle(Theme.mutedInk)
                        TextField("event", text: $request.socketDraft.event).textFieldStyle(.plain).font(Theme.mono(12.5, .semibold)).frame(width: 120)
                    }
                    .padding(.horizontal, 9).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.field))
                }
                Spacer()
                TextAction(title: "Save") {
                    var m = request.socketDraft
                    m.id = UUID(); m.node = nil
                    if m.name.isEmpty { m.name = m.event.isEmpty ? "Message \(request.messages.count + 1)" : m.event }
                    withAnimation(.snappy) { request.messages.append(m) }
                }
                .help("Keep this message in the request file")
                Button { state.sendSocketMessage(request.socketDraft, on: request, in: collection) } label: {
                    Label(request.socketIO ? "Emit" : "Send", systemImage: Icons.send)
                        .font(Theme.rounded(12.5, .semibold))
                        .foregroundStyle(open ? Theme.onAccent : Theme.mutedInk)
                        .padding(.horizontal, 14).frame(height: 28)
                        .background(Capsule().fill(open ? Theme.flame : Theme.field))
                }
                .buttonStyle(PressableStyle()).pointer()
                .disabled(!open)
                .help(open ? "Send (⌘↩)" : "Connect first")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            if request.socketDraft.type == "json" {
                JSONBodyEditor(text: $request.socketDraft.data)
            } else {
                CodeCard(text: $request.socketDraft.data,
                         placeholder: request.socketDraft.type == "hex" ? "48 65 6c 6c 6f" : "Hello {{name}}", language: .plain)
            }
        }
    }
}

private struct SavedMessages: View {
    @Environment(AppState.self) private var state
    let collection: PingCollection
    @Bindable var request: PingRequest
    let onLoad: () -> Void

    var body: some View {
        if request.messages.isEmpty {
            EmptyState(symbol: "tray.full", title: "No saved messages",
                       message: "Compose a message and click Save to keep it in the request file, ready to send with one click.")
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach($request.messages) { $m in
                        SavedRow(message: $m, open: request.socket?.isOpen == true, socketIO: request.socketIO,
                                 send: { state.sendSocketMessage(m, on: request, in: collection) },
                                 load: { request.socketDraft = m; onLoad() },
                                 delete: { withAnimation(.snappy) { request.messages.removeAll { $0.id == m.id } } })
                    }
                }
                .padding(8)
            }
        }
    }
}

private struct SavedRow: View {
    @Binding var message: SocketMessage
    let open: Bool
    let socketIO: Bool
    let send: () -> Void
    let load: () -> Void
    let delete: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    TextField("Name", text: $message.name).textFieldStyle(.plain).font(Theme.rounded(12.5, .semibold))
                    if socketIO, !message.event.isEmpty { Chip(text: message.event, tint: Theme.info) }
                    Text(message.type.uppercased()).font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
                }
                Text(message.data.replacingOccurrences(of: "\n", with: " ")).font(Theme.mono(11)).foregroundStyle(Theme.mutedInk)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            if hovering {
                IconButton(symbol: "square.and.pencil", help: "Edit in composer", size: 24, plain: true, action: load)
                IconButton(symbol: Icons.delete, help: "Delete", size: 24, plain: true, action: delete)
            }
            Button(action: send) {
                Image(systemName: Icons.send).font(.system(size: 11, weight: .bold))
                    .foregroundStyle(open ? Theme.onAccent : Theme.mutedInk)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(open ? Theme.flame : Theme.field))
            }
            .buttonStyle(PressableStyle()).pointer().disabled(!open)
            .help(open ? "Send" : "Connect first")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovering ? Theme.card : .clear))
        .onHover { hovering = $0 }
    }
}

private struct SocketMockEditor: View {
    @Environment(AppState.self) private var state
    @Bindable var request: PingRequest
    let collection: PingCollection

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(request.type == "udp"
                     ? "The mock server also listens for UDP on its port. Datagrams get the first matching reply below."
                     : "When the mock server runs, this socket is served at ws://127.0.0.1:<port>\(MockServer.pathDisplay(request.url)).")
                    .font(Theme.rounded(12)).foregroundStyle(Theme.mutedInk)
                HStack(spacing: 8) {
                    CheckBox(isOn: $request.socketMock.echo)
                    Text("Echo messages that no reply matches").font(Theme.rounded(12.5))
                }
                if request.type == "websocket" {
                    section("ON CONNECT", add: { request.socketMock.onConnect.append(SocketMessage(type: "json", data: "{\"type\": \"welcome\"}")) }) {
                        ForEach($request.socketMock.onConnect) { $m in
                            HStack(alignment: .top, spacing: 8) {
                                TypeMenu(type: $m.type)
                                TextField("{\"type\": \"welcome\"}", text: $m.data, axis: .vertical).textFieldStyle(.plain).font(Theme.mono(12)).lineLimit(1...6)
                                IconButton(symbol: Icons.delete, help: "Remove", size: 22, plain: true) {
                                    request.socketMock.onConnect.removeAll { $0.id == m.id }
                                }
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.field))
                        }
                    }
                }
                section("REPLIES", add: { request.socketMock.replies.append(SocketReply(match: "type=ping", reply: SocketMessage(type: "json", data: "{\"type\": \"pong\", \"at\": \"{{$isoTimestamp}}\"}"))) }) {
                    ForEach($request.socketMock.replies) { $r in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                CheckBox(isOn: $r.enabled)
                                Text("when").font(Theme.mono(11.5)).foregroundStyle(Theme.mutedInk)
                                TextField("type=ping · text · /regex/ · * (any)", text: $r.match).textFieldStyle(.plain).font(Theme.mono(12, .semibold))
                                Text("after").font(Theme.mono(11.5)).foregroundStyle(Theme.mutedInk)
                                TextField("0", value: $r.delayMs, format: .number.grouping(.never)).textFieldStyle(.plain).font(Theme.mono(12)).frame(width: 40)
                                Text("ms").font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                                IconButton(symbol: Icons.delete, help: "Remove", size: 22, plain: true) {
                                    request.socketMock.replies.removeAll { $0.id == r.id }
                                }
                            }
                            HStack(alignment: .top, spacing: 8) {
                                Text("reply").font(Theme.mono(11.5)).foregroundStyle(Theme.mutedInk).padding(.top, 5)
                                TypeMenu(type: $r.reply.type)
                                TextField("{\"type\": \"pong\"}", text: $r.reply.data, axis: .vertical).textFieldStyle(.plain).font(Theme.mono(12)).lineLimit(1...8)
                                    .padding(.top, 5)
                            }
                        }
                        .opacity(r.enabled ? 1 : 0.55)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.field))
                    }
                }
                Text("Replies can use {{message.field}} from the incoming JSON, {{message}} for the whole text, and {{$randomEmail}}-style fake data.")
                    .font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
            }
            .padding(16)
        }
    }

    private func section<Content: View>(_ title: String, add: @escaping () -> Void, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
                Spacer()
                PillButton(title: "Add", symbol: Icons.add) { withAnimation(.snappy) { add() } }
            }
            content()
        }
    }
}

// MARK: - Right: timeline

private struct SocketTimeline: View {
    @Bindable var request: PingRequest
    @ViewState private var selected: UUID?
    @ViewState private var filter = ""
    @ViewState private var follow = true

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader {
                Text("Timeline").font(Theme.rounded(12.5, .semibold))
            } trailing: {
                if let s = request.socket {
                    HStack(spacing: 10) {
                        Label("\(s.sentCount)", systemImage: "arrow.up").foregroundStyle(Theme.info)
                        Label("\(s.receivedCount)", systemImage: "arrow.down").foregroundStyle(Theme.success)
                    }
                    .font(Theme.rounded(11.5, .medium)).labelStyle(.titleAndIcon).monospacedDigit()
                    TextAction(title: "Clear") { s.frames.removeAll(); selected = nil }
                }
            }
            if let s = request.socket {
                content(s)
            } else {
                EmptyState(symbol: request.type == "udp" ? "dot.radiowaves.up.forward" : "bolt.horizontal.circle",
                           title: "Not connected",
                           message: "Press Connect (⌘↩). Then send messages from the left — everything sent and received shows up here.")
            }
        }
        .background(Theme.canvas)
    }

    private func shown(_ s: SocketSession) -> [SocketSession.Frame] {
        filter.isEmpty ? s.frames : s.frames.filter { $0.text.localizedCaseInsensitiveContains(filter) || ($0.event ?? "").localizedCaseInsensitiveContains(filter) }
    }

    private func content(_ s: SocketSession) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SearchField(text: $filter, prompt: "Filter messages").frame(maxWidth: 240)
                Spacer()
                HStack(spacing: 6) { CheckBox(isOn: $follow); Text("Follow").font(Theme.rounded(12)) }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            VSplitView {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(shown(s)) { f in
                                FrameRow(frame: f, selected: selected == f.id)
                                    .id(f.id)
                                    .onTapGesture { selected = f.id; follow = false }
                                    .pointer()
                            }
                        }
                        .padding(.horizontal, 6).padding(.bottom, 6)
                    }
                    .onChange(of: s.frames.count) {
                        if follow, let last = shown(s).last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                .frame(minHeight: 140, idealHeight: 300)
                detail(s).frame(minHeight: 100)
            }
        }
    }

    @ViewBuilder private func detail(_ s: SocketSession) -> some View {
        if let f = s.frames.first(where: { $0.id == selected }) ?? (follow ? s.frames.last(where: { $0.direction != .system }) : nil) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: f.direction == .sent ? "arrow.up" : "arrow.down").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(f.direction == .sent ? Theme.info : Theme.success)
                    Text(f.direction == .sent ? "Sent" : f.direction == .received ? "Received" : "Event").font(Theme.rounded(12, .semibold))
                    if let e = f.event { Chip(text: e, tint: Theme.info) }
                    Text(f.time.formatted(date: .omitted, time: .standard)).font(Theme.mono(11)).foregroundStyle(Theme.mutedInk)
                    Spacer()
                    Text(Format.size(f.size)).font(Theme.mono(11)).foregroundStyle(Theme.mutedInk)
                    IconButton(symbol: Icons.copy, help: "Copy", size: 22, plain: true) {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(f.text, forType: .string)
                    }
                }
                .padding(.horizontal, 14).frame(height: 34)
                .overlay(alignment: .top) { Rectangle().fill(Theme.faint).frame(height: 1) }
                let pretty = f.binary ? nil : JSONFormatter.pretty(f.text)
                CodeCard(text: .constant(pretty ?? f.text), editable: false, language: pretty == nil ? .plain : .json).id(f.id)
            }
        } else {
            Color.clear
        }
    }
}

private struct FrameRow: View {
    let frame: SocketSession.Frame
    let selected: Bool

    var body: some View {
        HStack(spacing: 9) {
            Group {
                switch frame.direction {
                case .sent: Image(systemName: "arrow.up").foregroundStyle(Theme.info)
                case .received: Image(systemName: "arrow.down").foregroundStyle(Theme.success)
                case .system: Image(systemName: "circle.fill").font(.system(size: 5)).foregroundStyle(Theme.mutedInk.opacity(0.6))
                }
            }
            .font(.system(size: 11, weight: .bold)).frame(width: 14)
            Text(String(format: "+%.2fs", frame.offset)).font(Theme.mono(11)).foregroundStyle(Theme.mutedInk).frame(width: 62, alignment: .leading)
            if let e = frame.event {
                Text(e).font(Theme.mono(11.5, .semibold)).foregroundStyle(Theme.info).lineLimit(1)
            }
            Text(frame.text.replacingOccurrences(of: "\n", with: " "))
                .font(frame.direction == .system ? Theme.rounded(11.5) : Theme.mono(11.5))
                .foregroundStyle(frame.direction == .system ? Theme.mutedInk : Theme.ink)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if frame.direction != .system {
                Text(Format.size(frame.size)).font(Theme.mono(10.5)).foregroundStyle(Theme.mutedInk.opacity(0.8))
            }
        }
        .padding(.horizontal, 8).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? Theme.cardStrong : .clear))
        .contentShape(Rectangle())
    }
}
