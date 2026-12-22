import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes 8-bit RGBA pixels to a PNG file.
func writePNG(_ px: [UInt8], _ w: Int, _ h: Int, _ path: String) {
    var data = px
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    data.withUnsafeMutableBytes { p in
        guard
            let ctx = CGContext(
                data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let img = ctx.makeImage()
        else { return }
        let url = URL(fileURLWithPath: path) as CFURL
        guard let d = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, img, nil)
        CGImageDestinationFinalize(d)
    }
}

@inline(__always) func toSRGB8(_ x: Float) -> UInt8 {
    let c = min(max(x, 0), 1)
    let s = c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    return UInt8(min(max(s * 255 + 0.5, 0), 255))
}

func logLine(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }
