import AppKit
import SwiftUI

/// Ping's mark: a minimal ping-pong paddle and ball. Geometry in a unit square, SwiftUI coordinates (y down).
enum PingMark {
    static let blade = CGPoint(x: 0.42, y: 0.46), bladeR: CGFloat = 0.255
    static let handleLength: CGFloat = 0.27, handleWidth: CGFloat = 0.115
    static let ball = CGPoint(x: 0.765, y: 0.215), ballR: CGFloat = 0.085

    private static func frame(_ r: CGRect) -> (CGPoint, CGFloat) {
        let s = min(r.width, r.height)
        return (CGPoint(x: r.midX - s / 2, y: r.midY - s / 2), s)
    }

    /// Blade + handle (one silhouette; fill normally).
    static func paddle(in r: CGRect) -> Path {
        let (o, s) = frame(r)
        let c = CGPoint(x: o.x + blade.x * s, y: o.y + blade.y * s)
        var p = Path(ellipseIn: CGRect(x: c.x - bladeR * s, y: c.y - bladeR * s, width: bladeR * 2 * s, height: bladeR * 2 * s))
        // Handle points down-left at 45° from the blade's edge.
        let w = handleWidth * s, len = handleLength * s
        let handle = Path(roundedRect: CGRect(x: -w / 2, y: bladeR * s * 0.82, width: w, height: len),
                          cornerSize: CGSize(width: w / 2, height: w / 2))
        p.addPath(handle, transform: CGAffineTransform(translationX: c.x, y: c.y).rotated(by: .pi / 4))
        return p
    }

    static func ball(in r: CGRect) -> Path {
        let (o, s) = frame(r)
        let c = CGPoint(x: o.x + ball.x * s, y: o.y + ball.y * s)
        return Path(ellipseIn: CGRect(x: c.x - ballR * s, y: c.y - ballR * s, width: ballR * 2 * s, height: ballR * 2 * s))
    }

    static func ballCenter(in r: CGRect) -> CGPoint {
        let (o, s) = frame(r)
        return CGPoint(x: o.x + ball.x * s, y: o.y + ball.y * s)
    }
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
                RoundedRectangle(cornerRadius: size * 0.23, style: .continuous).fill(Color(nsColor: NSColor(srgbRed: 0.12, green: 0.37, blue: 0.68, alpha: 1)))
                Canvas { ctx, sz in
                    let r = CGRect(origin: .zero, size: sz)
                    ctx.fill(PingMark.paddle(in: r), with: .color(Theme.flame))
                    ctx.fill(PingMark.ball(in: r), with: .color(.white))
                }
                .padding(size * 0.12)
            }
            .frame(width: size, height: size)
        }
    }
}

/// Menu bar icon as a template image (macOS tints it for light / dark menu bars):
/// a solid paddle with an air gap where the ball comes off it.
enum MenuBarLogo {
    enum Mode { case idle, sending, failed }

    static func image(_ mode: Mode) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.setFillColor(NSColor.black.cgColor)
            cg.setStrokeColor(NSColor.black.cgColor)
            // blade
            cg.fillEllipse(in: CGRect(x: 3.4, y: 4.6, width: 9.6, height: 9.6))
            // handle, down-left at 45°
            cg.saveGState()
            cg.translateBy(x: 8.2, y: 9.4); cg.rotate(by: .pi / 4)
            cg.addPath(CGPath(roundedRect: CGRect(x: -1.1, y: 4.2, width: 2.2, height: 5.2), cornerWidth: 1.1, cornerHeight: 1.1, transform: nil))
            cg.fillPath()
            cg.restoreGState()
            // air gap around the ball
            cg.setBlendMode(.clear)
            cg.fillEllipse(in: CGRect(x: 10.6, y: 2.0, width: 6.4, height: 6.4))
            cg.setBlendMode(.normal)
            let ball = CGRect(x: 12.0, y: 3.4, width: 3.6, height: 3.6)
            switch mode {
            case .idle: cg.fillEllipse(in: ball)
            case .sending: break // ball in flight
            case .failed: cg.setLineWidth(1.1); cg.strokeEllipse(in: ball.insetBy(dx: 0.4, dy: 0.4))
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}
