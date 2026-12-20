import Foundation
import CoreGraphics
import ImageIO
// trace PNG x0 x1 ySeed win sign -> per column (step 4): y of strongest vertical lum step (sign +1: brighter below)
let a = CommandLine.arguments
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!
let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
let W = img.width, H = img.height
var buf = [UInt8](repeating: 0, count: W * H * 4)
let ctx = CGContext(data: &buf, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
func lum(_ x: Int, _ y: Int) -> Double {
  let i = (y * W + x) * 4; return 0.3 * Double(buf[i]) + 0.59 * Double(buf[i+1]) + 0.11 * Double(buf[i+2])
}
let x0 = Int(a[2])!, x1 = Int(a[3])!, win = Int(a[5])!, sgn = Double(a[6])!
var y = Double(a[4])!
for x in stride(from: x0, through: x1, by: 4) {
  var best = -1e9, by = y
  let yc = Int(y.rounded())
  for yy in max(4, yc - win)...min(H - 5, yc + win) {
    var g = 0.0
    for dx in -3...3 { let xx = min(W - 1, max(0, x + dx))
      g += (lum(xx, yy + 1) + lum(xx, yy + 2) + lum(xx, yy + 3)) - (lum(xx, yy - 1) + lum(xx, yy - 2) + lum(xx, yy - 3)) }
    let s = sgn == 0 ? abs(g) : sgn * g
    if s > best { best = s; by = Double(yy) }
  }
  y = by
  print(x, Int(by), Int(best / 21))
}
