import CoreGraphics

/// A menu bar mark: an outline in an 18-unit, y-down grid, drawn as a template image.
protocol MenuMark {
    /// The filled mark, details (eyes) cut in.
    static func path() -> CGPath
    /// The bare outline, for stroking — small details blur into blobs when stroked at 18px.
    static func silhouette() -> CGPath
}

enum MarkGrid {
    static let size: CGFloat = 18

    static func polygon(_ points: [CGPoint]) -> CGPath {
        let p = CGMutablePath()
        p.addLines(between: points)
        p.closeSubpath()
        return p
    }

    static func circle(_ c: CGPoint, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil)
    }

    /// A curved tail as a filled shape (a stroked quad curve with round ends).
    static func tail(from start: CGPoint, control: CGPoint, to end: CGPoint, width: CGFloat) -> CGPath {
        let curve = CGMutablePath()
        curve.move(to: start)
        curve.addQuadCurve(to: end, control: control)
        return curve.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }

    static func mirrored(_ p: CGPoint, about axis: CGFloat) -> CGPoint { CGPoint(x: axis * 2 - p.x, y: p.y) }
}

/// A kitten's head peeking up, big round eyes with pupils, tail curling off to the right.
enum KittenMark: MenuMark {
    /// The face is symmetric about this x; the tail breaks the symmetry on the right.
    private static let axis: CGFloat = 7.6
    private static let head = CGRect(x: 2.1, y: 5.2, width: 11.0, height: 9.2)
    private static let leftEar = [CGPoint(x: 2.5, y: 8.6), CGPoint(x: 2.9, y: 2.4), CGPoint(x: 6.6, y: 5.6)]
    private static let shoulders = CGRect(x: 3.6, y: 11.0, width: 8.0, height: 5.6)
    private static let leftEye = CGPoint(x: 5.5, y: 9.9), eyeR: CGFloat = 1.45, pupilR: CGFloat = 0.6

    static func path() -> CGPath {
        let eyes = [leftEye, MarkGrid.mirrored(leftEye, about: axis)]
        let holes = eyes.map { MarkGrid.circle($0, eyeR) }.reduce(silhouette()) { $0.subtracting($1) }
        return eyes.map { MarkGrid.circle($0, pupilR) }.reduce(holes) { $0.union($1) }
    }

    static func silhouette() -> CGPath {
        CGPath(ellipseIn: head, transform: nil)
            .union(MarkGrid.polygon(leftEar))
            .union(MarkGrid.polygon(leftEar.map { MarkGrid.mirrored($0, about: axis) }))
            .union(CGPath(ellipseIn: shoulders, transform: nil))
            .union(MarkGrid.tail(from: CGPoint(x: 11.4, y: 13.4), control: CGPoint(x: 15.6, y: 10.4),
                                 to: CGPoint(x: 16.6, y: 13.6), width: 1.8))
    }
}

/// A cat sitting face-on, slit eyes, tail curling up on the right.
enum SittingCatMark: MenuMark {
    private static let axis: CGFloat = 8.4
    private static let head = CGRect(x: 4.4, y: 3.2, width: 8.0, height: 6.6)
    private static let leftEar = [CGPoint(x: 4.7, y: 5.6), CGPoint(x: 5.1, y: 0.9), CGPoint(x: 7.9, y: 3.5)]
    private static let body = CGRect(x: 4.8, y: 7.6, width: 7.2, height: 9.6)
    private static let leftEye = CGRect(x: 6.1, y: 5.6, width: 1.6, height: 1.0)

    static func path() -> CGPath {
        let rightEye = CGRect(x: axis * 2 - leftEye.maxX, y: leftEye.minY, width: leftEye.width, height: leftEye.height)
        return silhouette()
            .subtracting(CGPath(ellipseIn: leftEye, transform: nil))
            .subtracting(CGPath(ellipseIn: rightEye, transform: nil))
    }

    static func silhouette() -> CGPath {
        CGPath(ellipseIn: head, transform: nil)
            .union(MarkGrid.polygon(leftEar))
            .union(MarkGrid.polygon(leftEar.map { MarkGrid.mirrored($0, about: axis) }))
            .union(CGPath(ellipseIn: body, transform: nil))
            .union(MarkGrid.tail(from: CGPoint(x: 11.2, y: 15.8), control: CGPoint(x: 16.4, y: 16.2),
                                 to: CGPoint(x: 15.6, y: 10.8), width: 1.6))
    }
}

/// A lone ping-pong paddle, handle down-right.
enum PaddleMark: MenuMark {
    // Drawn upright (blade up, handle down) around the blade centre, then rotated into place.
    private static let bladeHalfWidth: CGFloat = 4.6, bladeHalfHeight: CGFloat = 5.1
    private static let neckTop: CGFloat = 3.9, neckBottom: CGFloat = 6.2, neckTopWidth: CGFloat = 4.6
    private static let handleWidth: CGFloat = 2.8, handleEnd: CGFloat = 11.0
    /// Rotating by -45° turns "down" into down-right on a y-down canvas.
    private static let tilt: CGFloat = -.pi / 4

    static func path() -> CGPath { silhouette() }

    static func silhouette() -> CGPath {
        let blade = CGPath(ellipseIn: CGRect(x: -bladeHalfWidth, y: -bladeHalfHeight,
                                             width: bladeHalfWidth * 2, height: bladeHalfHeight * 2), transform: nil)
        let neck = MarkGrid.polygon([CGPoint(x: -neckTopWidth / 2, y: neckTop), CGPoint(x: neckTopWidth / 2, y: neckTop),
                                     CGPoint(x: handleWidth / 2, y: neckBottom), CGPoint(x: -handleWidth / 2, y: neckBottom)])
        let handle = CGPath(roundedRect: CGRect(x: -handleWidth / 2, y: neckTop + 1, width: handleWidth, height: handleEnd - neckTop - 1),
                            cornerWidth: handleWidth / 2, cornerHeight: handleWidth / 2, transform: nil)
        let upright = blade.union(neck).union(handle)
        var place = placement()
        return upright.copy(using: &place) ?? upright
    }

    /// Rotates the upright paddle and shifts it so blade-tip-to-handle-end sits centred on the grid.
    private static func placement() -> CGAffineTransform {
        let alongMidpoint = (handleEnd - bladeHalfHeight) / 2
        let centre = MarkGrid.size / 2
        let blade = CGPoint(x: centre + alongMidpoint * sin(tilt), y: centre - alongMidpoint * cos(tilt))
        return CGAffineTransform(translationX: blade.x, y: blade.y).rotated(by: tilt)
    }
}
