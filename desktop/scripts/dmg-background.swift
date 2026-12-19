// Renders the DMG window background: swift dmg-background.swift out.png icon.png
import AppKit

let out = CommandLine.arguments[1]
let iconPath = CommandLine.arguments[2]
let W = 660, H = 420
let scale = 2

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W * scale, pixelsHigh: H * scale,
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let rect = NSRect(x: 0, y: 0, width: W, height: H)
NSGradient(colors: [NSColor(red: 0.06, green: 0.08, blue: 0.16, alpha: 1),
                    NSColor(red: 0.13, green: 0.10, blue: 0.28, alpha: 1)])!.draw(in: rect, angle: -35)

func glow(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: NSColor) {
    NSGradient(colors: [c.withAlphaComponent(0.35), c.withAlphaComponent(0)])!
        .draw(fromCenter: NSPoint(x: x, y: y), radius: 0, toCenter: NSPoint(x: x, y: y), radius: r, options: [])
}
glow(120, 330, 260, NSColor(red: 0.2, green: 0.5, blue: 1, alpha: 1))
glow(560, 60, 260, NSColor(red: 0.7, green: 0.3, blue: 1, alpha: 1))

func text(_ s: String, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat) {
    let p = NSMutableParagraphStyle(); p.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: NSColor.white.withAlphaComponent(alpha), .paragraphStyle: p]
    (s as NSString).draw(in: NSRect(x: 0, y: y, width: CGFloat(W), height: size + 10), withAttributes: attrs)
}
text("Zapret2Universal", 348, 28, .semibold, 1)
text("Перетащите приложение в папку «Программы»", 322, 14, .regular, 0.65)

// arrow between the two icon slots (icons sit at x=180 and x=480, y=190 from top)
let arrow = NSBezierPath()
let cy = CGFloat(H) - 195
arrow.move(to: NSPoint(x: 265, y: cy)); arrow.line(to: NSPoint(x: 385, y: cy))
arrow.move(to: NSPoint(x: 365, y: cy + 16)); arrow.line(to: NSPoint(x: 389, y: cy)); arrow.line(to: NSPoint(x: 365, y: cy - 16))
arrow.lineWidth = 5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
NSColor.white.withAlphaComponent(0.55).setStroke()
arrow.setLineDash([1, 11], count: 2, phase: 0)
arrow.stroke()

text("Для работы потребуется пароль администратора при первом запуске движка", 28, 11, .regular, 0.4)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
