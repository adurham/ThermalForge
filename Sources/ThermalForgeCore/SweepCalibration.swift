//
//  SweepCalibration.swift
//  ThermalForge
//
//  Builds a Smart calibration from a `thermalforge sweep` recording, on a named sensor.
//

import Foundation

public enum SweepCalibration {

    public struct Level: Equatable {
        public let fanPct: Float
        public let equilTemp: Float
        public let samples: Int
    }

    public struct Analysis: Equatable {
        public let key: String
        public let levels: [Level]
        /// 95th percentile of the key over the idle capture (fans on Apple auto, no load).
        public let idleP95: Float?
        /// Last drift-check dwell minus the first 100 % dwell; nil when the run ended before it.
        public let drift: Float?
        public init(key: String, levels: [Level], idleP95: Float?, drift: Float?) {
            self.key = key; self.levels = levels; self.idleP95 = idleP95; self.drift = drift
        }
    }

    public enum Failure: Error, CustomStringConvertible {
        case malformed(String)
        case notEnoughLevels(Int)
        public var description: String {
            switch self {
            case .malformed(let m): return "sweep file: \(m)"
            case .notEnoughLevels(let n): return "only \(n) usable fan level(s) in the sweep; need at least 2"
            }
        }
    }

    /// Seconds at the end of each dwell that count as "the temperature at that fan level".
    public static let tailSeconds = 60.0
    public static let sampleSeconds = 2.0

    /// A fan level needs at least this many valid readings of the key in its tail.
    static let minTailSamples = 10

    public static func analyze(csv: String, key: String) throws -> Analysis {
        let lines = csv.split(whereSeparator: \.isNewline).map(String.init)
        guard let headerLine = lines.first else { throw Failure.malformed("empty") }
        let header = headerLine.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let sensorName = key
        guard let phaseIdx = header.firstIndex(of: "phase"),
              let fanIdx = header.firstIndex(of: "fan_pct"),
              let sensorCol = header.firstIndex(of: sensorName)
        else { throw Failure.malformed("missing a phase, fan_pct or \(key) column") }

        struct Row { let phase: String; let fan: String; let value: Float? }
        var rows: [Row] = []
        for line in lines.dropFirst() {
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard f.count > max(phaseIdx, fanIdx, sensorCol) else { continue }
            var v = Float(f[sensorCol])
            if let x = v, !(x > SweepMath.floorReading && x < 130) { v = nil }
            rows.append(Row(phase: f[phaseIdx], fan: f[fanIdx], value: v))
        }

        // Consecutive rows of one phase and one fan level make a dwell.
        func dwells(_ phase: String) -> [(fan: String, values: [Float?])] {
            var out: [(fan: String, values: [Float?])] = []
            for r in rows where r.phase == phase {
                if let last = out.last, last.fan == r.fan { out[out.count - 1].values.append(r.value) }
                else { out.append((r.fan, [r.value])) }
            }
            return out
        }

        let tailCount = Int(tailSeconds / sampleSeconds)
        func tailMedian(_ values: [Float?]) -> (median: Float, n: Int)? {
            let valid = values.suffix(tailCount).compactMap { $0 }
            guard valid.count >= minTailSamples, let m = SweepMath.median(valid) else { return nil }
            return (m, valid.count)
        }

        var levels: [Level] = []
        for d in dwells("sweep") {
            guard let pct = Float(d.fan), let t = tailMedian(d.values) else { continue }
            levels.append(Level(fanPct: pct, equilTemp: t.median, samples: t.n))
        }
        guard levels.count >= 2 else { throw Failure.notEnoughLevels(levels.count) }

        let idle = rows.filter { $0.phase == "idle" }.compactMap(\.value).sorted()
        let p95 = idle.isEmpty ? nil : idle[min(idle.count - 1, Int(Double(idle.count) * 0.95))]

        var drift: Float?
        if let d = dwells("drift").last, let t = tailMedian(d.values), let first = levels.first {
            drift = t.median - first.equilTemp
        }
        return Analysis(key: key, levels: levels, idleP95: p95, drift: drift)
    }

    /// 95th percentile of `key` over the idle phase of a recording, or nil if it has none. Lets a
    /// calibration take its switch-on/off points from a different recording than the sweep: the
    /// idle phase of a sweep started soon after another run reads a machine that is still cooling
    /// (2026-12-07: 40 °C where the machine idles at 52-62 °C), which would put Smart's switch-on
    /// point under the idle temperature.
    public static func idleP95(csv: String, key: String) -> Float? {
        let lines = csv.split(whereSeparator: \.isNewline).map(String.init)
        guard let headerLine = lines.first else { return nil }
        let header = headerLine.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard let phaseIdx = header.firstIndex(of: "phase"), let col = header.firstIndex(of: key) else { return nil }
        var idle: [Float] = []
        for line in lines.dropFirst() {
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard f.count > max(phaseIdx, col), f[phaseIdx] == "idle", let v = Float(f[col]),
                  v > SweepMath.floorReading, v < 130 else { continue }
            idle.append(v)
        }
        idle.sort()
        return idle.isEmpty ? nil : idle[min(idle.count - 1, Int(Double(idle.count) * 0.95))]
    }

    /// Smart's switch-on and switch-off temperatures from the idle capture: three degrees above
    /// the hottest idle readings, with the 5 °C hysteresis the profiles require.
    public static func thresholds(idleP95: Float) -> (floor: Float, stop: Float) {
        let floor = (idleP95 + 3).rounded(.up)
        return (floor, floor - 5)
    }

    public static func calibration(from analysis: Analysis, machine: String, fans: Int,
                                   maxRPM: Int, minRPM: Int, calibratedAt: String) -> CalibrationData {
        let minPct = Float(minRPM) / Float(maxRPM)
        let curve = CalibrationCurve.build(rawData: analysis.levels.map { ($0.fanPct, $0.equilTemp) }, minPct: minPct)
        let limits = analysis.idleP95.map(thresholds(idleP95:))
        return CalibrationData(machine: machine, fans: fans, maxRPM: maxRPM, minRPM: minRPM,
                               calibratedAt: calibratedAt, mode: "sweep",
                               metric: "key:\(analysis.key)",
                               floorTemp: limits?.floor, stopTemp: limits?.stop,
                               stopDwellSeconds: 60,
                               measurements: curve)
    }
}


/// Smart's guards when it reads a sensor that is not the hottest one: the hottest core's hotspot
/// can run well ahead of it, so a genuinely hot hotspot raises the control temperature.
public enum SmartGuards {
    /// A valid hotspot at or above this within the window asks for at least `raisedTo`.
    public static let hotspotRaise: Float = 95
    public static let raisedTo: Float = 80
    /// At or above this the fans go to 100 % (control temperature 100, past Smart's ceiling).
    public static let hotspotMax: Float = 105
    public static let maxedTo: Float = 100

    public static func controlTemp(base: Float, hotspotWindowMax: Float?) -> Float {
        guard let hot = hotspotWindowMax else { return base }
        if hot >= hotspotMax { return Swift.max(base, maxedTo) }
        if hot >= hotspotRaise { return Swift.max(base, raisedTo) }
        return base
    }
}
