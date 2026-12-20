import Foundation
import CoreGraphics
import ImageIO
// edge IMG cx cy a0 a1 rFrom rTo rStep smoothDeg -> per radius: angle of strongest lum transition (deg, y-down clockwise)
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
let cx = Double(a[2])!, cy = Double(a[3])!, a0 = Double(a[4])!, a1 = Double(a[5])!
let rf = Int(a[6])!, rt = Int(a[7])!, rs = Int(a[8])!, sm = Double(a[9])!
let step = 0.1
for r in stride(from: rf, through: rt, by: rs) {
  var lum: [Double] = []
  var t = a0
  while t <= a1 {
    var s = 0.0, n = 0.0
    for dr in -3...3 {   // average a few px radially
      let rr = Double(r + dr), tt = t * .pi / 180
      let x = Int((cx + rr * cos(tt)).rounded()), y = Int((cy + rr * sin(tt)).rounded())
      if x >= 0, y >= 0, x < W, y < H { let i = (y * W + x) * 4; s += 0.5 * Double(buf[i]) + 0.4 * Double(buf[i+1]) + 0.1 * Double(buf[i+2]); n += 1 }
    }
    lum.append(n > 0 ? s / n : .nan); t += step
  }
  let h = Int(sm / step / 2)
  var best = 0.0, bestT = 0.0
  for i in h..<(lum.count - h) {
    let l = lum[(i - h)..<i].reduce(0, +) / Double(h), rr = lum[i..<(i + h)].reduce(0, +) / Double(h)
    if l.isNaN || rr.isNaN { continue }
    if abs(rr - l) > abs(best) { best = rr - l; bestT = a0 + Double(i) * step }
  }
  print(r, String(format: "%.1f %.1f", bestT, best))
}
