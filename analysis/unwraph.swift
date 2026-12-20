import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
// unwraph IMG g0..g8 a0deg a1deg rowsPerDeg rMinMm rMaxMm colsPerMm OUT  (G maps disc mm -> image px)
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
let g = (2...10).map { Double(a[$0])! }
let a0 = Double(a[11])!, a1 = Double(a[12])!, rpd = Double(a[13])!
let rmin = Double(a[14])!, rmax = Double(a[15])!, cpm = Double(a[16])!
let ow = Int((rmax - rmin) * cpm), oh = Int((a1 - a0) * rpd)
var out = [UInt8](repeating: 255, count: ow * oh * 4)
for j in 0..<oh {
  let t = (a0 + Double(j) / rpd) * .pi / 180
  for i in 0..<ow {
    let r = rmin + Double(i) / cpm
    let x = r * cos(t), y = r * sin(t)
    let w = g[6] * x + g[7] * y + g[8]
    let px = Int(((g[0] * x + g[1] * y + g[2]) / w).rounded()), py = Int(((g[3] * x + g[4] * y + g[5]) / w).rounded())
    guard px >= 0, py >= 0, px < W, py < H else { continue }
    for c in 0..<4 { out[(j * ow + i) * 4 + c] = buf[(py * W + px) * 4 + c] }
  }
}
let octx = CGContext(data: &out, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: ow * 4,
  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[17]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(d, octx.makeImage()!, nil); CGImageDestinationFinalize(d)
print("\(ow)x\(oh)")
