import Foundation
import CoreGraphics
import ImageIO
// profile IMG cx cy angleDeg r0px r1px halfWidthPx  -> "r lum" lines (upright full-res coords, angle 0 = +x, 90 = down)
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
let cx = Double(a[2])!, cy = Double(a[3])!, ang = Double(a[4])! * .pi / 180
let r0 = Int(a[5])!, r1 = Int(a[6])!, hw = Int(a[7])!
let dx = cos(ang), dy = sin(ang), tx = -dy, ty = dx
for r in r0...r1 {
  var s = 0.0, n = 0.0
  for k in -hw...hw {
    let x = Int((cx + Double(r) * dx + Double(k) * tx).rounded()), y = Int((cy + Double(r) * dy + Double(k) * ty).rounded())
    guard x >= 0, y >= 0, x < W, y < H else { continue }
    // CGContext memory row 0 = top when drawn this way
    let i = (y * W + x) * 4
    s += 0.3 * Double(buf[i]) + 0.59 * Double(buf[i+1]) + 0.11 * Double(buf[i+2]); n += 1
  }
  print(r, n > 0 ? String(format: "%.1f", s / n) : "nan")
}
