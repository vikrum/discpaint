// discchart: reference / calibration chart discs (port of holodisc-chart, a local tool built in a HoloDisc
// checkout and never part of HoloDisc, which wrote every disc in discs/). Writes a raw DVD-R image of byte-pattern
// patches plus <out>-key.png (numbered map, viewed from the data side) and <out>-key.csv (patch → bytes), and
// <out>.json (calibration used).
//
//   discchart --out chart.iso [--layout squares|rings|gauge] [--patch-mm 10] [--gutter-mm 1] [--spoke-mm 1.5]
//             [--zero-mark wide|double] [--sweep stride|fill] [--key-size PX] [--band-mm 1] [--gutter-byte AA]
//             [--spoke-byte 44] [--a-byte 44] [--b-byte 00] [--mark-step-mm 5] [--mark-mm 0.6]
//             [--media NAME[@ID] | --r0 MM --r1 MM] [--alt-r0 MM --alt-r1 MM]
//   discchart media

import CoreGraphics
import CoreText
import DiscKit
import Foundation

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: discchart --out FILE.iso [--layout squares|rings|gauge] [--patch-mm 10] [--gutter-mm 1] [--spoke-mm 1.5]
                     [--zero-mark wide|double] [--band-mm 1] [--gutter-byte AA] [--spoke-byte 44]
                     [--a-byte 44] [--b-byte 00] [--mark-step-mm 5] [--mark-mm 0.6]
                     [--sweep stride|fill]  (fill: keep the stride bytes, add the single bytes they skip)
                     [--key-size PX]  (key PNG size; default 2400, scaled up for patches under 10 mm)
                     [--media NAME[@ID] | --r0 MM --r1 MM]   (default: calibrations/media.json default stock)
                     [--alt-r0 MM --alt-r1 MM]  (gauge sign test: geometry for bands 30–35, 40–45, 50–55 mm)
           discchart media

    """.utf8))
    exit(2)
}

var argv = Array(CommandLine.arguments.dropFirst())
if argv.isEmpty || argv.contains("-h") || argv.contains("--help") { usage() }
if argv.first == "media" {
    do { print(try Media.listing(), terminator: "") } catch { fail(error.localizedDescription) }
    exit(0)
}
let opt = Options(argv, known: ["out", "layout", "patch-mm", "gutter-mm", "spoke-mm", "zero-mark", "sweep", "key-size", "band-mm", "gutter-byte",
                                "spoke-byte", "a-byte", "b-byte", "mark-step-mm", "mark-mm", "media", "r0", "r1",
                                "alt-r0", "alt-r1"], usage: usage)

struct Config {
    var out = opt["out"] ?? "chart.iso"
    var layout = opt["layout"] ?? "squares"
    var patchMm = opt.double("patch-mm", 10)
    var gutterMm = opt.double("gutter-mm", 1)
    var spokeMm = opt.double("spoke-mm", 1.5)
    /// 0 deg index mark: "wide" = one double-width spoke; "double" = the same footprint split into
    /// line | gutter | line thirds, so the patch layout (and numbering) is unchanged.
    var zeroMark = opt["zero-mark"] ?? "wide"
    /// Single-byte patches after the base list: "stride" = evenly spaced bytes (every 10 mm disc so far);
    /// "fill" = the same stride bytes plus the bytes they skip, spread evenly, all in ascending order.
    var sweep = opt["sweep"] ?? "stride"
    var bandMm = opt.double("band-mm", 1)
    var gutterByte = opt.byte("gutter-byte", 0xAA)
    var spokeByte = opt.byte("spoke-byte", 0x44)
    var aByte = opt.byte("a-byte", 0x44)
    var bByte = opt.byte("b-byte", 0x00)
    var markStepMm = opt.double("mark-step-mm", 5)
    var markMm = opt.double("mark-mm", 0.6)
    /// Key PNG size; the frame is always 124 mm, so smaller patches get a bigger image to keep labels legible.
    var keySize = Int(opt.double("key-size", (2400 * max(1, 10 / opt.double("patch-mm", 10)) / 2).rounded() * 2))
}
let o = Config()
if !["squares", "rings", "gauge"].contains(o.layout) || !["wide", "double"].contains(o.zeroMark)
    || !["stride", "fill"].contains(o.sweep) || o.keySize < 200 { usage() }

// MARK: Patterns

struct Pattern { let bytes: [UInt8]; let note: String }

/// HoloDisc's carriers, DVD ladder and sculpted rungs (HoloDiscCore BDOptics.swift, DVDChannel.swift,
/// TiltAnimationSolver.swift; Apache-2.0), de-duplicated, exactly as holodisc-chart listed them.
let basePatterns: [Pattern] = [
    Pattern(bytes: [0xAA], note: "app filler (BD dark)"),
    Pattern(bytes: [0x44], note: "app bright6T"),
    Pattern(bytes: [0x11], note: "app pure6T"),
    Pattern(bytes: [0x09], note: "app lowDensity"),
    Pattern(bytes: [0x00], note: "DVD ladder"),
    Pattern(bytes: [0x01], note: "DVD ladder"),
    Pattern(bytes: [0x33], note: "DVD ladder"),
    Pattern(bytes: [0x55], note: "DVD ladder"),
    Pattern(bytes: [0x5A, 0x0D, 0x68, 0x35, 0xA0, 0xD6, 0x83], note: "sculpted 7T 3+4"),
    Pattern(bytes: [0x16], note: "sculpted 0x16"),
    Pattern(bytes: [0x6D, 0xB6, 0xDB], note: "sculpted 9T 4+5"),
    Pattern(bytes: [0x46, 0xD1, 0xB4, 0x6D, 0x1B], note: "sculpted 10T 5+5"),
    Pattern(bytes: [0x0A, 0xC2, 0xB1, 0x11, 0x11], note: "sculpted 13T 6+7+8"),
    Pattern(bytes: [0x0A, 0xC2, 0xB1], note: "sculpted 14T 6+7+8"),
    Pattern(bytes: [0x0A, 0xC2, 0xB0, 0xAC, 0x2B], note: "sculpted 15T 7+8"),
    Pattern(bytes: [0x0B, 0x72], note: "sculpted 0x0B 0x72"),
]

/// The base list, then evenly spaced single bytes.
func patterns(count: Int) -> [Pattern] {
    var list = basePatterns
    var seen = Set(list.map(\.bytes))
    let remaining = max(0, count - list.count)
    if remaining > 0 {
        let stride = max(1, 256 / remaining)
        var step = 0
        while list.count < count && step < 256 {
            let b = [UInt8((step * stride + stride / 2) & 0xFF)]
            if seen.insert(b).inserted { list.append(Pattern(bytes: b, note: "byte sweep")) }
            step += 1
        }
        var b = 0
        while list.count < count && b < 256 {
            if seen.insert([UInt8(b)]).inserted { list.append(Pattern(bytes: [UInt8(b)], note: "byte sweep")) }
            b += 1
        }
    }
    return Array(list.prefix(count))
}

/// The base list, then the stride sweep of a 64-patch disc (so those bytes can be compared across discs), then
/// as many of the single bytes it skipped as fit, evenly spread. Sweep and fill bytes go in ascending order.
func fillPatterns(count: Int) -> [Pattern] {
    let room = max(0, count - basePatterns.count)
    let stride = patterns(count: 64).dropFirst(basePatterns.count).map { $0.bytes[0] }.prefix(room)
    var used = Set(basePatterns.filter { $0.bytes.count == 1 }.map { $0.bytes[0] }).union(stride)
    let missing = (0...255).map(UInt8.init).filter { !used.contains($0) }
    let extra = min(missing.count, room - stride.count)
    var fill = Set<UInt8>()
    for i in 0..<max(0, extra) { fill.insert(missing[(2 * i + 1) * missing.count / (2 * extra)]) }
    used.formUnion(fill)
    let sweep = (Set(stride).union(fill)).sorted().map { Pattern(bytes: [$0], note: fill.contains($0) ? "byte fill" : "byte sweep") }
    return Array((basePatterns + sweep).prefix(count))
}

// MARK: Layout

struct Patch { let index: Int; let rIn: Double; let rOut: Double; let thetaLo: Double; let thetaHi: Double }
struct Ring { let rIn: Double; let rOut: Double; let first: Int; let perQuadrant: [Int]; let arcPitch: Double; let startArc: [Double] }

struct Layout {
    var patches: [Patch] = []
    var rings: [Ring] = []
    var spokeAngles: [Double] = []
    var spokeHalfWidths: [Double] = []
    var markRadii: [Double] = []

    init() {
        let rIn0 = DVD.nominalInnerRadiusMm + 0.5, rEnd = DVD.nominalOuterRadiusMm - 0.3
        if o.layout == "gauge" {
            patches = [Patch(index: 0, rIn: rIn0, rOut: rEnd, thetaLo: 0, thetaHi: .pi),
                       Patch(index: 1, rIn: rIn0, rOut: rEnd, thetaLo: .pi, thetaHi: 2 * .pi)]
            rings = [Ring(rIn: rIn0, rOut: rEnd, first: 0, perQuadrant: [], arcPitch: 0, startArc: [])]
            markRadii = Array(stride(from: (rIn0 / o.markStepMm).rounded(.up) * o.markStepMm, through: rEnd, by: o.markStepMm))
            return
        }
        spokeAngles = [0, .pi / 2, .pi, 3 * .pi / 2]
        spokeHalfWidths = [o.spokeMm, o.spokeMm / 2, o.spokeMm / 2, o.spokeMm / 2]
        let radialSize = o.layout == "squares" ? o.patchMm : o.bandMm
        var r = rIn0
        while r + radialSize <= rEnd + 1e-9 {
            let rIn = r, rOut = r + radialSize, rMid = (rIn + rOut) / 2
            let first = patches.count
            var perQ: [Int] = [], starts: [Double] = []
            if o.layout == "squares" {
                let pitch = o.patchMm + o.gutterMm
                for q in 0..<4 {
                    let qStart = Double(q) * .pi / 2
                    let usable = (.pi / 2) * rMid - spokeHalfWidths[q] - spokeHalfWidths[(q + 1) % 4] - o.gutterMm
                    let n = max(0, Int((usable + o.gutterMm) / pitch))
                    let slack = usable - (Double(n) * pitch - o.gutterMm)
                    let startArc = qStart * rMid + spokeHalfWidths[q] + o.gutterMm / 2 + slack / 2
                    perQ.append(n)
                    starts.append(startArc)
                    for k in 0..<n {
                        let a0 = startArc + Double(k) * pitch
                        patches.append(Patch(index: patches.count, rIn: rIn, rOut: rOut, thetaLo: a0 / rMid, thetaHi: (a0 + o.patchMm) / rMid))
                    }
                }
                rings.append(Ring(rIn: rIn, rOut: rOut, first: first, perQuadrant: perQ, arcPitch: pitch, startArc: starts))
            } else {
                patches.append(Patch(index: patches.count, rIn: rIn, rOut: rOut, thetaLo: 0, thetaHi: 2 * .pi))
                rings.append(Ring(rIn: rIn, rOut: rOut, first: first, perQuadrant: [], arcPitch: 0, startArc: []))
            }
            r = rOut + o.gutterMm
        }
    }

    /// -1 gutter, -2 spoke, else patch index.
    @inline(__always)
    func classify(r: Double, theta t: Double) -> Int {
        if o.layout == "gauge" {
            guard let ring = rings.first, r >= ring.rIn, r < ring.rOut else { return -1 }
            for m in markRadii where abs(r - m) < o.markMm / 2 { return -1 }
            return t < .pi ? 0 : 1
        }
        for s in 0..<4 {
            var d = abs(t - spokeAngles[s])
            if d > .pi { d = 2 * .pi - d }
            let x = d * r
            if x < spokeHalfWidths[s] {
                // Double index mark: the middle third is gutter.
                if s == 0 && o.zeroMark == "double" && x < spokeHalfWidths[s] / 3 { return -1 }
                return -2
            }
        }
        for ring in rings where r >= ring.rIn && r < ring.rOut {
            if o.layout == "rings" { return ring.first }
            let rMid = (ring.rIn + ring.rOut) / 2
            let q = min(3, Int(t / (.pi / 2)))
            let arc = t * rMid - ring.startArc[q]
            guard arc >= 0 else { return -1 }
            let k = Int(arc / ring.arcPitch)
            guard k < ring.perQuadrant[q], arc - Double(k) * ring.arcPitch < o.patchMm else { return -1 }
            var idx = ring.first
            for qq in 0..<q { idx += ring.perQuadrant[qq] }
            return idx + k
        }
        return -1
    }
}

// MARK: Main

let layout = Layout()
let pats = o.layout == "gauge"
    ? [Pattern(bytes: [o.aByte], note: "half A (0-180 deg)"), Pattern(bytes: [o.bByte], note: "half B (180-360 deg)")]
    : o.sweep == "fill" ? fillPatterns(count: layout.patches.count) : patterns(count: layout.patches.count)
if pats.count < layout.patches.count {
    fail("\(layout.patches.count) patches but only \(pats.count) distinct patterns; use bigger patches or wider gutters")
}
let geometry = opt.geometry()
let spiral = geometry.spiral
print(String(format: "geometry %@: r0 %.9f mm, r1 %.9f mm, pitch %.6f µm", geometry.label, spiral.r0, spiral.r1, spiral.trackPitchUm))
if (opt["alt-r0"] == nil) != (opt["alt-r1"] == nil) { usage() }
let alt: Spiral? = opt.double("alt-r0").flatMap { a0 in opt.double("alt-r1").map { Spiral(r0: a0, r1: $0) } }
if let alt {
    print(String(format: "alt geometry (bands 30–35, 40–45, 50–55 mm) r0 %.9f mm, r1 %.9f mm, pitch %.6f µm", alt.r0, alt.r1, alt.trackPitchUm))
}
print("\(layout.patches.count) patches (\(o.layout)), \(DVD.sectorsPerLayer) sectors → \(o.out)")

let patternBytes = pats.map(\.bytes)
let alternate: ((Double) -> Spiral?)? = alt.map { a in { r in Int(((r - 25) / 5).rounded(.down)) & 1 == 1 ? a : nil } }
do {
    try ISOWriter.write(to: o.out) { cluster, dst in
        forEachPlacedByte(cluster: cluster, spiral: spiral, alternate: alternate) { i, r, t in
            let v: UInt8
            switch layout.classify(r: r, theta: t) {
            case -2: v = o.spokeByte
            case -1: v = o.gutterByte
            case let cls:
                let p = patternBytes[cls]
                v = p.count == 1 ? p[0] : p[(i & 2047) % p.count]
            }
            dst[i] = v
        }
    }
} catch { fail("writing \(o.out): \(error.localizedDescription)") }

let stem = (o.out as NSString).deletingPathExtension
var csv = "patch,bytes_hex,note,r_in_mm,r_out_mm,angle_from_deg,angle_to_deg\n"
for p in layout.patches {
    csv += String(format: "%d,%@,%@,%.2f,%.2f,%.1f,%.1f\n", p.index, hex(pats[p.index].bytes, separator: " "), pats[p.index].note,
                  p.rIn, p.rOut, p.thetaLo * 180 / .pi, p.thetaHi * 180 / .pi)
}
if !layout.markRadii.isEmpty {
    csv += "marker_rings_mm," + layout.markRadii.map { String(format: "%.1f", $0) }.joined(separator: " ") + ",,,,,\n"
}
csv += String(format: "geometry,r0 %.9f,r1 %.9f,,,,\n", spiral.r0, spiral.r1)
if let alt { csv += String(format: "alt_geometry_bands_30-35_40-45_50-55,r0 %.9f,r1 %.9f,,,,\n", alt.r0, alt.r1) }
let zeroNote = o.zeroMark == "double" ? "0 deg double line" : "0 deg double width"
csv += String(format: "gutter,%02X,gutter,,,,\nspokes,%02X,0/90/180/270 deg (%@),,,,\n", o.gutterByte, o.spokeByte, zeroNote)
do {
    try csv.write(toFile: stem + "-key.csv", atomically: true, encoding: .utf8)
    try pngData(drawKey()).write(to: URL(fileURLWithPath: stem + "-key.png"))
} catch { fail("writing key: \(error.localizedDescription)") }
var extra: [String: Any] = ["layout": o.layout, "zero_mark": o.zeroMark, "patches": layout.patches.count, "sweep": o.sweep]
if o.layout == "squares" { extra["patch_mm"] = o.patchMm; extra["gutter_mm"] = o.gutterMm }
if let alt { extra["alt_r0_mm"] = alt.r0; extra["alt_r1_mm"] = alt.r1 }
writeRecord(iso: o.out, tool: "discchart", geometry: geometry, extra: extra)
print("wrote \(o.out), \(stem)-key.png, \(stem)-key.csv")

// MARK: Key image

func drawKey() -> CGImage {
    let size = o.keySize, extent = 124.0
    let scale = Double(size) / extent
    // g: scale of frame-level text and lines (1 at 2400 px). ls: patch labels, sized to the patch (1 for 10 mm at 2400 px).
    let g = Double(size) / 2400
    let ls = o.layout == "squares" ? o.patchMm * scale / (10 * 2400 / extent) : g
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
    let c = CGPoint(x: Double(size) / 2, y: Double(size) / 2)
    // CG origin is bottom-left (y up): θ counter-clockwise on screen, data advancing clockwise.
    func pt(_ r: Double, _ t: Double) -> CGPoint { CGPoint(x: c.x + r * cos(t) * scale, y: c.y + r * sin(t) * scale) }

    ctx.setStrokeColor(CGColor(gray: 0.6, alpha: 1)); ctx.setLineWidth(2 * g)
    for r in [60.0, 24.0, 58.0, 7.5] {
        ctx.strokeEllipse(in: CGRect(x: c.x - r * scale, y: c.y - r * scale, width: 2 * r * scale, height: 2 * r * scale))
    }
    func sector(_ rIn: Double, _ rOut: Double, _ t0: Double, _ t1: Double) -> CGPath {
        let p = CGMutablePath()
        p.addArc(center: c, radius: rOut * scale, startAngle: t0, endAngle: t1, clockwise: false)
        p.addArc(center: c, radius: rIn * scale, startAngle: t1, endAngle: t0, clockwise: true)
        p.closeSubpath()
        return p
    }
    for p in layout.patches {
        let hue = Double(p.index) / Double(max(1, layout.patches.count))
        let col = CGColor(red: 0.55 + 0.4 * cos(2 * .pi * hue), green: 0.55 + 0.4 * cos(2 * .pi * (hue - 1.0 / 3)),
                          blue: 0.55 + 0.4 * cos(2 * .pi * (hue - 2.0 / 3)), alpha: 0.55)
        ctx.setFillColor(col)
        ctx.addPath(sector(p.rIn, p.rOut, p.thetaLo, p.thetaHi)); ctx.fillPath()
        ctx.setStrokeColor(CGColor(gray: 0.2, alpha: 1)); ctx.setLineWidth(1.5 * g)
        ctx.addPath(sector(p.rIn, p.rOut, p.thetaLo, p.thetaHi)); ctx.strokePath()
    }
    func text(_ s: String, at p: CGPoint, size points: CGFloat, bold: Bool = false, scaled k: Double? = nil) {
        let size = points * (k ?? g)
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attr = NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ])
        let line = CTLineCreateWithAttributedString(attr)
        let w = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.textPosition = CGPoint(x: p.x - w / 2, y: p.y - size / 3)
        CTLineDraw(line, ctx)
    }
    ctx.setStrokeColor(CGColor(gray: 0.05, alpha: 1)); ctx.setLineWidth(o.markMm * scale)
    for r in layout.markRadii {
        ctx.strokeEllipse(in: CGRect(x: c.x - r * scale, y: c.y - r * scale, width: 2 * r * scale, height: 2 * r * scale))
        text(String(format: "%.0f mm", r), at: pt(r, .pi / 2 + 0.02 * 60 / r), size: 16, bold: true)
    }
    ctx.setFillColor(CGColor(red: 0.85, green: 0.1, blue: 0.1, alpha: 0.85))
    for (s, a) in layout.spokeAngles.enumerated() {
        let hw = layout.spokeHalfWidths[s]
        let path = CGMutablePath()
        let n = CGPoint(x: -sin(a), y: cos(a))
        let p0 = pt(24, a), p1 = pt(58, a)
        let bands: [(Double, Double)] = s == 0 && o.zeroMark == "double" ? [(-hw, -hw / 3), (hw / 3, hw)] : [(-hw, hw)]
        for (lo, hi) in bands {
            func at(_ p: CGPoint, _ d: Double) -> CGPoint { CGPoint(x: p.x + n.x * d * scale, y: p.y + n.y * d * scale) }
            path.addLines(between: [at(p0, lo), at(p1, lo), at(p1, hi), at(p0, hi)])
            path.closeSubpath()
        }
        ctx.addPath(path); ctx.fillPath()
    }
    for p in layout.patches {
        let rm = (p.rIn + p.rOut) / 2
        let tm = o.layout == "rings" ? Double(p.index % 8) * .pi / 4 + .pi / 8 : (p.thetaLo + p.thetaHi) / 2
        let q = pt(rm, tm)
        let h = hex(pats[p.index].bytes)
        if o.layout == "rings" {
            text("\(p.index):\(h)", at: q, size: 13, scaled: ls)
        } else {
            text("\(p.index)", at: CGPoint(x: q.x, y: q.y + 12 * ls), size: 22, bold: true, scaled: ls)
            text(h, at: CGPoint(x: q.x, y: q.y - 14 * ls), size: h.count > 2 ? 15 : 19, scaled: ls)
        }
    }
    if o.layout == "gauge" {
        text("Half A (0°–180°)", at: pt(52, .pi / 2), size: 28, bold: true)
        text("Half B (180°–360°)", at: pt(52, 3 * .pi / 2), size: 28, bold: true)
        text("Viewed from the shiny data side. A correct geometry shows a straight split; a twist turns the split into a 2-arm spiral.",
             at: CGPoint(x: c.x, y: 40 * g), size: 22)
        text(String(format: "A %02X · B %02X · marker rings %02X every %.0f mm", o.aByte, o.bByte, o.gutterByte, o.markStepMm),
             at: CGPoint(x: c.x, y: 80 * g), size: 24)
    } else {
        text(o.zeroMark == "double" ? "0° (double line)" : "0° (double spoke)", at: CGPoint(x: pt(61, 0).x - 110 * g, y: pt(61, 0).y + 40 * g), size: 24, bold: true)
        text("Viewed from the shiny data side. Numbers increase counter-clockwise from the 0° mark; rings inner → outer.",
             at: CGPoint(x: c.x, y: 40 * g), size: 24)
        text(String(format: "gutters %02X · spokes %02X · %@ · patch %g mm · %@%@", o.gutterByte, o.spokeByte, o.layout, o.patchMm, geometry.label,
                    o.sweep == "fill" ? " · sweep + fill bytes" : ""),
             at: CGPoint(x: c.x, y: 80 * g), size: 24)
    }
    return ctx.makeImage()!
}
