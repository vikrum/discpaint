// ECMA-267 single-layer 4.7 GB DVD-R: constants, data scrambler, user-byte placement along the track, and the
// Archimedean spiral. Constants, scrambler, spiral solver and the per-sync-frame placement loop are derived from
// HoloDisc's HoloDiscCore (DVDChannel.swift, BDParams.swift, HybridISOWriter.swift; Apache-2.0). The ECMA-267
// user-byte → sync-frame mapping (PayloadLayout) is not in HoloDisc.
// Every tool in this package places bytes through `forEachPlacedByte`, so they all agree on where a byte lands.

import Foundation

public enum DVD {
    public static let bytesPerSector = 2048
    /// Unit of work: two 16-sector ECC blocks (64 KiB), as HoloDisc streams them.
    public static let sectorsPerCluster = 32
    public static let bytesPerCluster = 65_536
    /// What the chart discs were written with (DVD+R capacity; DVD-R holds 2,298,496).
    public static let sectorsPerLayer = 2_295_104
    public static let clustersPerLayer = sectorsPerLayer / sectorsPerCluster
    public static let firstPSN = 0x03_0000
    public static let nominalInnerRadiusMm = 24.0
    public static let nominalOuterRadiusMm = 58.0
    public static let channelBitLengthNm = 133.333_333_333_333_34
    public static let channelBitLengthMm = channelBitLengthNm * 1e-6
    /// 26 sync frames/sector x 1488 channel bits x 16 sectors per ECC block, two blocks per cluster.
    public static let channelBitsPerCluster = Double(619_008 * 2)
    public static let totalTrackLengthMm = Double(clustersPerLayer) * (Double(619_008 * 2) * channelBitLengthMm)
    public static let syncFramesPerSector = 26
    public static let recordingFrames = sectorsPerCluster * syncFramesPerSector   // 832 per cluster
}

// MARK: - Scrambler (ECMA-267 section 13.3)

private let scramblerPresets: [UInt16] = [0x0001, 0x5500, 0x0002, 0x2A00, 0x0004, 0x5400, 0x0008, 0x2800,
                                          0x0010, 0x5000, 0x0020, 0x2001, 0x0040, 0x4002, 0x0080, 0x0005]
private let keystreams: [[UInt8]] = scramblerPresets.map { preset in
    var s = UInt32(preset)
    var out = [UInt8](repeating: 0, count: DVD.bytesPerSector)
    for i in 0..<DVD.bytesPerSector {
        out[i] = UInt8(truncatingIfNeeded: s)
        for _ in 0..<8 { s = ((s << 1) | (((s >> 14) ^ (s >> 10)) & 1)) & 0x7FFF }
    }
    return out
}

/// XOR one cluster with the drive's scrambler keystream. The drive scrambles what we send, so applying this
/// before writing makes the recorded bytes equal the pattern; applying it to bytes read back recovers the pattern.
@inline(__always)
public func scrambleCluster(_ p: UnsafeMutablePointer<UInt8>, cluster: Int) {
    for s in 0..<DVD.sectorsPerCluster {
        let key = keystreams[((DVD.firstPSN + cluster * DVD.sectorsPerCluster + s) >> 4) & 0x0F]
        let o = s * DVD.bytesPerSector
        for k in 0..<DVD.bytesPerSector { p[o + k] ^= key[k] }
    }
}

// MARK: - Payload placement

public struct PayloadEntry: Sendable {
    public let payloadIndex: Int
    /// Channel-bit offset of the byte's midpoint after its sync frame's sync code.
    public let bitInFrame: Double
}

public enum PayloadLayout {
    /// Channel-bit offset of each sync frame's data field from the cluster start.
    public static let frameBaseBits: [Double] = (0..<DVD.recordingFrames).map { Double($0 * 1488 + 32) }
    /// Payload bytes of each sync frame, ascending along the track. Each 2064-byte data frame (12 header bytes +
    /// 2048 user + 4 EDC) fills 12 rows of 172 bytes; each row is recorded as two sync frames of 91 bytes.
    public static let framePayloads: [[PayloadEntry]] = {
        var frames = [[PayloadEntry]](repeating: [], count: DVD.recordingFrames)
        for i in 0..<DVD.bytesPerCluster {
            let d = 12 + (i & 2047)
            let row = d / 172, col = d % 172
            let half = col >= 91 ? 1 : 0
            let p = col - half * 91
            frames[(i >> 11) * DVD.syncFramesPerSector + row * 2 + half]
                .append(PayloadEntry(payloadIndex: i, bitInFrame: Double(p * 16 + 8)))
        }
        for f in frames.indices { frames[f].sort { $0.bitInFrame < $1.bitInFrame } }
        return frames
    }()
}

// MARK: - Spiral

public struct Spiral: Sendable, Equatable {
    public let r0: Double
    public let r1: Double
    /// Radius growth per radian (mm).
    public let b: Double

    public init(r0: Double, r1: Double) {
        self.r0 = r0
        self.r1 = r1
        var lo = 1e-15, hi = 1e-1
        for _ in 0..<80 {
            let mid = 0.5 * (lo + hi)
            if Spiral.primitive(r1, mid) - Spiral.primitive(r0, mid) > DVD.totalTrackLengthMm { lo = mid } else { hi = mid }
        }
        b = 0.5 * (lo + hi)
    }

    static func primitive(_ r: Double, _ b: Double) -> Double {
        (r * (r * r + b * b).squareRoot() + b * b * asinh(r / b)) / (2 * b)
    }

    public var trackPitchUm: Double { b * 2 * .pi * 1000 }

    /// Radius (mm) at a channel bit counted from the start of the data zone.
    @inline(__always)
    public func radius(atChannelBit bit: Double) -> Double {
        (r0 * r0 + 2 * b * bit * DVD.channelBitLengthMm).squareRoot()
    }
}

/// Calls `body(payloadIndex, radiusMm, thetaRad)` for every user byte of `cluster`. Theta is the angle on the
/// disc seen from the shiny data side, counter-clockwise from 0 deg, in [0, 2pi). This is exactly the placement
/// holodisc-chart used for the cal discs: the radius is taken once per sync frame, the angle is advanced per byte.
/// `alternate` lets a caller switch to a second spiral based on the primary radius (the gauge sign test).
@inline(__always)
public func forEachPlacedByte(cluster: Int, spiral: Spiral, alternate: ((Double) -> Spiral?)? = nil,
                              _ body: (Int, Double, Double) -> Void) {
    let L = DVD.channelBitLengthMm
    let clusterBit = Double(cluster) * DVD.channelBitsPerCluster
    for f in 0..<DVD.recordingFrames {
        let entries = PayloadLayout.framePayloads[f]
        if entries.isEmpty { continue }
        let arc0 = (clusterBit + PayloadLayout.frameBaseBits[f]) * L
        var g = spiral
        var r = (g.r0 * g.r0 + 2 * g.b * arc0).squareRoot()
        if let alternate, let alt = alternate(r) {
            g = alt
            r = (g.r0 * g.r0 + 2 * g.b * arc0).squareRoot()
        }
        var t0 = (-(r - g.r0) / g.b).truncatingRemainder(dividingBy: 2 * .pi)
        if t0 < 0 { t0 += 2 * .pi }
        let dt = -L / r
        for e in entries {
            var t = t0 + e.bitInFrame * dt
            if t < 0 { t += 2 * .pi }
            body(e.payloadIndex, r, t)
        }
    }
}

// MARK: - Writing an image

public enum ISOWriter {
    /// Writes `DVD.sectorsPerLayer` sectors to `path`. `fill(cluster, dst)` sets the 65,536 pattern bytes of one
    /// cluster; scrambling is applied afterwards. Runs clusters in parallel.
    public static func write(to path: String, fill: @escaping (Int, UnsafeMutablePointer<UInt8>) -> Void) throws {
        FileManager.default.createFile(atPath: path, contents: nil)
        guard let fh = FileHandle(forWritingAtPath: path) else { throw CocoaError(.fileWriteNoPermission) }
        defer { try? fh.close() }
        let batch = 64
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: batch * DVD.bytesPerCluster, alignment: 4096)
        defer { buffer.deallocate() }
        let base = UInt(bitPattern: buffer.baseAddress!)
        let started = Date()
        var c = 0
        while c < DVD.clustersPerLayer {
            let n = min(batch, DVD.clustersPerLayer - c)
            let first = c
            DispatchQueue.concurrentPerform(iterations: n) { i in
                let dst = UnsafeMutablePointer<UInt8>(bitPattern: base + UInt(i * DVD.bytesPerCluster))!
                fill(first + i, dst)
                scrambleCluster(dst, cluster: first + i)
            }
            try fh.write(contentsOf: Data(bytesNoCopy: buffer.baseAddress!, count: n * DVD.bytesPerCluster, deallocator: .none))
            c += n
            if (c / batch) % 200 == 0 || c == DVD.clustersPerLayer {
                print(String(format: "  %5.1f%%  %.0f s", Double(c) / Double(DVD.clustersPerLayer) * 100, Date().timeIntervalSince(started)))
            }
        }
    }
}
