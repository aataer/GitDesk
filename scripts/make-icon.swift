// Renders the GitDesk app icon (a branch merging back, like the commit graph) at 1024×1024.
//   swift scripts/make-icon.swift <output.png>
import AppKit

let size = 1024.0
let output = URL(filePath: CommandLine.arguments.dropFirst().first ?? "AppIcon-1024.png")

let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
    guard let context = NSGraphicsContext.current?.cgContext else { return false }

    // macOS icon grid: the shape sits inside a 824pt square with a soft shadow.
    let inset = (size - 824) / 2
    let tile = CGRect(x: inset, y: inset + 10, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28,
                      color: NSColor.black.withAlphaComponent(0.35).cgColor)
    context.addPath(shape)
    context.setFillColor(NSColor.black.cgColor)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(shape)
    context.clip()
    let colors = [NSColor(red: 0.36, green: 0.29, blue: 0.96, alpha: 1).cgColor,
                  NSColor(red: 0.10, green: 0.62, blue: 0.93, alpha: 1).cgColor] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: tile.minX, y: tile.maxY),
                               end: CGPoint(x: tile.maxX, y: tile.minY), options: [])

    // Graph: a trunk on the left, a branch that leaves and merges back.
    let trunkX = 400.0, branchX = 640.0
    let top = 760.0, bottom = 270.0, forkY = 340.0, mergeY = 690.0
    context.setLineCap(.round)
    context.setLineWidth(54)

    context.setStrokeColor(NSColor.white.cgColor)
    context.move(to: CGPoint(x: trunkX, y: bottom))
    context.addLine(to: CGPoint(x: trunkX, y: top))
    context.strokePath()

    context.setStrokeColor(NSColor.white.withAlphaComponent(0.78).cgColor)
    context.move(to: CGPoint(x: trunkX, y: forkY))
    context.addCurve(to: CGPoint(x: branchX, y: forkY + 150),
                     control1: CGPoint(x: trunkX, y: forkY + 90), control2: CGPoint(x: branchX, y: forkY + 60))
    context.addLine(to: CGPoint(x: branchX, y: mergeY - 150))
    context.addCurve(to: CGPoint(x: trunkX, y: mergeY),
                     control1: CGPoint(x: branchX, y: mergeY - 60), control2: CGPoint(x: trunkX, y: mergeY - 90))
    context.strokePath()

    func dot(_ point: CGPoint, radius: Double, color: NSColor) {
        context.setFillColor(color.cgColor)
        context.fillEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
    }
    let accent = NSColor(red: 1.0, green: 0.62, blue: 0.22, alpha: 1)
    dot(CGPoint(x: trunkX, y: bottom), radius: 58, color: .white)
    dot(CGPoint(x: branchX, y: (forkY + mergeY) / 2), radius: 58, color: accent)
    dot(CGPoint(x: trunkX, y: top), radius: 70, color: .white)
    dot(CGPoint(x: trunkX, y: top), radius: 34, color: NSColor(red: 0.30, green: 0.36, blue: 0.95, alpha: 1))
    context.restoreGState()
    return true
}

guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("render failed") }
try png.write(to: output)
print("Wrote \(output.path)")
