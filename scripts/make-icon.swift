// Renders Ping's app icon into an .iconset: a ping-pong paddle and ball on a blue table (with its centre line).
// Apple's 1024 grid: 824pt body, 100pt margin, soft drop shadow.
import AppKit

func c(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

struct Palette { let table: NSColor; let line: NSColor; let rubber: NSColor; let edge: NSColor; let wood: NSColor; let woodDark: NSColor; let ball: NSColor; let ballShade: NSColor }

func icon(_ k: CGFloat, _ p: Palette) {
    let ctx = NSGraphicsContext.current!.cgContext
    let body = NSBezierPath(roundedRect: NSRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k), xRadius: 186 * k, yRadius: 186 * k)
    // tile + drop shadow
    NSGraphicsContext.current?.saveGraphicsState()
    let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.3); sh.shadowBlurRadius = 18 * k; sh.shadowOffset = NSSize(width: 0, height: -8 * k); sh.set()
    p.table.setFill(); body.fill()
    NSGraphicsContext.current?.restoreGraphicsState()
    NSGraphicsContext.current?.saveGraphicsState(); body.addClip()
    // table centre line (vertical) + subtle edge line
    p.line.setFill()
    NSRect(x: 500 * k, y: 100 * k, width: 24 * k, height: 824 * k).fill()

    // paddle, rotated: handle bottom-left, blade toward centre-right
    ctx.saveGState()
    ctx.translateBy(x: 470 * k, y: 470 * k)
    ctx.rotate(by: -.pi / 4.2)
    // soft shadow under the paddle
    ctx.setShadow(offset: CGSize(width: 10 * k, height: -14 * k), blur: 30 * k, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    // handle (wood) with flared neck
    let handle = CGMutablePath()
    handle.move(to: CGPoint(x: -46 * k, y: -150 * k))
    handle.addLine(to: CGPoint(x: 46 * k, y: -150 * k))
    handle.addLine(to: CGPoint(x: 52 * k, y: -390 * k))
    handle.addQuadCurve(to: CGPoint(x: -52 * k, y: -390 * k), control: CGPoint(x: 0, y: -440 * k))
    handle.closeSubpath()
    ctx.addPath(handle); ctx.setFillColor(p.wood.cgColor); ctx.fillPath()
    let neck = CGMutablePath()
    neck.move(to: CGPoint(x: -100 * k, y: -120 * k)); neck.addLine(to: CGPoint(x: 100 * k, y: -120 * k))
    neck.addLine(to: CGPoint(x: 52 * k, y: -200 * k)); neck.addLine(to: CGPoint(x: -52 * k, y: -200 * k)); neck.closeSubpath()
    ctx.addPath(neck); ctx.setFillColor(p.wood.cgColor); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    // grip band
    ctx.setFillColor(p.woodDark.cgColor)
    ctx.fill(CGRect(x: -50 * k, y: -250 * k, width: 100 * k, height: 18 * k))
    // blade: edge then rubber face
    ctx.setShadow(offset: CGSize(width: 12 * k, height: -16 * k), blur: 34 * k, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.setFillColor(p.edge.cgColor)
    ctx.fillEllipse(in: CGRect(x: -228 * k, y: -150 * k, width: 456 * k, height: 480 * k))
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.setFillColor(p.rubber.cgColor)
    ctx.fillEllipse(in: CGRect(x: -208 * k, y: -130 * k, width: 416 * k, height: 440 * k))
    // gentle sheen on the rubber (flat, lighter crescent)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.10).cgColor)
    ctx.fillEllipse(in: CGRect(x: -170 * k, y: 40 * k, width: 230 * k, height: 230 * k))
    ctx.restoreGState()

    // ball
    let ball = CGPoint(x: 768 * k, y: 762 * k), r: CGFloat = 66 * k
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 8 * k, height: -12 * k), blur: 22 * k, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.setFillColor(p.ball.cgColor); ctx.fillEllipse(in: CGRect(x: ball.x - r, y: ball.y - r, width: r * 2, height: r * 2))
    ctx.restoreGState()
    // shade crescent (lower right)
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: ball.x - r, y: ball.y - r, width: r * 2, height: r * 2)); ctx.clip()
    ctx.setFillColor(p.ballShade.cgColor)
    ctx.fillEllipse(in: CGRect(x: ball.x - r * 0.55, y: ball.y - r * 1.55, width: r * 2.2, height: r * 2.2))
    ctx.setFillColor(p.ball.cgColor)
    ctx.fillEllipse(in: CGRect(x: ball.x - r * 1.15, y: ball.y - r * 0.85, width: r * 1.95, height: r * 1.95))
    ctx.restoreGState()
    NSGraphicsContext.current?.restoreGraphicsState()
}


let tableBlue = Palette(table: c(0x1F5FAE), line: c(0xFFFFFF, 0.9), rubber: c(0xFF6B1F), edge: c(0xC7470C),
                        wood: c(0xF0CE9C), woodDark: c(0xC9965A), ball: c(0xFFFFFF), ballShade: c(0xD9DEE6))

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    icon(CGFloat(px) / 1024, tableBlue)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
