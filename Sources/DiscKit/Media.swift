// Calibration registry: calibrations/media.json. See that file's "about" and calibrations/README.md.

import Foundation

public struct Calibration: Decodable, Sendable {
    public let id: String
    public let r0: Double
    public let r1: Double
    public let date: String?
    public let method: String?
    public let status: String?
}

public struct MediaStock: Decodable, Sendable {
    public let description: String
    public let format: String
    public let current: String
    public let calibrations: [Calibration]
}

public struct MediaRegistry: Decodable, Sendable {
    public let `default`: String
    public let media: [String: MediaStock]
}

/// A resolved geometry plus where it came from (recorded next to every ISO).
public struct Geometry: Sendable {
    public let spiral: Spiral
    /// "optodisc-r016@fit4", or "custom" for --r0/--r1.
    public let label: String
}

public enum Media {
    /// Finds calibrations/media.json: $DISCPAINT_CALIBRATIONS, else walking up from the current directory, else
    /// from the executable (so tools built in .build/ find the repo's copy).
    public static func registryPath() -> String? {
        if let env = ProcessInfo.processInfo.environment["DISCPAINT_CALIBRATIONS"] { return env }
        let fm = FileManager.default
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        for start in [URL(fileURLWithPath: fm.currentDirectoryPath), exe] {
            var dir = start.standardizedFileURL
            while true {
                let candidate = dir.appendingPathComponent("calibrations/media.json").path
                if fm.fileExists(atPath: candidate) { return candidate }
                let parent = dir.deletingLastPathComponent()
                if parent.path == dir.path { break }
                dir = parent
            }
        }
        return nil
    }

    public static func load(_ path: String? = nil) throws -> (MediaRegistry, String) {
        guard let p = path ?? registryPath() else {
            throw NSError(domain: "discpaint", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "calibrations/media.json not found (run inside the discpaint repo or set DISCPAINT_CALIBRATIONS)"])
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: p))
        return (try JSONDecoder().decode(MediaRegistry.self, from: data), p)
    }

    /// Resolves `--media NAME[@ID]` and `--r0/--r1` (which win). nil media = the registry default.
    public static func resolve(media: String?, r0: Double?, r1: Double?) throws -> Geometry {
        if (r0 == nil) != (r1 == nil) {
            throw NSError(domain: "discpaint", code: 2, userInfo: [NSLocalizedDescriptionKey: "--r0 and --r1 go together"])
        }
        if let r0, let r1 { return Geometry(spiral: Spiral(r0: r0, r1: r1), label: "custom") }
        let (reg, path) = try load()
        let spec = media ?? reg.default
        let parts = spec.split(separator: "@", maxSplits: 1).map(String.init)
        guard let stock = reg.media[parts[0]] else {
            throw NSError(domain: "discpaint", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "unknown media '\(parts[0])' in \(path); known: \(reg.media.keys.sorted().joined(separator: ", "))"])
        }
        guard stock.format == "dvd-r" else {
            throw NSError(domain: "discpaint", code: 4, userInfo: [NSLocalizedDescriptionKey: "media '\(parts[0])' is \(stock.format); only dvd-r is supported"])
        }
        let id = parts.count > 1 ? parts[1] : stock.current
        guard let cal = stock.calibrations.first(where: { $0.id == id }) else {
            throw NSError(domain: "discpaint", code: 5, userInfo: [NSLocalizedDescriptionKey:
                "media '\(parts[0])' has no calibration '\(id)'; known: \(stock.calibrations.map(\.id).joined(separator: ", "))"])
        }
        return Geometry(spiral: Spiral(r0: cal.r0, r1: cal.r1), label: "\(parts[0])@\(cal.id)")
    }

    /// Text for `<tool> media`.
    public static func listing() throws -> String {
        let (reg, path) = try load()
        var s = "calibrations: \(path)\n"
        for name in reg.media.keys.sorted() {
            let m = reg.media[name]!
            s += "\n\(name)\(name == reg.default ? "  (default)" : "")  [\(m.format)]  \(m.description)\n"
            for c in m.calibrations {
                let pitch = Spiral(r0: c.r0, r1: c.r1).trackPitchUm
                let id = c.id.padding(toLength: max(10, c.id.count), withPad: " ", startingAt: 0)
                s += "  \(c.id == m.current ? "*" : " ") \(id)" + String(format: " r0 %.6f  r1 %.6f  pitch %.6f um  ", c.r0, c.r1, pitch)
                    + (c.date ?? "") + "\n"
            }
        }
        s += "\n* = current; use --media NAME (current) or --media NAME@ID.\n"
        return s
    }
}
