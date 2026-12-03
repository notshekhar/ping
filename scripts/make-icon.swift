// Renders each app icon choice into an .iconset: every PNG in Icons/ cut into the macOS tile.
// Compiled together with Sources/Ping/IconTile.swift (the app cuts uploaded icons with the same code).
// usage: make-icon <Icons dir> <out dir>   → <out dir>/<name>.iconset per PNG
import AppKit

@main
enum MakeIcon {
    static func main() throws {
        let artDir = URL(fileURLWithPath: CommandLine.arguments[1])
        let out = URL(fileURLWithPath: CommandLine.arguments[2])
        for file in try FileManager.default.contentsOfDirectory(at: artDir, includingPropertiesForKeys: nil) where file.pathExtension == "png" {
            let name = file.deletingPathExtension().lastPathComponent
            try writeIconset(NSImage(contentsOf: file)!, to: out.appendingPathComponent("\(name).iconset"))
        }
    }

    static func writeIconset(_ art: NSImage, to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            try png(art, size).write(to: dir.appendingPathComponent("icon_\(size)x\(size).png"))
            try png(art, size * 2).write(to: dir.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
        }
    }

    static func png(_ art: NSImage, _ px: Int) -> Data {
        IconTile.render(art, px: px).representation(using: .png, properties: [:])!
    }
}
