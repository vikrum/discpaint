import Foundation
import CoreGraphics
import ImageIO
// rim IMG cx cy rMin rMax -> per angle (every 2°) the outermost non-wood radius (disc edge)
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
let cx = Double(a[2])!, cy = Double(a[3])!, rMin = Int(a[4])!, rMax = Int(a[5])!
func wood(_ x: Int, _ y: Int) -> Bool? {
  guard x >= 0, y >= 0, x < W, y < H else { return nil }
  let i = (y * W + x) * 4
  let r = Int(buf[i]), g = Int(buf[i+1]), b = Int(buf[i+2])
  return r > 140 && g > 95 && r - b > 45 && g - b > 15
}
for deg in stride(from: 0, to: 360, by: 2) {
  let t = Double(deg) * .pi / 180
  var edge: Int? = nil
  var run = 0
  for r in stride(from: rMax, through: rMin, by: -1) {
    let x = Int(cx + Double(r) * cos(t)), y = Int(cy + Double(r) * sin(t))
    guard let w = wood(x, y) else { run = 0; continue }
    if w { run = 0 } else { run += 1; if run >= 12 { edge = r + 11; break } }
  }
  if let e = edge {
    let x = cx + Double(e) * cos(t), y = cy + Double(e) * sin(t)
    print(deg, e, String(format: "%.1f %.1f", x, y))
  }
}
