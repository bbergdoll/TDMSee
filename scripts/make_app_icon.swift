// Turns the 1024 px icon artwork in design/ into every AppIcon image.
//
//     swift scripts/make_app_icon.swift design/AppIcon-source.webp src/Assets.xcassets/AppIcon.appiconset
//
// The source has its own rounded tile drawn in, sitting about 8 px inside a lighter
// slate border. Both platforms draw the icon shape themselves, so the artwork is
// cropped just inside that border first:
//   iOS     the crop fills the full square; iPadOS applies its own corner mask.
//   macOS   the crop is scaled to Apple's 824 px tile, rounded to Apple's corner
//           radius and given the standard soft shadow on a 1024 transparent canvas.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let source = CGImageSourceCreateImageAtIndex(
    CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil)!, 0, nil)!
let outDir = URL(fileURLWithPath: args[2], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

// Crop 12 px in from each side: clears the slate border on the straight edges.
let inset = 12
let art = source.cropping(to: CGRect(x: inset, y: inset, width: source.width - 2 * inset,
                                     height: source.height - 2 * inset))!

func context(_ size: Int, alpha: Bool = true) -> CGContext {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast).rawValue)!
    c.interpolationQuality = .high
    return c
}

func iosLight() -> CGImage {
    let c = context(1024, alpha: false)
    c.draw(art, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    return c.makeImage()!
}

/// Grayscale copy for the tinted appearance; the system recolours it.
func iosTinted(_ light: CGImage) -> CGImage {
    let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    c.interpolationQuality = .high
    c.draw(light, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    return c.makeImage()!
}

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// 16 and 32 px Mac icons. Shrinking the detailed artwork blurs it into a blob at
/// these sizes, so they are drawn directly at pixel size as a simplified version of
/// the same idea: a table panel behind a front panel holding a step trace. Colours
/// are sampled from the source artwork.
func macSmall(_ size: Int) -> CGImage {
    let s = CGFloat(size)
    let c = context(size)
    let tile = CGRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)
    let shape = CGPath(roundedRect: tile, cornerWidth: tile.width * 185.4 / 824, cornerHeight: tile.width * 185.4 / 824, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -s * 10 / 1024), blur: s * 22 / 1024, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
    c.addPath(shape); c.setFillColor(rgb(0x0A1E33)); c.fillPath()
    c.restoreGState()
    c.saveGState(); c.addPath(shape); c.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [rgb(0x2C4A63), rgb(0x0A1E33)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(gradient, start: CGPoint(x: tile.midX, y: tile.maxY), end: CGPoint(x: tile.midX, y: tile.minY), options: [])
    c.restoreGState()

    // Artwork in a 100 × 100 y-down space over the tile. Line widths are set in pixels
    // so they stay crisp: about 1 px at 16 px and 1.5 px at 32 px.
    let unit = tile.width / 100
    let line: CGFloat = size <= 16 ? 1.0 : 1.5
    c.translateBy(x: tile.minX, y: tile.maxY)
    c.scaleBy(x: unit, y: -unit)
    func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil) }

    // Back panel: a table, body with a bright header band.
    let table = CGRect(x: 14, y: 14, width: 48, height: 38)
    c.saveGState(); c.addPath(rounded(table, 6)); c.clip()
    c.setFillColor(rgb(0x2F76A7)); c.fill(table)
    c.setFillColor(rgb(0x25FBFE)); c.fill(CGRect(x: table.minX, y: table.minY, width: table.width, height: 12))
    c.restoreGState()

    // Front panel: dark fill, green border, step trace.
    let front = CGRect(x: 32, y: 36, width: 56, height: 50)
    c.addPath(rounded(front, 7)); c.setFillColor(rgb(0x0F3446)); c.fillPath()
    c.addPath(rounded(front, 7)); c.setStrokeColor(rgb(0x58EFA5)); c.setLineWidth(line / unit); c.strokePath()
    c.setLineCap(.round); c.setLineJoin(.round)
    c.setStrokeColor(rgb(0x7CF7B8)); c.setLineWidth(line * 1.3 / unit)
    if size <= 16 {
        // A single step up: the three-segment trace has no room to read at 16 px.
        c.addLines(between: [CGPoint(x: 41, y: 74), CGPoint(x: 58, y: 74), CGPoint(x: 58, y: 56), CGPoint(x: 79, y: 56)])
    } else {
        c.addLines(between: [CGPoint(x: 40, y: 75), CGPoint(x: 53, y: 75), CGPoint(x: 53, y: 57),
                             CGPoint(x: 67, y: 57), CGPoint(x: 67, y: 67), CGPoint(x: 80, y: 67)])
    }
    c.strokePath()
    return c.makeImage()!
}

func mac(_ size: Int) -> CGImage {
    if size <= 32 { return macSmall(size) }
    // Draw at 1024 and downscale once, so small sizes get proper filtering.
    let big = context(1024)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185.4, cornerHeight: 185.4, transform: nil)
    big.saveGState()
    big.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
    big.addPath(shape); big.setFillColor(CGColor(red: 0.07, green: 0.12, blue: 0.2, alpha: 1)); big.fillPath()
    big.restoreGState()
    big.saveGState(); big.addPath(shape); big.clip(); big.draw(art, in: tile); big.restoreGState()
    let full = big.makeImage()!
    if size == 1024 { return full }
    let small = context(size)
    small.draw(full, in: CGRect(x: 0, y: 0, width: size, height: size))
    return small.makeImage()!
}

func write(_ image: CGImage, _ name: String) {
    let d = CGImageDestinationCreateWithURL(outDir.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, image, nil)
    precondition(CGImageDestinationFinalize(d), "could not write \(name)")
    print("wrote \(name) \(image.width)px")
}

// Filenames match the existing Contents.json: "3" is light, "1" dark, "2" tinted.
let light = iosLight()
write(light, "AppIcon1024x1024 3.png")
write(light, "AppIcon1024x1024 1.png")   // the artwork is already dark
write(iosTinted(light), "AppIcon1024x1024 2.png")
for (name, px) in [("icon_16x16.png", 16), ("icon_16x16@2x.png", 32), ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
                   ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256), ("icon_256x256.png", 256),
                   ("icon_256x256@2x.png", 512), ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)] {
    write(mac(px), name)
}
