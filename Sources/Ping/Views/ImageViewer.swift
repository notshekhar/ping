import AppKit
import Observation
import SwiftUI

/// An image that starts fitted to its pane; pinch, ⌘+ / ⌘− / ⌘0 or the controls zoom it.
struct ImageViewer: View {
    let data: Data
    @ViewState private var image: NSImage?
    @ViewState private var zoom = ImageZoom()

    var body: some View {
        Group {
            if let image {
                ZoomableImage(image: image, zoom: zoom)
                    .overlay(alignment: .bottom) { controls(image).padding(.bottom, 12) }
            } else {
                EmptyState(symbol: "photo", title: "Can't show this image", message: Format.size(data.count))
            }
        }
        .onAppear { if image == nil { decode() } }
        .onChange(of: data) { decode() }
    }

    private func decode() {
        image = NSImage(data: data)
        zoom.fit()
    }

    private func controls(_ image: NSImage) -> some View {
        HStack(spacing: 2) {
            IconButton(symbol: "minus.magnifyingglass", help: "Zoom out (⌘−)", size: 24) { zoom.zoom(by: 1 / 1.25) }
                .keyboardShortcut("-", modifiers: .command)
            Text("\(Int((zoom.magnification * 100).rounded()))%")
                .font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.mutedInk)
                .frame(minWidth: 44)
            IconButton(symbol: "plus.magnifyingglass", help: "Zoom in (⌘+)", size: 24) { zoom.zoom(by: 1.25) }
                .keyboardShortcut("=", modifiers: .command)
            Rectangle().fill(Theme.faint).frame(width: 1, height: 16).padding(.horizontal, 4)
            TextAction(title: "Fit", prominent: zoom.fitting) { zoom.fit() }
                .keyboardShortcut("0", modifiers: .command)
                .help("Fit to window (⌘0)")
            TextAction(title: "100%") { zoom.actualSize() }
                .help("Actual size")
            Text("\(Int(image.size.width)) × \(Int(image.size.height))")
                .font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk.opacity(0.8))
                .padding(.leading, 6).padding(.trailing, 4)
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(Capsule().fill(.regularMaterial))
        .overlay(Capsule().stroke(Theme.hairline))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
    }
}

@Observable
final class ImageZoom {
    var magnification: CGFloat = 1
    private(set) var fitting = true
    @ObservationIgnored weak var scroll: NSScrollView?

    static let minimum: CGFloat = 0.02
    static let maximum: CGFloat = 32

    func fit() {
        fitting = true
        applyFit()
    }

    func actualSize() {
        fitting = false
        set(1)
    }

    func zoom(by factor: CGFloat) {
        fitting = false
        set((scroll?.magnification ?? magnification) * factor)
    }

    func userMagnified() {
        fitting = false
        magnification = scroll?.magnification ?? magnification
    }

    func applyFit() {
        guard fitting, let scroll, let doc = scroll.documentView, doc.frame.width > 0, doc.frame.height > 0 else { return }
        let viewport = scroll.contentSize
        guard viewport.width > 0, viewport.height > 0 else { return }
        let target = min(viewport.width / doc.frame.width, viewport.height / doc.frame.height, 1)
        guard abs(scroll.magnification - target) > 0.0005 || abs(magnification - target) > 0.0005 else { return }
        set(target)
    }

    private func set(_ value: CGFloat) {
        let v = min(max(value, Self.minimum), Self.maximum)
        guard let scroll, let doc = scroll.documentView else { magnification = v; return }
        scroll.setMagnification(v, centeredAt: NSPoint(x: doc.bounds.midX, y: doc.bounds.midY))
        magnification = v
    }
}

private struct ZoomableImage: NSViewRepresentable {
    let image: NSImage
    let zoom: ImageZoom

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = FittingScrollView()
        scroll.contentView = CenteringClipView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.allowsMagnification = true
        scroll.minMagnification = ImageZoom.minimum
        scroll.maxMagnification = ImageZoom.maximum

        let view = NSImageView()
        view.imageScaling = .scaleAxesIndependently
        view.animates = true
        scroll.documentView = view
        scroll.zoom = zoom
        zoom.scroll = scroll
        show(image, in: view)

        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: NSScrollView.didEndLiveMagnifyNotification, object: scroll, queue: .main) { _ in zoom.userMagnified() }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSImageView, view.image !== image else { return }
        show(image, in: view)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var observer: NSObjectProtocol?
        deinit { observer.map(NotificationCenter.default.removeObserver) }
    }

    private func show(_ image: NSImage, in view: NSImageView) {
        view.image = image
        view.frame = NSRect(origin: .zero, size: Self.pixelSize(of: image))
        DispatchQueue.main.async { zoom.applyFit() }
    }

    private static func pixelSize(of image: NSImage) -> NSSize {
        let size = image.size
        return size.width > 0 && size.height > 0 ? size : NSSize(width: 1, height: 1)
    }
}

private final class FittingScrollView: NSScrollView {
    weak var zoom: ImageZoom?

    override func layout() {
        super.layout()
        zoom?.applyFit()
    }
}

private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return rect }
        if rect.width > doc.frame.width { rect.origin.x = (doc.frame.width - rect.width) / 2 }
        if rect.height > doc.frame.height { rect.origin.y = (doc.frame.height - rect.height) / 2 }
        return rect
    }
}
