// Draws every Segno brand image from TabTurn/Shared/SegnoGeometry.swift. Run from the project root:
// swiftc TabTurn/Shared/SegnoGeometry.swift Brand/main.swift -o "$TMPDIR/segno-logo" && "$TMPDIR/segno-logo"

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Palette {
    var top: CGColor?
    var bottom: CGColor?
    var letter: CGColor
    var dots: CGColor
}

func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

let cream = rgb(0xF7F0DE)
let gold = rgb(0xE9B949)

/// `zoom` enlarges the sign for images without a tile.
func segno(side: Int, palette: Palette, zoom: CGFloat = 1) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let grid = SegnoGeometry.grid
    context.translateBy(x: 0, y: CGFloat(side))
    context.scaleBy(x: CGFloat(side) / grid, y: -CGFloat(side) / grid)
    if let top = palette.top, let bottom = palette.bottom {
        let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: grid, y: grid), options: [])
    }
    context.translateBy(x: grid / 2, y: grid / 2)
    context.scaleBy(x: zoom, y: zoom)

    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.setStrokeColor(palette.letter)
    context.setLineWidth(SegnoGeometry.letterWidth)
    context.addPath(SegnoGeometry.letter)
    context.strokePath()
    context.setBlendMode(.clear)
    context.setLineWidth(SegnoGeometry.channelWidth)
    context.addPath(SegnoGeometry.slash)
    context.strokePath()
    context.setBlendMode(.normal)
    context.setLineWidth(SegnoGeometry.slashWidth)
    context.addPath(SegnoGeometry.slash)
    context.strokePath()
    context.endTransparencyLayer()

    context.setFillColor(palette.dots)
    let radius = SegnoGeometry.dotRadius
    for x in [-SegnoGeometry.dotOffset, SegnoGeometry.dotOffset] {
        context.fillEllipse(in: CGRect(x: x - radius, y: -radius, width: radius * 2, height: radius * 2))
    }
    return context.makeImage()!
}

func save(_ image: CGImage, _ path: String) {
    let url = URL(fileURLWithPath: path)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination), "could not write \(path)")
    print(path)
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "TabTurn/Assets.xcassets"
let icon = "\(out)/AppIcon.appiconset"
save(segno(side: 1024, palette: Palette(top: rgb(0x2B2775), bottom: rgb(0x131138), letter: cream, dots: gold)),
     "\(icon)/AppIcon.png")
save(segno(side: 1024, palette: Palette(top: rgb(0x16153A), bottom: rgb(0x07070F), letter: cream, dots: gold)),
     "\(icon)/AppIcon-dark.png")
save(segno(side: 1024, palette: Palette(top: rgb(0x000000), bottom: rgb(0x000000), letter: rgb(0xFFFFFF), dots: rgb(0x8E8E93))),
     "\(icon)/AppIcon-tinted.png")
save(segno(side: 360, palette: Palette(top: rgb(0x2B2775), bottom: rgb(0x131138), letter: cream, dots: gold)),
     "\(out)/SegnoMark.imageset/SegnoMark.png")
let black = rgb(0x000000)
save(segno(side: 360, palette: Palette(top: nil, bottom: nil, letter: black, dots: black), zoom: 1.3),
     "\(out)/SegnoGlyph.imageset/SegnoGlyph.png")
