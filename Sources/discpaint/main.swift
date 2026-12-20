// discpaint: PNG in, burnable 4.7 GB DVD-R image out.
//
//   discpaint template [--out template.png] [--size 2400] [--palette P.txt] [--swatches KEY.csv] [--media NAME[@ID]]
//                      [--style guides|box]
//   discpaint iso --image ART.png [--out ART.iso] [--palette P.txt] [--swatches KEY.csv] [--filler AA]
//                 [--media NAME[@ID] | --r0 MM --r1 MM] [--extent-mm 124]
//   discpaint print --image PRINT.png --palette P.txt [--swatches KEY.csv] [--out PRINT.iso] [--despeckle 1] [--center auto|off] [--slice auto|off]
//                   [--snap inks|nearest] [--seed N] [iso options]
//   discpaint media
//
// Image frame (same as the chart key PNGs): square, disc centre in the middle, the full width spans 124 mm,
// viewed from the shiny data side, 0 deg points right and angles go counter-clockwise. Each pixel snaps to the
// nearest palette colour and is written as that entry's carrier bytes. Transparent pixels and exactly #FF00FF /
// #2E2E2E (template guides, margins) burn as filler. Black burns as filler unless the palette maps #000000.
//
// Palette file, one entry per line:   #RRGGBB  BYTES  [note]
//   BYTES is hex (AA, 0B72, 5A0D6835...) or @N for swatch N of a chart key CSV (--swatches).

import CoreGraphics
import CoreText
import DiscKit
import Foundation

let defaultExtentMm = 124.0
let guideRGB: (UInt8, UInt8, UInt8) = (0xFF, 0x00, 0xFF)   // template guides
let marginRGB: (UInt8, UInt8, UInt8) = (0x2E, 0x2E, 0x2E)  // template grey margins (hub, rim)

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage:
      discpaint template [--out template.png] [--size 2400] [--palette P.txt] [--swatches KEY.csv] [--media NAME[@ID]]
                    [--style guides|box]   (box: only the data zone's bounding box, no guides, chips or text)
      discpaint iso --image ART.png [--out ART.iso] [--palette P.txt] [--swatches KEY.csv] [--filler AA]
                    [--media NAME[@ID] | --r0 MM --r1 MM] [--extent-mm 124]
      discpaint print --image PRINT.png --palette P.txt [--swatches KEY.csv] [--out PRINT.iso] [--despeckle 1]
                    [--center auto|off] [--slice auto|off] [--snap inks|nearest] [--seed N] [--filler AA] [--media NAME[@ID] | --r0 MM --r1 MM] [--extent-mm 124]
                    find the art's edges, slice away template leftovers, centre it, punch out the hub, trim past
                    the data zone, snap to the palette → PRINT-crimped.png + PRINT.iso
                    inks that would share a palette colour move to random unused ones (--seed; default from the image)
      discpaint media        list calibrated disc stocks (calibrations/media.json)

    Palette lines:  #RRGGBB  BYTES  [note]     BYTES = hex (AA, 0B72) or @N (swatch N of --swatches key CSV)
    Default palette: #000000 AA (dark filler), #FFFFFF 44 (bright 6T).

    """.utf8))
    exit(2)
}

// MARK: - Palette

struct PaletteEntry { let r: UInt8, g: UInt8, b: UInt8; let bytes: [UInt8]; let note: String }

func parseColor(_ s: String) -> (UInt8, UInt8, UInt8)? {
    guard s.hasPrefix("#"), s.count == 7, let v = UInt32(s.dropFirst(), radix: 16) else { return nil }
    return (UInt8(v >> 16), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF))
}

/// patch number → (bytes, note) from a chart *-key.csv.
func loadSwatches(_ path: String?) -> [Int: ([UInt8], String)] {
    guard let path else { return [:] }
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { fail("can't read \(path)") }
    var out: [Int: ([UInt8], String)] = [:]
    for line in text.split(separator: "\n").dropFirst() {
        let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 3, let n = Int(f[0]), let bytes = parseHexBytes(f[1]) else { continue }
        out[n] = (bytes, f[2])
    }
    return out
}

func loadPalette(_ path: String?, swatches: [Int: ([UInt8], String)], filler: UInt8) -> [PaletteEntry] {
    var entries: [PaletteEntry] = []
    if let path {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { fail("can't read \(path)") }
        for (n, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("//") || (line.hasPrefix("#") && parseColor(String(line.prefix(7))) == nil) { continue }
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard f.count >= 2, let c = parseColor(f[0]) else { fail("\(path):\(n + 1): expected '#RRGGBB BYTES [note]'") }
            if c == guideRGB || c == marginRGB { fail("\(path):\(n + 1): #FF00FF and #2E2E2E are reserved for the template") }
            var note = f.dropFirst(2).joined(separator: " ")
            let bytes: [UInt8]
            if f[1].hasPrefix("@") {
                guard let k = Int(f[1].dropFirst()) else { fail("\(path):\(n + 1): bad swatch '\(f[1])'") }
                guard let s = swatches[k] else { fail("\(path):\(n + 1): swatch \(k) not found (pass --swatches KEY.csv)") }
                bytes = s.0
                if note.isEmpty { note = "swatch \(k) (\(s.1))" }
            } else {
                guard let b = parseHexBytes(f[1]) else { fail("\(path):\(n + 1): bad bytes '\(f[1])'") }
                bytes = b
            }
            entries.append(PaletteEntry(r: c.0, g: c.1, b: c.2, bytes: bytes, note: note))
        }
        if entries.isEmpty { fail("\(path): no palette entries") }
    } else {
        entries = [PaletteEntry(r: 0xFF, g: 0xFF, b: 0xFF, bytes: [0x44], note: "bright 6T")]
    }
    // Black is the filler unless the palette says otherwise.
    if !entries.contains(where: { $0.r == 0 && $0.g == 0 && $0.b == 0 }) {
        entries.insert(PaletteEntry(r: 0, g: 0, b: 0, bytes: [filler], note: "filler (dark)"), at: 0)
    }
    return entries
}

// MARK: - Arguments

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first, ["template", "iso", "print", "media"].contains(command) else { usage() }
args.removeFirst()
if command == "media" {
    do { print(try Media.listing(), terminator: "") } catch { fail(error.localizedDescription) }
    exit(0)
}
let opt = Options(args, known: command == "template"
    ? ["out", "size", "palette", "swatches", "media", "r0", "r1", "filler", "style"]
    : command == "print"
    ? ["image", "out", "palette", "swatches", "filler", "media", "r0", "r1", "extent-mm", "despeckle", "center", "slice", "snap", "seed"]
    : ["image", "out", "palette", "swatches", "filler", "media", "r0", "r1", "extent-mm"], usage: usage)
let filler = opt.byte("filler", 0xAA)
let geometry = opt.geometry()
let r0 = geometry.spiral.r0, r1 = geometry.spiral.r1
let palette = loadPalette(opt["palette"], swatches: loadSwatches(opt["swatches"]), filler: filler)

// MARK: - template

func runTemplate() {
    let size = Int(opt.double("size", 2400))
    let out = opt["out"] ?? "template.png"
    let extent = defaultExtentMm
    let scale = Double(size) / extent
    let style = opt["style"] ?? "guides"
    guard ["guides", "box"].contains(style) else { usage() }
    if style == "box" {
        // Just the bounding box of the data zone (a 2·r1 square, black) on the grey margin, outlined in magenta
        // just outside it: drop the art into the box. `print` treats grey, black and magenta as background.
        let ctx = makeContext(size, size)
        ctx.setShouldAntialias(false)
        ctx.setAllowsAntialiasing(false)
        ctx.setFillColor(CGColor(srgbRed: 46 / 255, green: 46 / 255, blue: 46 / 255, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let half = (r1 * scale).rounded(), c = Double(size) / 2
        let box = CGRect(x: c - half, y: c - half, width: 2 * half, height: 2 * half)
        let w = max(1, (Double(size) / 1200).rounded())
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1))
        ctx.fill(box.insetBy(dx: -w, dy: -w))
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(box)
        writePNG(ctx.makeImage()!, out)
        print(String(format: "wrote %@ (%d×%d px, %.2f px/mm; box %d px = %.2f mm square at the centre, %@)", out, size, size, scale,
                     Int(2 * half), 2 * half / scale, geometry.label))
        return
    }
    let ctx = makeContext(size, size)
    // Crisp pixels only: guides must stay exactly #FF00FF so `iso` can ignore them.
    ctx.setShouldAntialias(false)
    ctx.setAllowsAntialiasing(false)
    ctx.setShouldSmoothFonts(false)
    let c = CGPoint(x: Double(size) / 2, y: Double(size) / 2)
    func pt(_ r: Double, _ t: Double) -> CGPoint {
        let x: Double = c.x + r * cos(t) * scale
        let y: Double = c.y + r * sin(t) * scale
        return CGPoint(x: x, y: y)
    }
    func circle(_ r: Double) -> CGRect {
        let d: Double = 2 * r * scale
        return CGRect(x: c.x - r * scale, y: c.y - r * scale, width: d, height: d)
    }
    let magenta = CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
    enum Align { case left, center, right }
    func text(_ s: String, _ p: CGPoint, _ pt: CGFloat, color: CGColor, align: Align = .left) {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, pt, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]))
        let w = CTLineGetTypographicBounds(line, nil, nil, nil)
        let dx = align == .left ? 0 : align == .center ? w / 2 : w
        ctx.textPosition = CGPoint(x: p.x - dx, y: p.y - (align == .center ? pt / 3 : 0))
        CTLineDraw(line, ctx)
    }

    let grey = CGColor(srgbRed: Double(marginRGB.0) / 255, green: Double(marginRGB.1) / 255, blue: Double(marginRGB.2) / 255, alpha: 1)
    let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    ctx.setFillColor(grey)
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

    // Legend in the corners first; the data zone painted next covers anything that spills, so it never burns.
    let mm = scale
    let top = Double(size)
    text("discpaint template · \(size) px = \(Int(extent)) mm · \(geometry.label)", CGPoint(x: 1.2 * mm, y: top - 2.2 * mm),
         CGFloat(1.2 * mm), color: white)
    text("Palette (use these exact colours):", CGPoint(x: 1.2 * mm, y: top - 4.0 * mm), CGFloat(1.0 * mm), color: white)
    let rowsPerCorner = 5
    for (i, e) in palette.enumerated() {
        let colRight = i >= rowsPerCorner
        let row = colRight ? i - rowsPerCorner : i
        if i >= 2 * rowsPerCorner {
            text("+\(palette.count - i) more in the palette file", CGPoint(x: Double(size) - 1.2 * mm, y: top - (2.2 + 1.9 * Double(rowsPerCorner)) * mm),
                 CGFloat(0.9 * mm), color: white, align: .right)
            break
        }
        let y = top - ((colRight ? 2.2 : 5.9) + 1.9 * Double(row)) * mm
        let chipX = colRight ? Double(size) - 3.8 * mm : 1.2 * mm
        let chip = CGRect(x: chipX, y: y - 0.2 * mm, width: 2.6 * mm, height: 1.4 * mm)
        ctx.setFillColor(CGColor(srgbRed: Double(e.r) / 255, green: Double(e.g) / 255, blue: Double(e.b) / 255, alpha: 1))
        ctx.fill(chip)
        ctx.setStrokeColor(white); ctx.setLineWidth(1); ctx.stroke(chip)
        let note = e.note.count > 22 ? String(e.note.prefix(21)) + "…" : e.note
        let s = String(format: "#%02X%02X%02X %@ %@", e.r, e.g, e.b, hex(e.bytes), note)
        if colRight {
            text(s, CGPoint(x: chipX - 0.6 * mm, y: y), CGFloat(0.95 * mm), color: white, align: .right)
        } else {
            text(s, CGPoint(x: chipX + 3.2 * mm, y: y), CGFloat(0.95 * mm), color: white)
        }
    }
    let notesLeft = [
        "Paint inside the black ring: data zone \(String(format: "%.2f–%.2f", r0, r1)) mm.",
        "Shiny data side up. 0° = double line, angles counter-clockwise.",
        "Hard edges only: other colours snap to the nearest palette colour.",
    ]
    let notesRight = [
        "Magenta guides, grey and transparency burn as dark filler.",
        (opt["swatches"].map { ($0 as NSString).deletingPathExtension + ".png" } ?? "discs/squares-10mm-cal4-key.png")
            + " overlays this frame (scale to the same size).",
    ]
    for (i, s) in notesLeft.enumerated() {
        text(s, CGPoint(x: 1.2 * mm, y: (1.2 + Double(notesLeft.count - 1 - i) * 1.6) * mm), CGFloat(0.95 * mm), color: white)
    }
    for (i, s) in notesRight.enumerated() {
        text(s, CGPoint(x: Double(size) - 1.2 * mm, y: (1.2 + Double(notesRight.count - 1 - i) * 1.6) * mm), CGFloat(0.95 * mm),
             color: white, align: .right)
    }

    // Writable data zone r0…r1: black (= filler). Hub and rim stay grey (never written).
    ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
    ctx.fillEllipse(in: circle(r1))
    ctx.setFillColor(grey)
    ctx.fillEllipse(in: circle(r0))

    // Guides (magenta, ignored by `iso`): rings every 5 mm, spokes every 30°, double 0° line like cal4.
    let w = max(1, Double(size) / 1200)
    ctx.setStrokeColor(magenta); ctx.setLineWidth(w)
    for r in stride(from: 25.0, through: 55.0, by: 5.0) { ctx.strokeEllipse(in: circle(r)) }
    for k in 0..<12 {
        let t = Double(k) * .pi / 6
        if k == 0 {
            for d in [-1.0, 1.0] {   // two lines 2 mm apart
                let n = CGPoint(x: -sin(t) * d * scale, y: cos(t) * d * scale)
                ctx.move(to: CGPoint(x: pt(r0, t).x + n.x, y: pt(r0, t).y + n.y))
                ctx.addLine(to: CGPoint(x: pt(r1, t).x + n.x, y: pt(r1, t).y + n.y))
            }
        } else {
            ctx.move(to: pt(r0, t)); ctx.addLine(to: pt(r1, t))
        }
        ctx.strokePath()
        text(k == 0 ? "0°" : "\(k * 30)°", pt(r1 + 1.0, t), CGFloat(1.1 * scale), color: magenta, align: .center)
    }
    for r in stride(from: 25.0, through: 55.0, by: 5.0) {
        text("\(Int(r))", pt(r + 0.5, .pi / 2 - 0.4 / r), CGFloat(1.1 * scale), color: magenta)
    }
    writePNG(ctx.makeImage()!, out)
    print("wrote \(out) (\(size)×\(size) px, \(String(format: "%.2f", scale)) px/mm, \(palette.count) palette colours, \(geometry.label))")
}

// MARK: - iso

/// One palette index per pixel (0 = filler, k+1 = palette entry k), top row first, plus data-zone statistics.
struct Quantized {
    var index: [UInt8]
    let size: Int
    let scale: Double
    let extent: Double
    var counts: [Int]
    var offPalette = 0
    var offColors: [UInt32: Int] = [:]
    /// print: exact source colour → (pixels, palette index) in the data zone.
    var sources: [UInt32: (n: Int, k: Int)] = [:]

    @inline(__always) func radius(_ x: Int, _ y: Int) -> Double {
        let dx = (Double(x) + 0.5) / scale - extent / 2, dy = (Double(y) + 0.5) / scale - extent / 2
        return (dx * dx + dy * dy).squareRoot()
    }
    @inline(__always) func inZone(_ x: Int, _ y: Int) -> Bool { let r = radius(x, y); return r >= r0 && r < r1 }
}

/// Snap every pixel to the nearest palette colour. Transparent, guide and margin pixels → filler.
/// `classify`, when given, picks the entry (0 = filler, k+1 = palette entry k) instead of the nearest palette colour.
func quantize(_ img: (w: Int, h: Int, px: [UInt8]), extent: Double, trackSources: Bool = false,
              classify: ((Int, Int, Int) -> Int)? = nil) -> Quantized {
    let size = img.w
    var q = Quantized(index: [UInt8](repeating: 0, count: size * size), size: size, scale: Double(size) / extent, extent: extent,
                      counts: [Int](repeating: 0, count: palette.count + 1))
    var cache: [UInt32: (k: Int, best: Int)] = [:]
    for y in 0..<size {
        for x in 0..<size {
            let o = (y * size + x) * 4
            let a = img.px[o + 3]
            let inZone = q.inZone(x, y)
            var k = 0
            if a >= 128 {
                // Un-premultiply.
                let r = a == 255 ? img.px[o] : UInt8(min(255, Int(img.px[o]) * 255 / Int(a)))
                let g = a == 255 ? img.px[o + 1] : UInt8(min(255, Int(img.px[o + 1]) * 255 / Int(a)))
                let b = a == 255 ? img.px[o + 2] : UInt8(min(255, Int(img.px[o + 2]) * 255 / Int(a)))
                if (r, g, b) != guideRGB && (r, g, b) != marginRGB {
                    let key = UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b)
                    var best = Int.max
                    if let hit = cache[key] {
                        (k, best) = hit
                    } else if let classify {
                        k = classify(Int(r), Int(g), Int(b)); best = 0
                        cache[key] = (k, best)
                    } else {
                        for (i, e) in palette.enumerated() {
                            let d0 = Int(r) - Int(e.r), d1 = Int(g) - Int(e.g), d2 = Int(b) - Int(e.b)
                            let d = d0 * d0 + d1 * d1 + d2 * d2
                            if d < best { best = d; k = i + 1 }
                        }
                        cache[key] = (k, best)
                    }
                    if inZone && best > 24 * 24 {
                        q.offPalette += 1
                        q.offColors[key, default: 0] += 1
                    }
                    if inZone && trackSources { q.sources[key, default: (0, k)].n += 1 }
                }
            }
            q.index[y * size + x] = UInt8(k)
            if inZone { q.counts[k] += 1 }
        }
    }
    return q
}

/// Palette share of the data zone, printed and returned for the .json record.
func reportUsage(_ q: Quantized) -> [[String: Any]] {
    let zonePixels = max(1, q.counts.reduce(0, +))
    print("image \(q.size)×\(q.size) px (\(String(format: "%.2f", q.scale)) px/mm), data zone \(zonePixels) px")
    var usage: [[String: Any]] = []
    for (i, e) in palette.enumerated() {
        let share = 100 * Double(q.counts[i + 1]) / Double(zonePixels)
        print(String(format: "  #%02X%02X%02X → %@  %5.1f%%  %@", e.r, e.g, e.b, hex(e.bytes), share, e.note))
        usage.append(["color": String(format: "#%02X%02X%02X", e.r, e.g, e.b), "bytes": hex(e.bytes), "note": e.note,
                      "percent_of_zone": String(format: "%.1f", share)])
    }
    print(String(format: "  guides/transparent → filler %02X  %5.1f%%", filler, 100 * Double(q.counts[0]) / Double(zonePixels)))
    return usage
}

/// RGBA image of the quantized pixels in palette colours (filler black); off-zone pixels get `offZone`.
func paletteImage(_ q: Quantized, offZone: (UInt8, UInt8, UInt8, UInt8)) -> CGImage {
    let size = q.size
    let pctx = makeContext(size, size)
    let rowStride = pctx.bytesPerRow
    pctx.data!.withMemoryRebound(to: UInt8.self, capacity: size * rowStride) { p in
        for y in 0..<size {
            for x in 0..<size {
                let o = y * rowStride + x * 4
                let k = Int(q.index[y * size + x])
                var (r, g, b, a): (UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 255)
                if !q.inZone(x, y) { (r, g, b, a) = offZone } else if k > 0 { let e = palette[k - 1]; (r, g, b) = (e.r, e.g, e.b) }
                p[o] = r; p[o + 1] = g; p[o + 2] = b; p[o + 3] = a
            }
        }
    }
    return pctx.makeImage()!
}

/// Write the disc image: each placed byte takes the carrier of the pixel under it.
func burn(_ q: Quantized, to out: String) {
    print(String(format: "geometry %@: r0 %.6f mm, r1 %.6f mm, pitch %.6f µm → %@", geometry.label, r0, r1,
                 geometry.spiral.trackPitchUm, out))
    let patterns: [[UInt8]] = [[filler]] + palette.map(\.bytes)
    let spiral = geometry.spiral
    let size = q.size, scale = q.scale, extent = q.extent
    do {
        try q.index.withUnsafeBufferPointer { idx in
            let idxBase = idx.baseAddress!
            try ISOWriter.write(to: out) { cluster, dst in
                forEachPlacedByte(cluster: cluster, spiral: spiral) { i, r, t in
                    let x = Int((extent / 2 + r * cos(t)) * scale)
                    let y = Int((extent / 2 - r * sin(t)) * scale)
                    let k = (x >= 0 && y >= 0 && x < size && y < size) ? Int(idxBase[y * size + x]) : 0
                    let p = patterns[k]
                    dst[i] = p.count == 1 ? p[0] : p[(i & 2047) % p.count]
                }
            }
        }
    } catch { fail("writing \(out): \(error.localizedDescription)") }
}

func runISO() {
    guard let imagePath = opt["image"] else { usage() }
    let out = opt["out"] ?? ((imagePath as NSString).deletingPathExtension + ".iso")
    let extent = opt.double("extent-mm", defaultExtentMm)
    let img = loadRGBA(imagePath)
    if img.w != img.h { fail("image must be square (got \(img.w)×\(img.h)); use the template's frame") }

    let q = quantize(img, extent: extent)
    let usage = reportUsage(q)
    let zonePixels = max(1, q.counts.reduce(0, +))
    if q.offPalette > 0 {
        print(String(format: "  warning: %d data-zone px (%.2f%%) are far from every palette colour (anti-aliasing?); they snap to the nearest",
                     q.offPalette, 100 * Double(q.offPalette) / Double(zonePixels)))
        let top = q.offColors.sorted { $0.value > $1.value }.prefix(5).map { String(format: "#%06X ×%d", $0.key, $0.value) }
        print("    most common: " + top.joined(separator: ", "))
    }

    // Preview: what each pixel will burn as, in palette colours (filler black, off-zone grey).
    let stem = (out as NSString).deletingPathExtension
    writePNG(paletteImage(q, offZone: (46, 46, 46, 255)), stem + "-preview.png")

    burn(q, to: out)
    writeRecord(iso: out, tool: "discpaint iso", geometry: geometry, extra: [
        "image": imagePath,
        "image_sha256": sha256(ofFile: imagePath) ?? "",
        "extent_mm": extent,
        "filler": String(format: "%02X", filler),
        "palette": usage,
    ])
    print("wrote \(out) (\(DVD.sectorsPerLayer) sectors) and \(stem)-preview.png")
}

// MARK: - print

/// Centre-crop a non-square image to a square.
func centreSquare(_ img: (w: Int, h: Int, px: [UInt8])) -> (w: Int, h: Int, px: [UInt8]) {
    if img.w == img.h { return img }
    let s = min(img.w, img.h), x0 = (img.w - s) / 2, y0 = (img.h - s) / 2
    var px = [UInt8](repeating: 0, count: s * s * 4)
    for y in 0..<s {
        let src = ((y + y0) * img.w + x0) * 4
        px.replaceSubrange(y * s * 4..<(y + 1) * s * 4, with: img.px[src..<src + s * 4])
    }
    return (s, s, px)
}

/// 3×3 majority filter over data-zone pixels: a pixel takes the value 5+ of its 8 neighbours share.
/// Removes isolated specks that noise in the source snaps to; leaves edges and lines 2+ px wide alone.
func despeckle(_ q: inout Quantized) -> Int {
    let n = q.size
    var out = q.index
    var changed = 0
    var tally = [Int](repeating: 0, count: palette.count + 1)
    for y in 1..<(n - 1) {
        for x in 1..<(n - 1) where q.inZone(x, y) {
            let c = Int(q.index[y * n + x])
            for i in tally.indices { tally[i] = 0 }
            for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 { tally[Int(q.index[(y + dy) * n + x + dx])] += 1 } }
            if tally[c] >= 2 { continue }
            if let (k, m) = tally.enumerated().max(by: { $0.element < $1.element }).map({ ($0.offset, $0.element) }), m >= 5, k != c {
                out[y * n + x] = UInt8(k)
                q.counts[c] -= 1; q.counts[k] += 1
                changed += 1
            }
        }
    }
    q.index = out
    return changed
}

/// The artwork's bounding box (px, top row first). Foreground = pixels that are not background: the image border's
/// most common colour (template grey, paper white…), near-black (an empty template ring, or black inside the art),
/// template magenta (and its anti-aliased shades) and transparency. Art can be several separate pieces (a ring of
/// hatching on black, say), so: the largest 8-connected blob gives a first centre, then every blob of 16+ px whose
/// centroid lies within `keepRadius` px of it counts as art. Template labels far out in the margin are dropped.
struct ArtBox { let x0: Int, y0: Int, x1: Int, y1: Int, pixels: Int, border: UInt32
    var cx: Double { Double(x0 + x1 + 1) / 2 }
    var cy: Double { Double(y0 + y1 + 1) / 2 }
    var w: Int { x1 - x0 + 1 }
    var h: Int { y1 - y0 + 1 }
}

func detectArt(_ img: (w: Int, h: Int, px: [UInt8]), keepRadius: Double) -> (box: ArtBox, keep: [Bool])? {
    let w = img.w, h = img.h
    func rgb(_ i: Int) -> (Int, Int, Int, Int) {
        let o = i * 4, a = Int(img.px[o + 3])
        guard a > 0 else { return (0, 0, 0, 0) }
        return (Int(img.px[o]) * 255 / a, Int(img.px[o + 1]) * 255 / a, Int(img.px[o + 2]) * 255 / a, a)
    }
    // Border colour: the most common colour along the edges, quantized to 4 bits a channel.
    var votes: [Int: Int] = [:]
    var sums: [Int: (Int, Int, Int, Int)] = [:]
    for i in 0..<(2 * (w + h)) {
        let (x, y) = i < w ? (i, 0) : i < 2 * w ? (i - w, h - 1) : i < 2 * w + h ? (0, i - 2 * w) : (w - 1, i - 2 * w - h)
        let (r, g, b, a) = rgb(y * w + x)
        guard a >= 128 else { continue }
        let key = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4)
        votes[key, default: 0] += 1
        let s = sums[key, default: (0, 0, 0, 0)]
        sums[key] = (s.0 + r, s.1 + g, s.2 + b, s.3 + 1)
    }
    var bg: (Int, Int, Int)? = nil
    if let top = votes.max(by: { $0.value < $1.value })?.key, let s = sums[top] { bg = (s.0 / s.3, s.1 / s.3, s.2 / s.3) }
    var fg = [Bool](repeating: false, count: w * h)
    for i in 0..<(w * h) {
        let (r, g, b, a) = rgb(i)
        if a < 128 || max(r, g, b) < 40 { continue }
        // Template magenta, also blended into black or grey by anti-aliasing: red ≈ blue, little green.
        if r > 60 && abs(r - b) * 5 < max(r, b) && g * 4 < min(r, b) { continue }
        if let bg {
            let d0 = r - bg.0, d1 = g - bg.1, d2 = b - bg.2
            if d0 * d0 + d1 * d1 + d2 * d2 < 40 * 40 { continue }
        }
        fg[i] = true
    }
    // 8-connected components.
    var label = [Int32](repeating: 0, count: w * h)
    struct Blob { let n: Int, x0: Int, y0: Int, x1: Int, y1: Int, mx: Double, my: Double }
    var blobs: [Blob] = [Blob(n: 0, x0: 0, y0: 0, x1: 0, y1: 0, mx: 0, my: 0)]   // label 0 = background
    var stack: [Int] = []
    var next: Int32 = 0
    for start in 0..<(w * h) where fg[start] && label[start] == 0 {
        next += 1
        label[start] = next
        stack.append(start)
        var n = 0, x0 = w, y0 = h, x1 = -1, y1 = -1, sx = 0, sy = 0
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            n += 1; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y); sx += x; sy += y
            for dy in -1...1 {
                let yy = y + dy
                guard yy >= 0 && yy < h else { continue }
                for dx in -1...1 {
                    let xx = x + dx
                    guard xx >= 0 && xx < w else { continue }
                    let j = yy * w + xx
                    if fg[j] && label[j] == 0 { label[j] = next; stack.append(j) }
                }
            }
        }
        blobs.append(Blob(n: n, x0: x0, y0: y0, x1: x1, y1: y1, mx: Double(sx) / Double(n) + 0.5, my: Double(sy) / Double(n) + 0.5))
    }
    guard let main = blobs.dropFirst().max(by: { $0.n < $1.n }) else { return nil }
    // Gather the pieces around the main blob's centre; once more around the gathered box's centre.
    var keepBlob = [Bool](repeating: false, count: blobs.count)
    var c = (Double(main.x0 + main.x1 + 1) / 2, Double(main.y0 + main.y1 + 1) / 2)
    var box = (x0: main.x0, y0: main.y0, x1: main.x1, y1: main.y1, n: main.n)
    for _ in 0..<2 {
        box = (w, h, -1, -1, 0)
        for (l, b) in blobs.enumerated() {
            let dx = b.mx - c.0, dy = b.my - c.1
            keepBlob[l] = l > 0 && (b.n >= 16 || b.n == main.n) && dx * dx + dy * dy <= keepRadius * keepRadius
            guard keepBlob[l] else { continue }
            box = (min(box.x0, b.x0), min(box.y0, b.y0), max(box.x1, b.x1), max(box.y1, b.y1), box.n + b.n)
        }
        c = (Double(box.x0 + box.x1 + 1) / 2, Double(box.y0 + box.y1 + 1) / 2)
    }
    let art = ArtBox(x0: box.x0, y0: box.y0, x1: box.x1, y1: box.y1, pixels: box.n,
                     border: bg.map { UInt32($0.0) << 16 | UInt32($0.1) << 8 | UInt32($0.2) } ?? 0)
    return (art, label.map { keepBlob[Int($0)] })
}

/// Move the image by whole pixels; uncovered pixels become transparent.
func shifted(_ img: (w: Int, h: Int, px: [UInt8]), dx: Int, dy: Int) -> (w: Int, h: Int, px: [UInt8]) {
    var px = [UInt8](repeating: 0, count: img.px.count)
    for y in 0..<img.h {
        let sy = y - dy
        guard sy >= 0 && sy < img.h else { continue }
        let xa = max(0, dx), xb = min(img.w, img.w + dx)
        guard xa < xb else { continue }
        let src = (sy * img.w + xa - dx) * 4
        px.replaceSubrange((y * img.w + xa) * 4..<(y * img.w + xb) * 4, with: img.px[src..<src + (xb - xa) * 4])
    }
    return (img.w, img.h, px)
}

/// A flat colour of the source print ("ink") and its share of the opaque data-zone pixels.
struct Ink { let r: Int, g: Int, b: Int; var n: Int; var k = 0 }

/// The print's dominant colours: histogram peaks (3 bits a channel, coarse so a noisy ink stays in one bin) holding
/// ≥ `minShare` of the opaque data-zone pixels, at least 48 apart and not a blend of two inks already found (within
/// 24 of the segment between them), each refined to the mean of the pixels within 24 of it.
func findInks(_ img: (w: Int, h: Int, px: [UInt8]), extent: Double, minShare: Double = 0.005) -> [Ink] {
    let size = img.w, scale = Double(size) / extent
    var bins: [Int: (n: Int, r: Int, g: Int, b: Int)] = [:]
    var colours: [UInt32: Int] = [:]
    var total = 0
    for y in 0..<size {
        let dy = (Double(y) + 0.5) / scale - extent / 2
        for x in 0..<size {
            let dx = (Double(x) + 0.5) / scale - extent / 2
            let rr = (dx * dx + dy * dy).squareRoot()
            guard rr >= r0 && rr < r1 else { continue }
            let o = (y * size + x) * 4
            guard img.px[o + 3] == 255 else { continue }
            let r = Int(img.px[o]), g = Int(img.px[o + 1]), b = Int(img.px[o + 2])
            if (r, g, b) == (0xFF, 0, 0xFF) || (r, g, b) == (0x2E, 0x2E, 0x2E) { continue }
            total += 1
            colours[UInt32(r << 16 | g << 8 | b), default: 0] += 1
            let key = (r >> 5) << 6 | (g >> 5) << 3 | (b >> 5)
            let v = bins[key, default: (0, 0, 0, 0)]
            bins[key] = (v.n + 1, v.r + r, v.g + g, v.b + b)
        }
    }
    var inks: [Ink] = []
    for (_, v) in bins.sorted(by: { $0.value.n > $1.value.n }) {
        guard Double(v.n) >= minShare * Double(max(1, total)), inks.count < 16 else { break }
        let c = (v.r / v.n, v.g / v.n, v.b / v.n)
        if inks.contains(where: { let d = ($0.r - c.0, $0.g - c.1, $0.b - c.2); return d.0 * d.0 + d.1 * d.1 + d.2 * d.2 < 48 * 48 }) { continue }
        if blendResidual(c.0, c.1, c.2, inks) < 24 * 24 { continue }
        inks.append(Ink(r: c.0, g: c.1, b: c.2, n: 0))
    }
    // Refine each ink to the mean of the colours near it.
    var acc = [(n: Int, r: Int, g: Int, b: Int)](repeating: (0, 0, 0, 0), count: inks.count)
    for (key, n) in colours {
        let r = Int(key >> 16), g = Int(key >> 8 & 0xFF), b = Int(key & 0xFF)
        for (i, ink) in inks.enumerated() {
            let d0 = r - ink.r, d1 = g - ink.g, d2 = b - ink.b
            if d0 * d0 + d1 * d1 + d2 * d2 < 24 * 24 { acc[i].n += n; acc[i].r += r * n; acc[i].g += g * n; acc[i].b += b * n; break }
        }
    }
    return inks.indices.map { i in
        acc[i].n == 0 ? inks[i] : Ink(r: acc[i].r / acc[i].n, g: acc[i].g / acc[i].n, b: acc[i].b / acc[i].n, n: acc[i].n)
    }
}

/// Squared distance from a colour to the nearest segment joining two inks (∞ with fewer than two).
func blendResidual(_ r: Int, _ g: Int, _ b: Int, _ inks: [Ink]) -> Double {
    var best = Double.infinity
    for i in 0..<inks.count {
        for j in (i + 1)..<inks.count {
            let a = inks[i], c = inks[j]
            let ux = Double(a.r - c.r), uy = Double(a.g - c.g), uz = Double(a.b - c.b)
            let px = Double(r - c.r), py = Double(g - c.g), pz = Double(b - c.b)
            let t = max(0, min(1, (px * ux + py * uy + pz * uz) / max(1, ux * ux + uy * uy + uz * uz)))
            let ex = px - t * ux, ey = py - t * uy, ez = pz - t * uz
            best = min(best, ex * ex + ey * ey + ez * ez)
        }
    }
    return best
}

/// Which ink a source colour belongs to. Near an ink → that ink. Otherwise treat it as an anti-aliased blend of the
/// two inks it lies between (smallest distance to the segment joining them) and give it to the one it's closer to,
/// so a thin pink line on cyan stays pink instead of snapping to whatever palette colour sits near the blend.
func inkIndex(_ r: Int, _ g: Int, _ b: Int, _ inks: [Ink]) -> Int {
    var near = 0, nearD = Double.infinity
    for (i, k) in inks.enumerated() {
        let d = Double((r - k.r) * (r - k.r) + (g - k.g) * (g - k.g) + (b - k.b) * (b - k.b))
        if d < nearD { nearD = d; near = i }
    }
    if nearD <= 20 * 20 || inks.count < 2 { return near }
    var bestI = near, bestRes = nearD
    for i in 0..<inks.count {
        for j in (i + 1)..<inks.count {
            let a = inks[i], c = inks[j]
            let ux = Double(a.r - c.r), uy = Double(a.g - c.g), uz = Double(a.b - c.b)
            let px = Double(r - c.r), py = Double(g - c.g), pz = Double(b - c.b)
            let t = max(0, min(1, (px * ux + py * uy + pz * uz) / max(1, ux * ux + uy * uy + uz * uz)))
            let ex = px - t * ux, ey = py - t * uy, ez = pz - t * uz
            let res = ex * ex + ey * ey + ez * ez
            if res < bestRes { bestRes = res; bestI = t >= 0.5 ? i : j }
        }
    }
    return bestI
}

/// Nearest palette entry (0 = filler black when the palette doesn't map #000000, else k+1).
func nearestEntry(_ r: Int, _ g: Int, _ b: Int) -> Int {
    var k = 0, best = Int.max
    for (i, e) in palette.enumerated() {
        let d0 = r - Int(e.r), d1 = g - Int(e.g), d2 = b - Int(e.b)
        let d = d0 * d0 + d1 * d1 + d2 * d2
        if d < best { best = d; k = i + 1 }
    }
    return k
}

/// Small seeded generator (SplitMix64), so "random" ink picks repeat for the same image and seed.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Inks that snapped to the same palette entry would burn the same. In each such group the ink closest in colour to
/// the entry keeps it; the others (largest first) each take a random palette entry no ink uses yet. The dark filler
/// is never handed out and filler groups are left alone. Once the unused entries run out, the rest keep colliding.
/// Returns (ink index, entry it was moved off) for every move.
func spreadCollisions(_ inks: inout [Ink], rng: inout SplitMix64) -> [(ink: Int, from: Int)] {
    func isFiller(_ k: Int) -> Bool { k == 0 || palette[k - 1].bytes == [filler] }
    func dist(_ i: Int, _ k: Int) -> Int {
        let e = palette[k - 1], d0 = inks[i].r - Int(e.r), d1 = inks[i].g - Int(e.g), d2 = inks[i].b - Int(e.b)
        return d0 * d0 + d1 * d1 + d2 * d2
    }
    var unused = (1...palette.count).filter { k in !isFiller(k) && !inks.contains { $0.k == k } }
    let groups = Dictionary(grouping: inks.indices, by: { inks[$0].k })
        .filter { $0.value.count > 1 && !isFiller($0.key) }
        .map { (k: $0.key, members: $0.value, n: $0.value.reduce(0) { $0 + inks[$1].n }) }
        .sorted { ($0.n, -$0.k) > ($1.n, -$1.k) }   // biggest collisions pick first; fixed order for a fixed seed
    var moves: [(ink: Int, from: Int)] = []
    for g in groups {
        let ranked = g.members.sorted { (dist($0, g.k), -inks[$0].n, $0) < (dist($1, g.k), -inks[$1].n, $1) }
        for i in ranked.dropFirst().sorted(by: { (inks[$0].n, -$0) > (inks[$1].n, -$1) }) {
            guard !unused.isEmpty else { return moves }
            inks[i].k = unused.remove(at: Int.random(in: 0..<unused.count, using: &rng))
            moves.append((i, g.k))
        }
    }
    return moves
}

func runPrint() {
    guard let imagePath = opt["image"] else { usage() }
    guard opt["palette"] != nil else { fail("print needs --palette (and --swatches if it uses @N)") }
    let out = opt["out"] ?? ((imagePath as NSString).deletingPathExtension + ".iso")
    let stem = (out as NSString).deletingPathExtension
    let extent = opt.double("extent-mm", defaultExtentMm)
    let passes = Int(opt.double("despeckle", 1))
    let centre = opt["center"] ?? "auto", slice = opt["slice"] ?? "auto", snap = opt["snap"] ?? "inks"
    guard ["auto", "off"].contains(centre), ["auto", "off"].contains(slice), ["inks", "nearest"].contains(snap) else { usage() }
    var raw = loadRGBA(imagePath)
    var art: ArtBox? = nil
    var shift = (dx: 0, dy: 0)
    var sliced = 0
    if centre == "auto" || slice == "auto", let found = detectArt(raw, keepRadius: (r1 + 1) * Double(min(raw.w, raw.h)) / extent) {
        art = found.box
        // Slice: everything that isn't the art blob (template black ring, magenta guides and labels, margins)
        // becomes transparent, so it burns as filler and can't snap to a palette colour.
        if slice == "auto" {
            for i in 0..<(raw.w * raw.h) where !found.keep[i] && raw.px[i * 4 + 3] != 0 {
                raw.px.replaceSubrange(i * 4..<i * 4 + 4, with: [0, 0, 0, 0])
                sliced += 1
            }
        }
        // Centre: move the art's bounding-box centre to the image centre (the disc centre), before any cropping.
        if centre == "auto" {
            // Round halves the same way at any offset, so art placed anywhere lands on the same pixels.
            shift = (Int((Double(raw.w) / 2 - found.box.cx + 0.5).rounded(.down)), Int((Double(raw.h) / 2 - found.box.cy + 0.5).rounded(.down)))
            if shift != (0, 0) { raw = shifted(raw, dx: shift.dx, dy: shift.dy) }
        }
    }
    let img = centreSquare(raw)
    if raw.w != raw.h { print("cropped \(raw.w)×\(raw.h) to the centre \(img.w)×\(img.h)") }
    let scale = Double(img.w) / extent
    if let a = art {
        print(String(format: "art edges: x %d–%d, y %d–%d px (%.1f × %.1f mm, centre %.1f, %.1f px; border colour #%06X)",
                     a.x0, a.x1, a.y0, a.y1, Double(a.w) / scale, Double(a.h) / scale, a.cx, a.cy, a.border))
        if slice == "auto" {
            print(String(format: "  sliced %d px outside the art (template ring, guides, labels, margins) → transparent", sliced))
        }
        if centre == "off" {
            print("  not centred (--center off)")
        } else {
            print(shift == (0, 0) ? "  already centred"
              : String(format: "  shifted %+d, %+d px (%+.2f, %+.2f mm) to centre it", shift.dx, shift.dy,
                       Double(shift.dx) / scale, Double(shift.dy) / scale))
        }
        let rArt = Double(max(a.w, a.h)) / 2 / scale
        if rArt < r1 - 0.5 {
            print(String(format: "  note: art radius %.1f mm < data zone %.1f mm; the outer %.1f mm burns as filler", rArt, r1, r1 - rArt))
        }
    } else if centre == "auto" || slice == "auto" {
        print("art edges: nothing found; not moved or sliced")
    }
    print(String(format: "punch r < %.2f mm, trim r ≥ %.2f mm (%.1f–%.1f px from centre at %.2f px/mm)", r0, r1, r0 * scale, r1 * scale, scale))

    func entryName(_ k: Int) -> String {
        guard k > 0 else { return String(format: "filler %02X", filler) }
        let e = palette[k - 1]
        return String(format: "#%02X%02X%02X (%@)", e.r, e.g, e.b, hex(e.bytes))
    }
    var inks: [Ink] = []
    var moves: [(ink: Int, from: Int)] = []
    var seed: UInt64 = 0
    var q: Quantized
    if snap == "inks" {
        // Blend-aware: source pixel → ink (blends go to the nearer of their two inks) → nearest palette colour.
        inks = findInks(img, extent: extent)
        for i in inks.indices { inks[i].k = nearestEntry(inks[i].r, inks[i].g, inks[i].b) }
        if let s = opt["seed"] {
            guard let v = UInt64(s) else { fail("--seed needs a whole number ≥ 0") }
            seed = v
        } else {
            seed = UInt64(String((sha256(ofFile: imagePath) ?? "0").prefix(16)), radix: 16) ?? 0
        }
        var rng = SplitMix64(state: seed)
        moves = spreadCollisions(&inks, rng: &rng)
        let total = max(1, inks.reduce(0) { $0 + $1.n })
        print("inks (dominant source colours) → palette:")
        for (i, ink) in inks.enumerated() {
            let moved = moves.first { $0.ink == i }.map { "   (moved off \(entryName($0.from)): another ink is closer to it)" } ?? ""
            print(String(format: "  #%02X%02X%02X %5.1f%% → %@%@", ink.r, ink.g, ink.b, 100 * Double(ink.n) / Double(total), entryName(ink.k), moved))
        }
        if !moves.isEmpty {
            print("  \(moves.count) colliding ink\(moves.count == 1 ? "" : "s") moved to random unused palette colours (seed \(seed); --seed N to reroll)")
        }
        for (k, group) in Dictionary(grouping: inks, by: \.k).sorted(by: { $0.key < $1.key }) where group.count > 1 {
            print("  note: \(group.count) inks share \(entryName(k)); they'll burn the same")
        }
        q = quantize(img, extent: extent, trackSources: true) { r, g, b in inks.isEmpty ? nearestEntry(r, g, b) : inks[inkIndex(r, g, b, inks)].k }
    } else {
        q = quantize(img, extent: extent, trackSources: true)
    }
    let zonePixels = max(1, q.counts.reduce(0, +))
    print("source colours in the data zone: \(q.sources.count) distinct; most common → palette:")
    for (key, v) in q.sources.sorted(by: { $0.value.n > $1.value.n }).prefix(snap == "inks" ? 0 : 8) {
        print(String(format: "  #%06X %5.1f%%  → %@", key, 100 * Double(v.n) / Double(zonePixels), entryName(v.k)))
    }
    var cleaned = 0
    for _ in 0..<max(0, passes) {
        let c = despeckle(&q)
        cleaned += c
        if c == 0 { break }
    }
    if passes > 0 { print(String(format: "despeckle: %d px (%.3f%% of the zone) changed", cleaned, 100 * Double(cleaned) / Double(zonePixels))) }
    // Punch the hub and trim the rim for real: the ISO then matches the crimped PNG byte for byte.
    for y in 0..<q.size { for x in 0..<q.size where !q.inZone(x, y) { q.index[y * q.size + x] = 0 } }
    let usage = reportUsage(q)

    // Crimped image: palette colours only inside the data zone (filler black), punched hub and trimmed rim transparent.
    // It is a valid `discpaint iso --image` input that reproduces this ISO.
    let crimped = stem + "-crimped.png"
    writePNG(paletteImage(q, offZone: (0, 0, 0, 0)), crimped)
    print("wrote \(crimped)")

    burn(q, to: out)
    writeRecord(iso: out, tool: "discpaint print", geometry: geometry, extra: [
        "image": imagePath,
        "image_sha256": sha256(ofFile: imagePath) ?? "",
        "crimped": (crimped as NSString).lastPathComponent,
        "crimped_sha256": sha256(ofFile: crimped) ?? "",
        "extent_mm": extent,
        "center": centre,
        "art_box_px": art.map { [$0.x0, $0.y0, $0.x1, $0.y1] } ?? [],
        "shift_px": [shift.dx, shift.dy],
        "slice": slice,
        "snap": snap,
        "inks": inks.indices.map { i -> [String: Any] in
            func name(_ k: Int) -> String { k > 0 ? String(format: "#%02X%02X%02X", palette[k - 1].r, palette[k - 1].g, palette[k - 1].b) : "filler" }
            let ink = inks[i]
            var rec: [String: Any] = ["color": String(format: "#%02X%02X%02X", ink.r, ink.g, ink.b), "pixels": ink.n, "entry": name(ink.k)]
            if let m = moves.first(where: { $0.ink == i }) { rec["moved_from"] = name(m.from) }
            return rec
        },
        "ink_seed": snap == "inks" ? String(seed) : "",
        "sliced_px": sliced,
        "despeckle_passes": passes,
        "despeckled_px": cleaned,
        "filler": String(format: "%02X", filler),
        "palette_file": opt["palette"] ?? "",
        "swatches": opt["swatches"] ?? "",
        "palette": usage,
    ])
    print("wrote \(out) (\(DVD.sectorsPerLayer) sectors)")
}

switch command {
case "template": runTemplate()
case "print": runPrint()
default: runISO()
}
