// Dessine l'icône de Vivid et produit AppIcon.icns.
// Usage : swift make-icon.swift   (régénère AppIcon.icns à côté de ce fichier)
import AppKit

let space = CGColorSpace(name: CGColorSpace.displayP3)!
typealias RGB = (CGFloat, CGFloat, CGFloat)
let orange: RGB = (1.0, 0.45, 0.0)

func col(_ c: RGB, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [c.0, c.1, c.2, a])!
}
func grad(_ from: RGB, _ to: RGB) -> CGGradient {
    CGGradient(colorsSpace: space, colors: [col(from), col(to)] as CFArray, locations: [0, 1])!
}
func mix(_ a: RGB, _ b: RGB, _ t: CGFloat) -> RGB {
    (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
}
/// Désature une couleur : 0 = inchangée, 1 = gris.
func mute(_ c: RGB, _ k: CGFloat) -> RGB {
    let y = 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2
    return mix(c, (y, y, y), k)
}

// Nuancier : trois échantillons de la même couleur, du terne au vif.
func drawIcon(_ ctx: CGContext, _ s: CGFloat) {
    // Plaque arrondie selon la grille des icônes macOS (824 px sur 1024, marge 100 px).
    let inset = s * 100 / 1024
    let plate = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let platePath = CGPath(roundedRect: plate, cornerWidth: plate.width * 0.225,
                           cornerHeight: plate.width * 0.225, transform: nil)
    let top: RGB = (0.99, 0.98, 0.96), bottom: RGB = (0.91, 0.89, 0.86)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: col((0, 0, 0), 0.3))
    ctx.addPath(platePath)
    ctx.setFillColor(col(bottom))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(platePath)
    ctx.clip()
    ctx.drawLinearGradient(grad(top, bottom), start: CGPoint(x: 0, y: s * 0.9),
                           end: CGPoint(x: 0, y: s * 0.1), options: [])
    ctx.restoreGState()

    // Cartes en éventail autour d'un pivot en bas : (angle, désaturation).
    let pivot = CGPoint(x: s / 2, y: s * 0.22)
    let w = s * 0.30, h = s * 0.56
    let cards: [(CGFloat, CGFloat)] = [(0.30, 0.8), (0.0, 0.4), (-0.30, 0.0)]
    for (angle, k) in cards {
        ctx.saveGState()
        ctx.translateBy(x: pivot.x, y: pivot.y)
        ctx.rotate(by: angle)
        ctx.translateBy(x: -pivot.x, y: -pivot.y)
        let rect = CGRect(x: pivot.x - w / 2, y: pivot.y, width: w, height: h)
        let card = CGPath(roundedRect: rect, cornerWidth: s * 0.03, cornerHeight: s * 0.03, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: col((0, 0, 0), 0.28))
        ctx.addPath(card)
        ctx.setFillColor(col((1, 1, 1)))
        ctx.fillPath()
        ctx.restoreGState()
        // Aplat de couleur, au-dessus de l'étiquette blanche.
        ctx.saveGState()
        ctx.addPath(card)
        ctx.clip()
        let swatch = CGRect(x: rect.minX, y: rect.minY + h * 0.24, width: w, height: h * 0.76)
        ctx.clip(to: swatch)
        let c = mute(orange, k)
        ctx.drawLinearGradient(grad(mix(c, (1, 1, 1), 0.12), mix(c, (0, 0, 0), 0.12)),
                               start: CGPoint(x: swatch.minX, y: swatch.maxY),
                               end: CGPoint(x: swatch.maxX, y: swatch.minY), options: [])
        ctx.restoreGState()
        // Lignes de « texte » de l'étiquette.
        ctx.setFillColor(col((0.75, 0.74, 0.72)))
        ctx.fill(CGRect(x: rect.minX + w * 0.12, y: rect.minY + h * 0.13, width: w * 0.5, height: s * 0.014))
        ctx.fill(CGRect(x: rect.minX + w * 0.12, y: rect.minY + h * 0.07, width: w * 0.32, height: s * 0.014))
        ctx.restoreGState()
    }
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
