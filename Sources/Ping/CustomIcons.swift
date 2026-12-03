import AppKit
import UniformTypeIdentifiers

/// Icons the user uploads: picked with an open panel, kept under the store's `icons/` folder.
enum CustomIcons {
    enum Slot: String { case app, menu }

    static func url(_ slot: Slot) -> URL {
        Store.shared.directory.appendingPathComponent("icons", isDirectory: true).appendingPathComponent("\(slot.rawValue).png")
    }

    static func load(_ slot: Slot) -> NSImage? { NSImage(contentsOf: url(slot)) }

    static func save(_ rep: NSBitmapImageRep, as slot: Slot) throws {
        let target = url(slot)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: target, options: .atomic)
    }

    /// Asks for an image file (PNG, JPEG, SVG, HEIC…). Nil when cancelled or unreadable.
    static func pickImage(title: String) -> NSImage? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.allowedContentTypes = [.image, .svg]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return NSImage(contentsOf: url)
    }
}

/// Turns any picture into a one-colour menu bar mask (template images use alpha only).
/// Art with transparency keeps its shape; a fully opaque picture uses its dark parts as the shape.
enum MenuMask {
    /// Pixel size of the mask: the 18pt menu bar slot at 2x, with headroom for 3x screens.
    static let px = 54

    static func make(from image: NSImage) -> NSBitmapImageRep {
        let (rep, drawn) = fitted(image)
        let opaque = isOpaque(rep, within: drawn)
        for y in 0..<px {
            for x in 0..<px {
                var p = [Int](repeating: 0, count: 4)
                rep.getPixel(&p, atX: x, y: y)
                // The margins around non-square art stay clear either way (p[3] is 0 there).
                let alpha = opaque ? p[3] * inkFromDarkness(255 - luminance(p)) / 255 : p[3]
                var out = [0, 0, 0, alpha]
                rep.setPixel(&out, atX: x, y: y)
            }
        }
        return rep
    }

    /// The image scaled to fit a px × px square, centred, on transparency; also where it landed (pixels, y-down).
    private static func fitted(_ image: NSImage) -> (NSBitmapImageRep, NSRect) {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let side = CGFloat(px), scale = min(side / max(image.size.width, 1), side / max(image.size.height, 1))
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current!.imageInterpolation = .high
        let drawn = NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height)
        image.draw(in: drawn)
        NSGraphicsContext.restoreGraphicsState()
        return (rep, drawn) // centred, so the same rect in y-up and y-down pixels
    }

    /// True when the picture's own corners are solid (no transparent background to take a shape from).
    private static func isOpaque(_ rep: NSBitmapImageRep, within r: NSRect) -> Bool {
        let left = Int(r.minX.rounded(.up)), right = Int(r.maxX.rounded(.down)) - 1
        let top = Int(r.minY.rounded(.up)), bottom = Int(r.maxY.rounded(.down)) - 1
        var p = [Int](repeating: 0, count: 4)
        for (x, y) in [(left, top), (right, top), (left, bottom), (right, bottom)] {
            rep.getPixel(&p, atX: x, y: y)
            if p[3] < 200 { return false }
        }
        return true
    }

    /// Luminance of the pixel's real colour (the bitmap is premultiplied, so edge pixels read too dark otherwise).
    private static func luminance(_ p: [Int]) -> Int {
        guard p[3] > 0 else { return 255 }
        return min(255, (p[0] * 299 + p[1] * 587 + p[2] * 114) / 1000 * 255 / p[3])
    }

    /// Contrast curve: mid-tones (a photo's background) drop out, only clearly dark areas become solid.
    private static func inkFromDarkness(_ d: Int) -> Int { max(0, min(255, (d - darknessFloor) * 255 / (255 - darknessFloor - darknessHeadroom))) }
    /// Darkness below this is background; above 255 − headroom is full ink.
    private static let darknessFloor = 140, darknessHeadroom = 40
}
