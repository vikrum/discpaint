import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
// unwrap IMG cx cy a0deg a1deg rowsPerDeg r0px r1px OUT  -> x = radius (px), y = angle
let a = CommandLine.arguments
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!
let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
  kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 10000]
let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)!
let W = img.width, H = img.height
var buf = [UInt8](repeating: 0, count: W * H * 4)
let ctx = CGContext(data: &buf, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
let cx = Double(a[2])!, cy = Double(a[3])!, a0 = Double(a[4])!, a1 = Double(a[5])!, rpd = Double(a[6])!
let r0 = Int(a[7])!, r1 = Int(a[8])!
let ow = r1 - r0, oh = Int((a1 - a0) * rpd)
var out = [UInt8](repeating: 255, count: ow * oh * 4)
for j in 0..<oh {
  let t = (a0 + Double(j) / rpd) * .pi / 180
  for i in 0..<ow {
    let r = Double(r0 + i)
    let x = Int((cx + r * cos(t)).rounded()), y = Int((cy + r * sin(t)).rounded())
    guard x >= 0, y >= 0, x < W, y < H else { continue }
    for c in 0..<4 { out[(j * ow + i) * 4 + c] = buf[(y * W + x) * 4 + c] }
  }
}
let octx = CGContext(data: &out, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: ow * 4,
  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[9]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(d, octx.makeImage()!, nil); CGImageDestinationFinalize(d)
print("\(ow)x\(oh)")
