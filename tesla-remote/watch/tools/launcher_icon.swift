// Draws the launcher icon (65x65) and a 260x260 preview. Run: cd tools && swift launcher_icon.swift && mv launcher_icon.png ../resources/drawables/ && rm preview.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Tesla-style car seen from the front, white on a Tesla-red disc (Garmin-style launcher icon).
// Drawn on a 100-unit grid, scaled to the output size.
func draw(size: Int, path: String) {
    let s = CGFloat(size) / 100.0
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setShouldAntialias(true)
    ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: s, y: -s) // y down, 100 units
    // Disc in Tesla red
    let red = CGColor(red: 0.91, green: 0.13, blue: 0.15, alpha: 1)
    let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    ctx.setFillColor(red)
    ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: 100, height: 100))
    // A Tesla-style car seen from the front: no grille, slim swept
    // headlights, one big glass roof. (No brand logo.)
    func poly(_ pts: [(CGFloat, CGFloat)], _ color: CGColor) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
        for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
        p.closeSubpath()
        ctx.setFillColor(color); ctx.addPath(p); ctx.fillPath()
    }
    func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: CGColor) {
        ctx.setFillColor(color)
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()
    }
    // Cabin: smooth dome
    let cabin = CGMutablePath()
    cabin.move(to: CGPoint(x: 29, y: 47))
    cabin.addLine(to: CGPoint(x: 35, y: 32))
    cabin.addQuadCurve(to: CGPoint(x: 41, y: 28), control: CGPoint(x: 36.5, y: 28))
    cabin.addLine(to: CGPoint(x: 59, y: 28))
    cabin.addQuadCurve(to: CGPoint(x: 65, y: 32), control: CGPoint(x: 63.5, y: 28))
    cabin.addLine(to: CGPoint(x: 71, y: 47))
    cabin.closeSubpath()
    ctx.setFillColor(white); ctx.addPath(cabin); ctx.fillPath()
    // Body: wide and low, rounded nose
    let bodyPath = CGMutablePath()
    bodyPath.move(to: CGPoint(x: 18, y: 62))
    bodyPath.addLine(to: CGPoint(x: 18.5, y: 53))
    bodyPath.addQuadCurve(to: CGPoint(x: 28, y: 45), control: CGPoint(x: 19.5, y: 46))
    bodyPath.addLine(to: CGPoint(x: 72, y: 45))
    bodyPath.addQuadCurve(to: CGPoint(x: 81.5, y: 53), control: CGPoint(x: 80.5, y: 46))
    bodyPath.addLine(to: CGPoint(x: 82, y: 62))
    bodyPath.addQuadCurve(to: CGPoint(x: 77, y: 67), control: CGPoint(x: 82, y: 67))
    bodyPath.addLine(to: CGPoint(x: 23, y: 67))
    bodyPath.addQuadCurve(to: CGPoint(x: 18, y: 62), control: CGPoint(x: 18, y: 67))
    bodyPath.closeSubpath()
    ctx.setFillColor(white); ctx.addPath(bodyPath); ctx.fillPath()
    // Mirrors
    rrect(20, 40.5, 9, 5, 2.2, white)
    rrect(71, 40.5, 9, 5, 2.2, white)
    // Wheels (just below the body)
    rrect(23, 64, 11, 10, 3, white)
    rrect(66, 64, 11, 10, 3, white)
    // Glass: windscreen running up into the glass roof
    poly([(33.5, 45.5), (39, 31.5), (61, 31.5), (66.5, 45.5)], red)
    // Slim swept headlights
    poly([(21.5, 51.5), (35, 54.5), (34, 57), (22, 55)], red)
    poly([(78.5, 51.5), (65, 54.5), (66, 57), (78, 55)], red)
    // No grille: only a thin low intake
    rrect(37, 61, 26, 2.6, 1.3, red)
    let img = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}
draw(size: 65, path: "launcher_icon.png")
draw(size: 260, path: "preview.png")
