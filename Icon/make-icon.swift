// Genera AppIcon.icns: swift Icon/make-icon.swift (lo llama build.sh si falta el .icns).
import AppKit

let size: CGFloat = 1024
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns")

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(px) / size, y: CGFloat(px) / size)
    draw(ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func draw(_ ctx: CGContext) {
    // Placa con la retícula de íconos de macOS: 824 × 824 centrada, esquinas de 185.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let platePath = CGPath(roundedRect: plate, cornerWidth: 185, cornerHeight: 185, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(platePath); ctx.setFillColor(color(0x1B4FD8)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(platePath); ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                        colors: [color(0x2FC4D6), color(0x2563EB), color(0x3B1FA8)] as CFArray,
                        locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 160, y: 924), end: CGPoint(x: 864, y: 100), options: [])
    // Brillo superior suave.
    let gloss = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
    ctx.restoreGState()

    // Foto: tarjeta blanca con montañas y sol.
    let card = CGRect(x: 302, y: 322, width: 420, height: 380)
    let cardPath = CGPath(roundedRect: card, cornerWidth: 54, cornerHeight: 54, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: color(0x0B1B5C, 0.45))
    ctx.addPath(cardPath); ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(cardPath); ctx.clip()
    let inner = card.insetBy(dx: 30, dy: 30)
    let innerPath = CGPath(roundedRect: inner, cornerWidth: 28, cornerHeight: 28, transform: nil)
    ctx.addPath(innerPath); ctx.clip()
    let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                         colors: [color(0xFFD27A), color(0xFF8A5B)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: inner.maxY), end: CGPoint(x: 0, y: inner.minY), options: [])
    ctx.setFillColor(color(0xFFF4D6))
    ctx.fillEllipse(in: CGRect(x: inner.maxX - 118, y: inner.maxY - 118, width: 72, height: 72))
    let back = CGMutablePath()
    back.move(to: CGPoint(x: inner.minX + 120, y: inner.minY))
    back.addLine(to: CGPoint(x: inner.minX + 250, y: inner.minY + 175))
    back.addLine(to: CGPoint(x: inner.maxX + 20, y: inner.minY))
    ctx.addPath(back); ctx.setFillColor(color(0x3B1FA8)); ctx.fillPath()
    let front = CGMutablePath()
    front.move(to: CGPoint(x: inner.minX - 20, y: inner.minY))
    front.addLine(to: CGPoint(x: inner.minX + 110, y: inner.minY + 200))
    front.addLine(to: CGPoint(x: inner.minX + 270, y: inner.minY))
    ctx.addPath(front); ctx.setFillColor(color(0x2563EB)); ctx.fillPath()
    ctx.restoreGState()

    // Cuatro flechas que apuntan hacia la foto: "comprimir".
    ctx.setStrokeColor(color(0xFFFFFF))
    ctx.setLineWidth(34); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    let corners: [(CGPoint, CGFloat, CGFloat)] = [
        (CGPoint(x: card.minX - 34, y: card.maxY + 34), -1, 1),
        (CGPoint(x: card.maxX + 34, y: card.maxY + 34), 1, 1),
        (CGPoint(x: card.minX - 34, y: card.minY - 34), -1, -1),
        (CGPoint(x: card.maxX + 34, y: card.minY - 34), 1, -1)
    ]
    for (tip, sx, sy) in corners {
        let tail = CGPoint(x: tip.x + sx * 92, y: tip.y + sy * 92)
        ctx.move(to: tail); ctx.addLine(to: tip)
        ctx.move(to: CGPoint(x: tip.x + sx * 62, y: tip.y)); ctx.addLine(to: tip)
        ctx.addLine(to: CGPoint(x: tip.x, y: tip.y + sy * 62))
    }
    ctx.strokePath()
}

let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconset) }
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try render(1024).write(to: out.deletingPathExtension().appendingPathExtension("png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "Ícono: \(out.path)" : "iconutil falló")
