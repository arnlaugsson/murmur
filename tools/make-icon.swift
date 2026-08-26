// Renders murmur's app icon at every size the asset catalog needs, so the icon is
// reproducible instead of a binary nobody can regenerate.
//
//   swiftc -O tools/make-icon.swift -o /tmp/make-icon
//   /tmp/make-icon murmur/Assets.xcassets/AppIcon.appiconset
import AppKit

let sizes = [16, 32, 64, 128, 256, 512, 1024]
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

/// Espresso, dark at the bottom, with the same cup glyph the menu bar uses so the
/// icon and the status item read as one thing.
let plateTop    = NSColor(srgbRed: 0.44, green: 0.29, blue: 0.19, alpha: 1)
let plateBottom = NSColor(srgbRed: 0.19, green: 0.12, blue: 0.09, alpha: 1)
let cupColor    = NSColor(srgbRed: 0.97, green: 0.94, blue: 0.87, alpha: 1)

func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
    // sourceAtop has to be confined to the symbol's own bitmap, or it floods
    // whatever rect it's drawn into.
    NSImage(size: image.size, flipped: false) { rect in
        image.draw(in: rect)
        color.set()
        rect.fill(using: .sourceAtop)
        return true
    }
}

func render(_ px: Int) -> Data? {
    let s = CGFloat(px)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS app icons sit on a rounded plate inside a transparent margin.
    let inset = s * 0.098
    let plate = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let path = NSBezierPath(roundedRect: plate,
                            xRadius: plate.width * 0.2237,
                            yRadius: plate.width * 0.2237)
    path.addClip()
    NSGradient(starting: plateTop, ending: plateBottom)?.draw(in: plate, angle: -90)

    if let symbol = NSImage(systemSymbolName: "cup.and.saucer.fill",
                            accessibilityDescription: "murmur") {
        let config = NSImage.SymbolConfiguration(pointSize: plate.width * 0.5, weight: .regular)
        let sized = symbol.withSymbolConfiguration(config) ?? symbol
        sized.isTemplate = true
        let glyph = tinted(sized, cupColor)
        let w = plate.width * 0.58
        let h = w * (glyph.size.height / max(glyph.size.width, 1))
        glyph.draw(in: NSRect(x: plate.midX - w / 2,
                              y: plate.midY - h / 2 - plate.height * 0.01,
                              width: w, height: h))
    }

    return rep.representation(using: .png, properties: [:])
}

for px in sizes {
    guard let data = render(px) else {
        FileHandle.standardError.write(Data("failed at \(px)\n".utf8))
        exit(1)
    }
    let url = URL(fileURLWithPath: outDir).appendingPathComponent("icon_\(px)x\(px).png")
    try! data.write(to: url)
    print("  icon_\(px)x\(px).png  \(data.count) bytes")
}
