import AppKit
import SwiftUI

/// Colours of the stand-in logo drawn when running unbundled (no app icon to show).
enum AppIconColors {
    static let tile = NSColor(srgbRed: 0x17 / 255, green: 0x17 / 255, blue: 0x19 / 255, alpha: 1)
    static let mark = NSColor(srgbRed: 0xEC / 255, green: 0xEC / 255, blue: 0xEE / 255, alpha: 1)
}

/// In-app logo: the app icon itself (falls back to the flat mark when running unbundled).
struct PingGlyph: View {
    var size: CGFloat = 18

    var body: some View {
        if Bundle.main.bundleURL.pathExtension == "app" {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: size * 1.24, height: size * 1.24) // icon art has a built-in margin
                .frame(width: size, height: size)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.23, style: .continuous).fill(Color(nsColor: AppIconColors.tile))
                Image(nsImage: MenuBarLogo.image(.idle, style: MenuIconSettings.shared.style))
                    .renderingMode(.template)
                    .resizable()
                    .foregroundStyle(Color(nsColor: AppIconColors.mark))
                    .padding(size * 0.2)
            }
            .frame(width: size, height: size)
        }
    }
}

/// Menu bar icon as a template image (macOS tints it for light / dark menu bars), in the chosen style.
/// State shows in the mark itself — solid idle, faded while sending, outlined after a failure.
enum MenuBarLogo {
    enum Mode { case idle, sending, failed }

    static func image(_ mode: Mode, style: MenuIconStyle) -> NSImage {
        let custom = MenuIconSettings.shared.customMask
        let img = NSImage(size: NSSize(width: MarkGrid.size, height: MarkGrid.size), flipped: true) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            if let mark = style.mark {
                drawVector(mark, mode, in: cg)
            } else if let custom {
                drawUpload(custom, mode, in: rect)
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    private static func drawVector(_ mark: any MenuMark.Type, _ mode: Mode, in cg: CGContext) {
        switch mode {
        case .idle:
            cg.addPath(mark.path()); cg.setFillColor(NSColor.black.cgColor); cg.fillPath()
        case .sending:
            cg.addPath(mark.path()); cg.setFillColor(NSColor.black.withAlphaComponent(0.4).cgColor); cg.fillPath()
        case .failed:
            cg.addPath(mark.silhouette()); cg.setStrokeColor(NSColor.black.cgColor); cg.setLineWidth(1.2); cg.strokePath()
        }
    }

    /// An uploaded mask can't be outlined, so a failure punches a small ring-and-dot badge into its corner.
    private static func drawUpload(_ mask: NSImage, _ mode: Mode, in rect: NSRect) {
        mask.draw(in: rect, from: .zero, operation: .sourceOver, fraction: mode == .sending ? 0.4 : 1, respectFlipped: true, hints: nil)
        guard mode == .failed, let cg = NSGraphicsContext.current?.cgContext else { return }
        let badge = CGRect(x: rect.maxX - 7, y: rect.maxY - 7, width: 7, height: 7)
        cg.setBlendMode(.clear); cg.fillEllipse(in: badge)
        cg.setBlendMode(.normal); cg.setFillColor(NSColor.black.cgColor); cg.fillEllipse(in: badge.insetBy(dx: 1.3, dy: 1.3))
    }
}
