import AppKit

/// Cuts square art into a macOS app icon tile: Apple's 1024 grid (824pt body, 100pt margin, 186pt corners)
/// with a soft drop shadow. Used by scripts/make-icon.swift at build time and for uploaded icons at runtime.
enum IconTile {
    private static let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    private static let corner: CGFloat = 186

    /// Non-square art is centre-cropped to a square first.
    static func render(_ art: NSImage, px: Int) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current!.imageInterpolation = .high
        let k = CGFloat(px) / 1024
        let tile = NSRect(x: body.minX * k, y: body.minY * k, width: body.width * k, height: body.height * k)
        let shape = NSBezierPath(roundedRect: tile, xRadius: corner * k, yRadius: corner * k)
        drawShadow(under: shape, scale: k)
        shape.addClip()
        art.draw(in: tile, from: centreSquare(of: art.size), operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// A full-size (1024px) icon image, as the Dock and Finder want it.
    static func image(from art: NSImage) -> NSImage {
        let img = NSImage(size: NSSize(width: 1024, height: 1024))
        img.addRepresentation(render(art, px: 1024))
        return img
    }

    private static func drawShadow(under shape: NSBezierPath, scale k: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.3); shadow.shadowBlurRadius = 18 * k; shadow.shadowOffset = NSSize(width: 0, height: -8 * k)
        shadow.set()
        NSColor.black.setFill(); shape.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func centreSquare(of size: NSSize) -> NSRect {
        let side = min(size.width, size.height)
        return NSRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
    }
}
