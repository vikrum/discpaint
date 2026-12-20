// discreadback: decode a DVD-R image or a burned disc back into a picture of what it carries (port of
// holodisc-readback, a local tool built in a HoloDisc checkout and never part of HoloDisc; DVD only). Undoes the
// scrambler pre-compensation, then places every byte where it sits on the track. physical.png uses the
// template/key frame (124 mm across) so it overlays the art at the same size.
//
//   discreadback (--image FILE.iso | --device /dev/rdiskN) [--out DIR] [--media NAME[@ID] | --r0 MM --r1 MM]
//                [--filler AA] [--size 2400] [--extent-mm 124] [--sectors N] [--save-raw FILE]
//
// physical.png: grey level = share of hologram bytes that are not the filler (white = all carrier, dark = filler);
// blue = sectors that look like file-system data; black = nothing read. Also read-timing.csv (slow or unreadable
// areas = weak writing) and summary.txt.

import CoreGraphics
import Darwin
import DiscKit
import Foundation

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: discreadback (--image FILE.iso | --device /dev/rdiskN) [--out DIR] [--media NAME[@ID] | --r0 MM --r1 MM]
                        [--filler AA] [--size 2400] [--extent-mm 124] [--sectors N] [--save-raw FILE]

    """.utf8))
    exit(2)
}

let opt = Options(Array(CommandLine.arguments.dropFirst()),
                  known: ["image", "device", "out", "media", "r0", "r1", "filler", "size", "extent-mm", "sectors", "save-raw"], usage: usage)
if (opt["image"] == nil) == (opt["device"] == nil) { usage() }
let path = opt["device"] ?? opt["image"]!
let outDir = opt["out"] ?? "readback-\(Int(Date().timeIntervalSince1970))"
let filler = opt.byte("filler", 0xAA)
let size = max(256, Int(opt.double("size", 2400)))
let extent = opt.double("extent-mm", 124)
let geometry = opt.geometry()
let spiral = geometry.spiral

/// A sector whose de-scrambled bytes use more distinct values than this is file-system / media data.
let hologramDistinctByteLimit = 24
/// `_IOR('d', 25, UInt64)` from <sys/disk.h>.
let DKIOCGETBLOCKCOUNT: UInt = 0x4008_6419

final class Accumulator: @unchecked Sendable {
    var holo: [UInt32], carrier: [UInt32], data: [UInt32]
    var hologramSectors = 0, dataSectors = 0
    var byteCounts = [Int](repeating: 0, count: 256)
    init() { holo = [UInt32](repeating: 0, count: size * size); carrier = holo; data = holo }

    @inline(__always)
    func add(r: Double, t: Double, h: Int, c: Int, d: Int) {
        let scale = Double(size) / extent
        let x = Int((extent / 2 + r * cos(t)) * scale)
        let y = Int((extent / 2 - r * sin(t)) * scale)
        guard x >= 0, y >= 0, x < size, y < size else { return }
        let i = y * size + x
        holo[i] &+= UInt32(h); carrier[i] &+= UInt32(c); data[i] &+= UInt32(d)
    }
}

/// Bit s set when de-scrambled sector s looks like hologram carriers.
func hologramSectorMask(_ plain: UnsafePointer<UInt8>) -> UInt32 {
    var mask: UInt32 = 0
    var seen = [Bool](repeating: false, count: 256)
    for s in 0..<DVD.sectorsPerCluster {
        for i in seen.indices { seen[i] = false }
        var distinct = 0
        let base = s * DVD.bytesPerSector
        for o in 0..<DVD.bytesPerSector {
            let v = Int(plain[base + o])
            if !seen[v] {
                seen[v] = true
                distinct += 1
                if distinct > hologramDistinctByteLimit { break }
            }
        }
        if distinct <= hologramDistinctByteLimit { mask |= 1 << UInt32(s) }
    }
    return mask
}

let fd = open(path, O_RDONLY)
guard fd >= 0 else { fail("can't open \(path): \(String(cString: strerror(errno)))") }
defer { close(fd) }
var totalSectors: Int
if opt["device"] != nil {
    var count: UInt64 = 0
    guard ioctl(fd, DKIOCGETBLOCKCOUNT, &count) == 0 else { fail("can't size \(path): \(String(cString: strerror(errno)))") }
    totalSectors = Int(count)
} else {
    var st = stat()
    guard fstat(fd, &st) == 0 else { fail("can't stat \(path)") }
    totalSectors = Int(st.st_size) / DVD.bytesPerSector
}
if let m = opt.double("sectors") { totalSectors = min(totalSectors, Int(m)) }
let totalClusters = totalSectors / DVD.sectorsPerCluster
guard totalClusters > 0 else { fail("no data in \(path)") }

do { try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true) } catch { fail("can't create \(outDir)") }
let rawOut: FileHandle? = opt["save-raw"].map {
    FileManager.default.createFile(atPath: $0, contents: nil)
    guard let h = FileHandle(forWritingAtPath: $0) else { fail("can't write \($0)") }
    return h
}
var timing = "start_lba,sectors,ms,mb_per_s,unreadable_sectors,radius_mm\n"
let workers = min(8, max(1, ProcessInfo.processInfo.activeProcessorCount))
let accs = (0..<workers).map { _ in Accumulator() }
let chunkClusters = 32
let chunkBytes = chunkClusters * DVD.bytesPerCluster
let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunkBytes, alignment: 4096)
defer { buffer.deallocate() }

print(String(format: "reading %d sectors (%d clusters) from %@, geometry %@ (r0 %.6f, r1 %.6f)", totalSectors, totalClusters, path,
             geometry.label, spiral.r0, spiral.r1))
let started = Date()
var unreadableTotal = 0
var slowest: [(ms: Double, lba: Int, radius: Double)] = []
var cluster = 0
while cluster < totalClusters {
    let n = min(chunkClusters, totalClusters - cluster)
    let bytes = n * DVD.bytesPerCluster
    let lba = cluster * DVD.sectorsPerCluster
    let t0 = Date()
    var unreadable = Set<Int>()
    if pread(fd, buffer.baseAddress, bytes, off_t(lba) * off_t(DVD.bytesPerSector)) != bytes {
        // Sector by sector, so one bad block costs only itself.
        for s in 0..<(n * DVD.sectorsPerCluster) {
            let p = buffer.baseAddress!.advanced(by: s * DVD.bytesPerSector)
            if pread(fd, p, DVD.bytesPerSector, off_t(lba + s) * off_t(DVD.bytesPerSector)) != DVD.bytesPerSector {
                memset(p, 0, DVD.bytesPerSector)
                unreadable.insert(s)
            }
        }
    }
    let ms = Date().timeIntervalSince(t0) * 1000
    try? rawOut?.write(contentsOf: Data(bytes: buffer.baseAddress!, count: bytes))
    let radius = spiral.radius(atChannelBit: Double(cluster) * DVD.channelBitsPerCluster)
    timing += String(format: "%d,%d,%.1f,%.2f,%d,%.3f\n", lba, n * DVD.sectorsPerCluster, ms,
                     Double(bytes) / 1e6 / max(ms / 1000, 1e-6), unreadable.count, radius)
    unreadableTotal += unreadable.count
    slowest.append((ms, lba, radius))
    if slowest.count > 40 { slowest.sort { $0.ms > $1.ms }; slowest.removeLast(slowest.count - 20) }

    let base = UInt(bitPattern: buffer.baseAddress!)
    let firstCluster = cluster
    let bad = unreadable
    DispatchQueue.concurrentPerform(iterations: workers) { w in
        let acc = accs[w]
        var i = w
        while i < n {
            let raw = UnsafeMutablePointer<UInt8>(bitPattern: base + UInt(i * DVD.bytesPerCluster))!
            let c = firstCluster + i
            scrambleCluster(raw, cluster: c)   // XOR again = de-scramble
            var mask = hologramSectorMask(raw)
            for s in 0..<DVD.sectorsPerCluster where bad.contains(i * DVD.sectorsPerCluster + s) { mask &= ~(1 << UInt32(s)) }
            let holo = mask.nonzeroBitCount
            acc.hologramSectors += holo
            acc.dataSectors += DVD.sectorsPerCluster - holo
            for s in 0..<DVD.sectorsPerCluster where (mask >> UInt32(s)) & 1 != 0 {
                let o = s * DVD.bytesPerSector
                for k in 0..<DVD.bytesPerSector { acc.byteCounts[Int(raw[o + k])] += 1 }
            }
            forEachPlacedByte(cluster: c, spiral: spiral) { idx, r, t in
                if (mask >> UInt32(idx >> 11)) & 1 != 0 {
                    acc.add(r: r, t: t, h: 1, c: raw[idx] != filler ? 1 : 0, d: 0)
                } else {
                    acc.add(r: r, t: t, h: 0, c: 0, d: 1)
                }
            }
            i += workers
        }
    }
    cluster += n
    if (cluster / chunkClusters) % 25 == 0 || cluster == totalClusters {
        let el = Date().timeIntervalSince(started)
        print(String(format: "  %5.1f%%  r %.1f mm  %.1f MB/s avg  %d unreadable  ~%.0f s left", Double(cluster) / Double(totalClusters) * 100,
                     radius, Double(cluster * DVD.bytesPerCluster) / 1e6 / el, unreadableTotal, el / Double(cluster) * Double(totalClusters - cluster)))
    }
}
try? rawOut?.close()
let elapsed = Date().timeIntervalSince(started)

let merged = accs[0]
for a in accs.dropFirst() {
    for i in merged.holo.indices { merged.holo[i] &+= a.holo[i]; merged.carrier[i] &+= a.carrier[i]; merged.data[i] &+= a.data[i] }
    merged.hologramSectors += a.hologramSectors
    merged.dataSectors += a.dataSectors
    for v in 0..<256 { merged.byteCounts[v] += a.byteCounts[v] }
}

let ctx = makeContext(size, size)
let rowStride = ctx.bytesPerRow
ctx.data!.withMemoryRebound(to: UInt8.self, capacity: size * rowStride) { p in
    for y in 0..<size {
        for x in 0..<size {
            let i = y * size + x, o = y * rowStride + x * 4
            let h = merged.holo[i], d = merged.data[i]
            var r: Double = 0, g: Double = 0, bl: Double = 0
            if h > 0 {
                let v = Double(merged.carrier[i]) / Double(h)
                r = 25 + 230 * v; g = r; bl = r
            } else if d > 0 {
                r = 20; g = 40; bl = 110
            }
            p[o] = UInt8(r); p[o + 1] = UInt8(g); p[o + 2] = UInt8(bl); p[o + 3] = 255
        }
    }
}
writePNG(ctx.makeImage()!, (outDir as NSString).appendingPathComponent("physical.png"))
try? timing.write(toFile: (outDir as NSString).appendingPathComponent("read-timing.csv"), atomically: true, encoding: .utf8)

let holoBytes = max(1, merged.byteCounts.reduce(0, +))
let top = merged.byteCounts.enumerated().sorted { $0.element > $1.element }.prefix(12)
    .map { String(format: "0x%02X %.2f%%", $0.offset, Double($0.element) * 100 / Double(holoBytes)) }
slowest.sort { $0.ms > $1.ms }
var summary = """
source: \(path)
geometry: \(geometry.label)  r0 \(String(format: "%.6f", spiral.r0))  r1 \(String(format: "%.6f", spiral.r1))
sectors read: \(totalSectors)  unreadable: \(unreadableTotal)
time: \(String(format: "%.1f", elapsed)) s  (\(String(format: "%.2f", Double(totalSectors * 2048) / 1e6 / elapsed)) MB/s avg)
hologram sectors: \(merged.hologramSectors)  data/file-system sectors: \(merged.dataSectors)
filler byte: \(String(format: "0x%02X", filler))
hologram byte mix: \(top.joined(separator: ", "))
slowest reads (ms @ LBA, radius):

"""
for s in slowest.prefix(10) { summary += String(format: "  %.0f ms @ %d, r %.2f mm\n", s.ms, s.lba, s.radius) }
summary += "\nphysical.png: bytes placed on the ECMA-267 track (\(Int(extent)) mm across, \(size) px; same frame as the template).\n"
try? summary.write(toFile: (outDir as NSString).appendingPathComponent("summary.txt"), atomically: true, encoding: .utf8)
print(summary)
print("wrote \(outDir)/")
