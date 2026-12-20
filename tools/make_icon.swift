// Draws Memo's icon: a note with a folded corner and a cursor, on lavender. Usage: swift make_icon.swift out.png [dark]
// The dark one, for Macs whose icons are set to Dark, is a lavender note on black, like the icons of Apple's apps.
import AppKit

let dark = CommandLine.arguments.contains("dark")

let size = 1024.0
let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a) }

let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
let lavender = NSGradient(starting: color(178, 160, 255), ending: color(128, 104, 232))!
(dark ? NSGradient(starting: color(38, 38, 41), ending: color(14, 14, 15))! : lavender).draw(in: tile, angle: -90)
if dark { // the thin light edge Apple's dark icons have
    let edge = NSBezierPath(roundedRect: NSRect(x: 102, y: 102, width: 820, height: 820), xRadius: 184, yRadius: 184)
    color(255, 255, 255, 0.1).setStroke(); edge.lineWidth = 4; edge.stroke()
}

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
shadow.shadowColor = dark ? color(0, 0, 0, 0.5) : color(50, 30, 120, 0.35); shadow.shadowBlurRadius = 40; shadow.shadowOffset = NSSize(width: 0, height: -14)
shadow.set()
NSColor.white.setFill()
page.fill()
NSGraphicsContext.restoreGraphicsState()
if dark { lavender.draw(in: page, angle: -90) }
let ink = dark ? color(30, 22, 66) : color(120, 96, 224), lines = dark ? color(30, 22, 66, 0.42) : color(205, 200, 224)

let corner = NSBezierPath()
corner.move(to: NSPoint(x: right - fold, y: top)); corner.line(to: NSPoint(x: right - fold, y: top - fold)); corner.line(to: NSPoint(x: right, y: top - fold)); corner.close()
(dark ? color(226, 218, 255) : color(214, 205, 250)).setFill()
corner.fill()

func bar(_ y: Double, _ width: Double, _ c: NSColor, height: Double = 30) {
    c.setFill()
    NSBezierPath(roundedRect: NSRect(x: left + 64, y: y, width: width, height: height), xRadius: height / 2, yRadius: height / 2).fill()
}
bar(620, 150, ink, height: 40)
bar(530, 272, lines)
bar(460, 272, lines)
bar(390, 130, lines)
ink.setFill()
NSBezierPath(roundedRect: NSRect(x: left + 64 + 152, y: 370, width: 14, height: 70), xRadius: 7, yRadius: 7).fill()
try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
