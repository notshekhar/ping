import AppKit
import AVKit
import PDFKit
import SwiftUI

struct LinkPreview: Identifiable {
    let id = UUID()
    let url: URL
}

/// ⌘-click on a link in a response: fetches it and shows it the way its content type calls for.
struct LinkPreviewSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @ViewState private var phase: Phase = .loading
    @ViewState private var copied = false

    private static let maxBytes = 50 * 1024 * 1024
    private static let mediaExtensions: Set<String> = ["mp4", "mov", "m4v", "mp3", "m4a", "wav", "aac", "aiff", "caf"]

    enum Phase {
        case loading
        case media(AVPlayer, mime: String)
        case pdf(PDFDocument, size: Int)
        case response(HTTPResponse, ResponseDocument)
        case failed(String)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.hairline).frame(height: 1)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 640, idealWidth: 900, minHeight: 420, idealHeight: 640)
        .background(Theme.canvas)
        .foregroundStyle(Theme.ink)
        .task { await load() }
        .onDisappear { if case .media(let player, _) = phase { player.pause() } }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.mutedInk)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent.isEmpty ? (url.host ?? url.absoluteString) : url.lastPathComponent)
                    .font(Theme.rounded(13, .semibold)).lineLimit(1)
                Text(url.absoluteString).font(Theme.mono(10.5)).foregroundStyle(Theme.mutedInk)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if let detail { Text(detail).font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.mutedInk).lineLimit(1) }
            PillButton(title: copied ? "Copied" : "Copy URL", symbol: copied ? "checkmark.circle.fill" : Icons.link, compact: true) { copyURL() }
            PillButton(title: "Open", symbol: Icons.open, compact: true) { NSWorkspace.shared.open(url) }
            IconButton(symbol: "xmark", help: "Close (esc)", size: 22) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            ProgressView().controlSize(.small)
        case .media(let player, _):
            VideoPlayer(player: player).onAppear { player.play() }
        case .pdf(let document, _):
            PDFPreview(document: document)
        case .response(let response, let doc):
            ResponseBody(response: response, doc: doc)
        case .failed(let message):
            EmptyState(symbol: "exclamationmark.triangle", title: "Couldn't load the link", message: message)
        }
    }

    private var symbol: String {
        switch phase {
        case .media(_, let mime): mime.hasPrefix("audio/") ? "waveform" : "play.rectangle"
        case .pdf: "doc.richtext"
        case .response(_, let doc): doc.format == .image ? "photo" : "doc.text"
        default: "link"
        }
    }

    private var detail: String? {
        switch phase {
        case .media(_, let mime): mime
        case .pdf(let d, let size): "PDF · \(d.pageCount) pages · \(Format.size(size))"
        case .response(let r, let doc):
            "\(r.status) · \(doc.format.label) · \(Format.size(r.body.count)) · \(Format.duration(r.duration))"
        default: nil
        }
    }

    private func copyURL() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        withAnimation(.snappy) { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(.snappy) { copied = false } }
    }

    private func load() async {
        if Self.mediaExtensions.contains(url.pathExtension.lowercased()) {
            phase = .media(AVPlayer(url: url), mime: url.pathExtension.lowercased())
            return
        }
        let started = Date()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 30)
        request.httpMethod = "GET"
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            let http = response as? HTTPURLResponse
            let mime = (response.mimeType ?? "").lowercased()
            if mime.hasPrefix("video/") || mime.hasPrefix("audio/") {
                bytes.task.cancel()
                phase = .media(AVPlayer(url: url), mime: mime)
                return
            }
            if response.expectedContentLength > Self.maxBytes {
                bytes.task.cancel()
                phase = .failed("It's \(Format.size(Int(response.expectedContentLength))), too big to preview. Open it in the browser instead.")
                return
            }
            var data = Data()
            if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
            for try await byte in bytes {
                data.append(byte)
                if data.count > Self.maxBytes {
                    bytes.task.cancel()
                    phase = .failed("It's over \(Format.size(Self.maxBytes)), too big to preview. Open it in the browser instead.")
                    return
                }
            }
            if mime == "application/pdf" || data.starts(with: Array("%PDF".utf8)), let document = PDFDocument(data: data) {
                phase = .pdf(document, size: data.count)
                return
            }
            var headers = (http?.allHeaderFields ?? [:]).map { ("\($0.key)", "\($0.value)") }
            if !headers.contains(where: { $0.0.lowercased() == "content-type" }), !mime.isEmpty { headers.append(("Content-Type", mime)) }
            let result = HTTPResponse(status: http?.statusCode ?? 0,
                                      statusText: HTTPURLResponse.localizedString(forStatusCode: http?.statusCode ?? 0),
                                      headers: headers, body: data, duration: Date().timeIntervalSince(started),
                                      url: response.url?.absoluteString ?? url.absoluteString)
            let doc = await Task.detached(priority: .userInitiated) { ResponseDocument(response: result) }.value
            phase = .response(result, doc)
        } catch is CancellationError {
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

private struct PDFPreview: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .clear
        view.document = document
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
