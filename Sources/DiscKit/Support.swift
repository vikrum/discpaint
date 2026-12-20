// Small shared helpers: argument parsing, hex bytes, PNG I/O, hashing, sidecar records.

import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data("\(CommandLine.arguments.first.map { ($0 as NSString).lastPathComponent } ?? "error"): \(msg)\n".utf8))
    exit(1)
}

/// `--key value` options; `flags` are options that take no value.
public struct Options {
    public var values: [String: String] = [:]
    public var flags: Set<String> = []

    public init(_ args: [String], known: Set<String>, flags knownFlags: Set<String> = [], usage: () -> Never) {
        var a = args
        while !a.isEmpty {
            let k = a.removeFirst()
            guard k.hasPrefix("--") else { usage() }
            let name = String(k.dropFirst(2))
            if knownFlags.contains(name) { flags.insert(name); continue }
            guard known.contains(name), !a.isEmpty else {
                if !known.contains(name) { FileHandle.standardError.write(Data("unknown option \(k)\n".utf8)) }
                usage()
            }
            values[name] = a.removeFirst()
        }
    }

    public subscript(_ key: String) -> String? { values[key] }

    public func double(_ key: String) -> Double? {
        guard let v = values[key] else { return nil }
        guard let d = Double(v) else { fail("bad --\(key) '\(v)'") }
        return d
    }

    public func double(_ key: String, _ fallback: Double) -> Double { double(key) ?? fallback }

    public func byte(_ key: String, _ fallback: UInt8) -> UInt8 {
        guard let v = values[key] else { return fallback }
        guard let b = parseHexBytes(v), b.count == 1 else { fail("--\(key) takes one hex byte") }
        return b[0]
    }

    /// --media / --r0 / --r1 → geometry from calibrations/media.json.
    public func geometry() -> Geometry {
        do { return try Media.resolve(media: values["media"], r0: double("r0"), r1: double("r1")) } catch { fail(error.localizedDescription) }
    }
}

public func parseHexBytes(_ s: String) -> [UInt8]? {
    let h = s.replacingOccurrences(of: "0x", with: "").replacingOccurrences(of: " ", with: "")
    guard !h.isEmpty, h.count % 2 == 0 else { return nil }
    var out: [UInt8] = []
    var i = h.startIndex
    while i < h.endIndex {
        let j = h.index(i, offsetBy: 2)
        guard let v = UInt8(h[i..<j], radix: 16) else { return nil }
        out.append(v)
        i = j
    }
    return out
}

public func hex(_ b: [UInt8], separator: String = "") -> String { b.map { String(format: "%02X", $0) }.joined(separator: separator) }

/// RGBA8, top row first, premultiplied alpha, sRGB.
public func loadRGBA(_ path: String) -> (w: Int, h: Int, px: [UInt8]) {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fail("can't read image \(path)") }
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ok = px.withUnsafeMutableBytes { buf -> Bool in
        guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    if !ok { fail("can't decode \(path)") }
    return (w, h, px)
}

public func makeContext(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

public func pngData(_ img: CGImage) throws -> Data {
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    return out as Data
}

public func writePNG(_ img: CGImage, _ path: String) {
    do { try pngData(img).write(to: URL(fileURLWithPath: path)) } catch { fail("can't write \(path)") }
}

public func sha256(ofFile path: String) -> String? {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return nil }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// `<iso stem>.json`: what an image was made from, so any burned disc can be traced to its calibration.
public func writeRecord(iso: String, tool: String, geometry: Geometry, extra: [String: Any]) {
    var rec: [String: Any] = [
        "iso": (iso as NSString).lastPathComponent,
        "tool": tool,
        "created": ISO8601DateFormatter().string(from: Date()),
        "command": CommandLine.arguments.map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " "),
        "media": geometry.label,
        "r0_mm": geometry.spiral.r0,
        "r1_mm": geometry.spiral.r1,
        "track_pitch_um": geometry.spiral.trackPitchUm,
        "sectors": DVD.sectorsPerLayer,
    ]
    for (k, v) in extra { rec[k] = v }
    let path = (iso as NSString).deletingPathExtension + ".json"
    if let data = try? JSONSerialization.data(withJSONObject: rec, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
        try? data.write(to: URL(fileURLWithPath: path))
        print("wrote \(path)")
    }
}
