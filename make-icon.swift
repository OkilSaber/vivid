// Dessine l'icône de Vivid et produit AppIcon.icns.
// Usage : swift make-icon.swift   (régénère AppIcon.icns à côté de ce fichier)
import AppKit

func drawIcon(_ ctx: CGContext, _ s: CGFloat) {
    let space = CGColorSpace(name: CGColorSpace.displayP3)!
    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: space, components: [r, g, b, a])!
    }

    // Plaque arrondie selon la grille des icônes macOS (824 px sur 1024, marge 100 px).
    let inset = s * 100 / 1024
    let plate = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let platePath = CGPath(roundedRect: plate, cornerWidth: plate.width * 0.225,
                           cornerHeight: plate.width * 0.225, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.025,
                  color: color(0, 0, 0, 0.25))
    ctx.addPath(platePath)
    ctx.setFillColor(color(0.97, 0.97, 0.96))
    ctx.fillPath()
    ctx.restoreGState()

    // Goutte : cercle en bas, pointe en haut, côtés tangents au cercle.
    let r = s * 0.22
    let center = CGPoint(x: s / 2, y: s * 0.40)
    let h = s * 0.40
    let tip = CGPoint(x: center.x, y: center.y + h)
    let theta = asin(r / h)
    let drop = CGMutablePath()
    drop.move(to: tip)
    drop.addLine(to: CGPoint(x: center.x - r * cos(theta), y: center.y + r * sin(theta)))
    drop.addArc(center: center, radius: r, startAngle: .pi - theta, endAngle: theta, clockwise: false)
    drop.closeSubpath()

    // Moitié gauche terne, moitié droite saturée : ce que fait l'app.
    ctx.saveGState()
    ctx.addPath(drop)
    ctx.clip()
    ctx.setFillColor(color(0.72, 0.63, 0.57))
    ctx.fill(CGRect(x: 0, y: 0, width: s / 2, height: s))
    ctx.setFillColor(color(1.0, 0.45, 0.0))
    ctx.fill(CGRect(x: s / 2, y: 0, width: s / 2, height: s))
    ctx.restoreGState()
}

func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.interpolationQuality = .high
    drawIcon(ctx, CGFloat(px))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! png(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! png(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let out = here.appendingPathComponent("AppIcon.icns")
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try! p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
if CommandLine.arguments.count > 1 {
    try! png(1024).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
print("AppIcon.icns écrit")
