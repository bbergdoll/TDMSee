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

func mac(_ size: Int) -> CGImage {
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
