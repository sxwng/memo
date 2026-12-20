// Draws Memo's icon: a note with a folded corner and a cursor, on lavender. Usage: swift make_icon.swift out.png
import AppKit

let size = 1024.0
let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a) }

let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
NSGradient(starting: color(178, 160, 255), ending: color(128, 104, 232))!.draw(in: tile, angle: -90)

let left = 312.0, right = 712.0, bottom = 262.0, top = 762.0, fold = 116.0
let page = NSBezierPath()
page.move(to: NSPoint(x: left + 36, y: bottom))
page.line(to: NSPoint(x: right - 36, y: bottom))
page.appendArc(from: NSPoint(x: right, y: bottom), to: NSPoint(x: right, y: bottom + 36), radius: 36)
page.line(to: NSPoint(x: right, y: top - fold))
page.line(to: NSPoint(x: right - fold, y: top))
page.line(to: NSPoint(x: left + 36, y: top))
page.appendArc(from: NSPoint(x: left, y: top), to: NSPoint(x: left, y: top - 36), radius: 36)
page.line(to: NSPoint(x: left, y: bottom + 36))
page.appendArc(from: NSPoint(x: left, y: bottom), to: NSPoint(x: left + 36, y: bottom), radius: 36)
page.close()
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = color(50, 30, 120, 0.35); shadow.shadowBlurRadius = 40; shadow.shadowOffset = NSSize(width: 0, height: -14)
shadow.set()
NSColor.white.setFill()
page.fill()
NSGraphicsContext.restoreGraphicsState()

let corner = NSBezierPath()
corner.move(to: NSPoint(x: right - fold, y: top)); corner.line(to: NSPoint(x: right - fold, y: top - fold)); corner.line(to: NSPoint(x: right, y: top - fold)); corner.close()
color(214, 205, 250).setFill()
corner.fill()

func bar(_ y: Double, _ width: Double, _ c: NSColor, height: Double = 30) {
    c.setFill()
    NSBezierPath(roundedRect: NSRect(x: left + 64, y: y, width: width, height: height), xRadius: height / 2, yRadius: height / 2).fill()
}
bar(620, 150, color(120, 96, 224), height: 40)
bar(530, 272, color(205, 200, 224))
bar(460, 272, color(205, 200, 224))
bar(390, 130, color(205, 200, 224))
color(120, 96, 224).setFill()
NSBezierPath(roundedRect: NSRect(x: left + 64 + 152, y: 370, width: 14, height: 70), xRadius: 7, yRadius: 7).fill()
try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
