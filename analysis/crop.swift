import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
// crop IN X Y W H OUTSIZE OUT  — coordinates in the upright (EXIF-applied) full-res image
let a = CommandLine.arguments
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!
let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
  kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 10000]
let up = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)!
let x = Int(a[2])!, y = Int(a[3])!, w = Int(a[4])!, h = Int(a[5])!, out = Int(a[6])!
let c = up.cropping(to: CGRect(x: x, y: y, width: w, height: h))!
let ow = out, oh = out * h / w
let ctx = CGContext(data: nil, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: 0,
  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.interpolationQuality = .high
ctx.draw(c, in: CGRect(x: 0, y: 0, width: ow, height: oh))
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[7]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
print("upright \(up.width)x\(up.height) -> \(a[7])")
