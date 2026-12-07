//
//  FixedLoadSweep.swift
//  ThermalForge
//
//  Records how a machine's temperature sensors respond to the fans at a FIXED, known load,
//  for building a Smart calibration offline on a metric chosen from the data.
//
//  Why this exists: `thermalforge calibrate` finds its load by a 10-second rise-rate search on
//  the hottest sensor, then sweeps fan levels waiting for that sensor to stabilize. On a
//  MacBook Pro M4 Max the hottest key is a per-core hotspot that reads 85-94 °C at full fans
//  under ONE thread, and the per-core keys cycle between real readings, exactly 40.0 and
//  missing, so the search diverges and the sweep ends on its first level (2026-12-05, see
//  FORK.md). This sweep makes no decisions from those sensors: the load is a discrete
//  ladder, the dwell per fan level is fixed, and every key is logged for later analysis.
//
//  It runs as the USER, through the daemon: fan holds are supervised (the daemon's heartbeat
//  watchdog gives the fans back to Apple within ~15 s if this process dies) and the daemon's
//  own thermal floor stays armed. No sudo.
//

import Foundation

// MARK: - Pure helpers (unit-tested)

public enum SweepMath {
    /// Readings at or below this are the sensor's "no data" floor, not a temperature.
    public static let floorReading: Float = 40.05

    public static func median(_ values: [Float]) -> Float? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count % 2 == 1 ? s[mid] : (s[mid - 1] + s[mid]) / 2
    }

    /// The hottest valid CPU key in one snapshot (TC*/Tp*), ignoring floor and out-of-range
    /// readings; nil if the snapshot has none.
    public static func validHotspot(_ temperatures: [String: Float]) -> Float? {
        temperatures
            .filter { ($0.key.hasPrefix("TC") || $0.key.hasPrefix("Tp")) && $0.value > floorReading && $0.value < 130 }
            .values.max()
    }

    public struct LadderStep: Equatable {
        public let threads: Int
        /// Median over the step's last samples of the hottest valid CPU key.
        public let hotspotMedian: Float?
        public let worstPressure: ThermalPressureLevel
        /// Median of the calibration sensor over the same samples (nil when none was named).
        public let sensorMedian: Float?
        public init(threads: Int, hotspotMedian: Float?, worstPressure: ThermalPressureLevel, sensorMedian: Float? = nil) {
            self.threads = threads; self.hotspotMedian = hotspotMedian; self.worstPressure = worstPressure
            self.sensorMedian = sensorMedian
        }
    }

    /// The heaviest load to calibrate at: the last step, climbing in order, that kept thermal
    /// pressure nominal and the hotspot median under `hotspotLimit`. Stops at the first step
    /// that fails. nil if even the lightest step fails.
    ///
    /// With `sensorTarget` the load is chosen by what it does to the calibration sensor instead
    /// of by how hot the hottest core gets: the heaviest step whose sensor median at full fans
    /// is within `sensorSlack` of the target. Smart's table puts the minimum fan at the
    /// temperature full fans reach under the sweep load, so that temperature must sit between
    /// Smart's switch-off and switch-on points; a load that is hotter than that at full fans
    /// gives a table that keeps the fans at minimum until the machine is already hot.
    public static func selectLoad(_ steps: [LadderStep], hotspotLimit: Float,
                                  sensorTarget: Float? = nil, sensorSlack: Float = 2) -> Int? {
        var chosen: Int?
        for step in steps {
            let hot = step.hotspotMedian ?? 0
            guard step.worstPressure == .nominal && hot < hotspotLimit else { break }
            if let target = sensorTarget, (step.sensorMedian ?? 0) > target + sensorSlack { break }
            chosen = step.threads
        }
        return chosen
    }

    /// Fan levels to hold, high to low, ending at the minimum.
    public static func fanLevels(minPct: Float) -> [Float] { [1.0, 0.80, 0.60, 0.45, minPct] }
}

// MARK: - Stress

/// N busy threads of floating-point work, restartable at a different N.
final class SweepStress {
    /// `.trig` is the original dependent-chain sin/cos loop: latency-bound, so it leaves most of
    /// the floating-point units idle and barely warms a MacBook Pro M4 Pro (12 threads read
    /// 51 °C at full fans where 6 `awk` loops read 80+). `.fma` keeps eight independent SIMD
    /// accumulators busy, which is throughput-bound and much hotter per thread.
    enum Kernel { case trig, fma }

    private final class Generation { let lock = NSLock(); var alive = true }
    private var generation: Generation?

    var threadCount = 0
    let kernel: Kernel
    init(kernel: Kernel = .trig) { self.kernel = kernel }

    private static func fmaBurn(_ gen: Generation) {
        let m = SIMD4<Float>(repeating: 0.999_999)
        let c = SIMD4<Float>(repeating: 0.000_001)
        var a0 = SIMD4<Float>(repeating: 1.1), a1 = SIMD4<Float>(repeating: 1.2)
        var a2 = SIMD4<Float>(repeating: 1.3), a3 = SIMD4<Float>(repeating: 1.4)
        var a4 = SIMD4<Float>(repeating: 1.5), a5 = SIMD4<Float>(repeating: 1.6)
        var a6 = SIMD4<Float>(repeating: 1.7), a7 = SIMD4<Float>(repeating: 1.8)
        while true {
            gen.lock.lock(); let alive = gen.alive; gen.lock.unlock()
            if !alive { break }
            for _ in 0..<200_000 {
                a0 = a0 * m + c; a1 = a1 * m + c; a2 = a2 * m + c; a3 = a3 * m + c
                a4 = a4 * m + c; a5 = a5 * m + c; a6 = a6 * m + c; a7 = a7 * m + c
            }
            // Never true, but the compiler can't know, so the loop above is not optimized away.
            if (a0 + a1 + a2 + a3 + a4 + a5 + a6 + a7).sum() < -1 { print("") }
        }
    }

    func set(threads: Int) {
        stop()
        guard threads > 0 else { return }
        let gen = Generation()
        generation = gen
        threadCount = threads
        let kernel = self.kernel
        for _ in 0..<threads {
            let t = Thread {
                if kernel == .fma { Self.fmaBurn(gen); return }
                while true {
                    gen.lock.lock(); let alive = gen.alive; gen.lock.unlock()
                    if !alive { break }
                    var x: Double = 1.0
                    for i in 1...10000 { x = sin(x) * cos(Double(i)) }
                    _ = x
                }
            }
            t.qualityOfService = .userInteractive
            t.start()
        }
    }

    func stop() {
        if let gen = generation { gen.lock.lock(); gen.alive = false; gen.lock.unlock() }
        generation = nil
        threadCount = 0
    }
}

// MARK: - The sweep

public final class FixedLoadSweep {
    public struct Config {
        public var idleSeconds: Double = 60
        public var ladder: [Int] = [1, 2, 4, 8, 12]
        public var ladderSeconds: Double = 60
        /// The sensor Smart will be calibrated on, and the temperature it should read at full
        /// fans under the chosen load (see `SweepMath.selectLoad`). Both nil = the original
        /// behaviour: heaviest load under the hotspot limit.
        public var sensor: String?
        public var sensorTarget: Float?
        public var heavyKernel = false
        public var dwellSeconds: Double = 180
        public var coolSeconds: Double = 120
        public var sampleInterval: Double = 2
        /// Ladder steps must keep the hottest valid CPU key's median under this.
        public var ladderHotspotLimit: Float = 100
        /// A hotspot at or above this for `hotSeconds` of wall-clock time aborts the run.
        public var abortHotspot: Float = 105
        public var hotSeconds: Double = 5
        /// Non-nominal thermal pressure sustained this long stops the sweep descending.
        public var pressureSeconds: Double = 20
        public init() {}
    }

    public enum AbortReason: Error, CustomStringConvertible {
        case hotspot(Float)
        case pressure(ThermalPressureLevel)
        case noSensors
        case daemon(String)
        public var description: String {
            switch self {
            case .hotspot(let t): return "hotspot \(Int(t)) °C sustained"
            case .pressure(let p): return "thermal pressure \(p)"
            case .noSensors: return "no valid temperature keys"
            case .daemon(let m): return "daemon: \(m)"
            }
        }
    }

    private let fan: FanControl
    private let client: DaemonClient
    private let config: Config
    private let outURL: URL
    private let log: (String) -> Void
    private let stress: SweepStress
    private var csv: FileHandle?
    private var keys: [String] = []
    private var lastHeartbeat = Date.distantPast
    private var hotSince: Date?
    private var pressureSince: Date?
    private let iso = ISO8601DateFormatter()
    public private(set) var stoppedEarly: String?

    public init(fanControl: FanControl, client: DaemonClient = DaemonClient(), config: Config = Config(),
                outURL: URL, log: @escaping (String) -> Void) {
        self.fan = fanControl
        self.client = client
        self.config = config
        self.outURL = outURL
        self.log = log
        self.stress = SweepStress(kernel: config.heavyKernel ? .fma : .trig)
    }

    /// Always safe to call: stop the load and give the fans back.
    public func release() {
        stress.stop()
        _ = try? client.execute(.resetAuto)
        try? csv?.close()
        csv = nil
    }

    // MARK: Sampling

    private func discoverKeys() throws {
        var found = Set<String>()
        for _ in 0..<8 {
            found.formUnion(try fan.status().temperatures.keys)
            Thread.sleep(forTimeInterval: 0.5)
        }
        let ordered = found.sorted()
        self.keys = ordered
        guard keys.contains(where: { $0.hasPrefix("TC") || $0.hasPrefix("Tp") }) else { throw AbortReason.noSensors }
    }

    private func openCSV() throws {
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        csv = try FileHandle(forWritingTo: outURL)
        let header = ["ts", "phase", "fan_pct", "threads", "pressure", "fan0_rpm", "fan1_rpm", "fan_mode"] + keys
        csv?.write(Data((header.joined(separator: ",") + "\n").utf8))
    }

    private func heartbeat() {
        guard Date().timeIntervalSince(lastHeartbeat) >= 5 else { return }
        lastHeartbeat = Date()
        _ = try? client.request(DaemonRequest(verb: .heartbeat))
    }

    struct Observation {
        let temperatures: [String: Float]
        let pressure: ThermalPressureLevel
    }

    /// Hold for `seconds`, sampling every `sampleInterval`; returns what it saw. Throws on an
    /// abort condition (sustained hot hotspot, serious pressure, daemon gone).
    @discardableResult
    private func hold(_ seconds: Double, phase: String, fanPct: Float, abortOnFair: Bool = false) throws -> [Observation] {
        var seen: [Observation] = []
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            let status = try fan.status()
            let pressure = ThermalPressureLevel(ProcessInfo.processInfo.thermalState)
            seen.append(Observation(temperatures: status.temperatures, pressure: pressure))

            let rpm0 = status.fans.indices.contains(0) ? status.fans[0].actualRPM : 0
            let rpm1 = status.fans.indices.contains(1) ? status.fans[1].actualRPM : 0
            let mode = status.fans.first?.mode ?? ""
            var row = [iso.string(from: Date()), phase, String(format: "%.2f", fanPct), String(stress.threadCount),
                       String(pressure.rawValue), String(rpm0), String(rpm1), mode]
            for k in keys { row.append(status.temperatures[k].map { String(format: "%.1f", $0) } ?? "") }
            csv?.write(Data((row.joined(separator: ",") + "\n").utf8))

            heartbeat()

            // Aborts: judged on wall-clock time, so a sensor dropout can't reset the count.
            let now = Date()
            if let hot = SweepMath.validHotspot(status.temperatures), hot >= config.abortHotspot {
                if hotSince == nil { hotSince = now }
                if now.timeIntervalSince(hotSince!) >= config.hotSeconds { throw AbortReason.hotspot(hot) }
            } else if SweepMath.validHotspot(status.temperatures) != nil {
                hotSince = nil   // a real, cooler reading clears it; a dropout does not
            }
            if pressure >= .serious { throw AbortReason.pressure(pressure) }
            if pressure != .nominal {
                if pressureSince == nil { pressureSince = now }
                if abortOnFair, now.timeIntervalSince(pressureSince!) >= config.pressureSeconds {
                    throw AbortReason.pressure(pressure)
                }
            } else {
                pressureSince = nil
            }

            Thread.sleep(forTimeInterval: config.sampleInterval)
        }
        return seen
    }

    private func setFans(_ pct: Float, minRPM: Float, maxRPM: Float) throws {
        do {
            if pct >= 0.999 { try client.execute(.setMax) }
            else { try client.execute(.setRPM(Swift.max(maxRPM * pct, minRPM))) }
        } catch {
            throw AbortReason.daemon("\(error)")
        }
    }

    // MARK: Run

    /// Returns the chosen load (threads), or nil if the run stopped before the sweep.
    @discardableResult
    public func run() throws -> Int? {
        let info = try fan.fanInfo(0)
        let maxRPM = info.maxRPM > 0 ? info.maxRPM : 7826
        let minRPM = info.minRPM > 0 ? info.minRPM : 2317
        let levels = SweepMath.fanLevels(minPct: minRPM / maxRPM)
        let cores = ProcessInfo.processInfo.activeProcessorCount

        // The daemon must be there and not already holding the fans.
        var state: DaemonHoldState
        do { state = try client.readState() } catch { throw AbortReason.daemon("not reachable (\(error))") }
        // A menu bar app that was just quit leaves its supervised hold behind until the daemon's
        // heartbeat watchdog (15 s) gives the fans back; wait that out. A CLI hold is deliberate.
        var waited = 0.0
        while !state.isEmpty, state.owner == "app", waited < 30 {
            Thread.sleep(forTimeInterval: 2)
            waited += 2
            state = (try? client.readState()) ?? state
        }
        guard state.isEmpty else { throw AbortReason.daemon("a fan hold is already active (owner \(state.owner))") }

        try discoverKeys()
        try openCSV()
        log("Recording \(keys.count) temperature keys to \(outURL.path)")

        do {
            log("Idle capture, \(Int(config.idleSeconds)) s, fans on Apple auto")
            try hold(config.idleSeconds, phase: "idle", fanPct: 0)

            log("Fans to 100% for the load ladder")
            try setFans(1.0, minRPM: minRPM, maxRPM: maxRPM)
            var steps: [SweepMath.LadderStep] = []
            for threads in config.ladder where threads <= cores {
                stress.set(threads: threads)
                let step: SweepMath.LadderStep
                do {
                    let seen = try hold(config.ladderSeconds, phase: "ladder", fanPct: 1.0)
                    let tail = seen.suffix(max(seen.count / 2, 1))
                    let sensor = config.sensor
                    step = SweepMath.LadderStep(
                        threads: threads,
                        hotspotMedian: SweepMath.median(tail.compactMap { SweepMath.validHotspot($0.temperatures) }),
                        worstPressure: seen.map(\.pressure).max() ?? .nominal,
                        sensorMedian: sensor.flatMap { s in
                            SweepMath.median(tail.compactMap { o in
                                o.temperatures[s].flatMap { $0 > SweepMath.floorReading && $0 < 130 ? $0 : nil }
                            })
                        })
                } catch let reason as AbortReason {
                    // Too hot or too much pressure on a ladder step only means this load is too
                    // heavy: end the climb, let the machine recover, and use the step before.
                    switch reason {
                    case .hotspot(let t):
                        step = SweepMath.LadderStep(threads: threads, hotspotMedian: t, worstPressure: .nominal)
                    case .pressure(let p):
                        step = SweepMath.LadderStep(threads: threads, hotspotMedian: nil, worstPressure: p)
                    default:
                        throw reason
                    }
                    hotSince = nil
                    pressureSince = nil
                    log("  \(threads) thread(s): too heavy (\(reason)); backing off")
                    stress.stop()
                    steps.append(step)
                    _ = try hold(45, phase: "ladder_cool", fanPct: 1.0)
                    break
                }
                steps.append(step)
                log("  \(threads) thread(s): hotspot median \(step.hotspotMedian.map { String(format: "%.1f", $0) } ?? "n/a") °C, \(config.sensor ?? "sensor") \(step.sensorMedian.map { String(format: "%.1f", $0) } ?? "n/a") °C, pressure \(step.worstPressure)")
                if SweepMath.selectLoad(steps, hotspotLimit: config.ladderHotspotLimit,
                                        sensorTarget: config.sensorTarget) != threads { break }
            }
            guard let load = SweepMath.selectLoad(steps, hotspotLimit: config.ladderHotspotLimit,
                                                  sensorTarget: config.sensorTarget) else {
                log("Even the lightest load was too hot or not nominal; nothing to sweep")
                return nil
            }
            log("Sweeping at \(load) thread(s)")
            stress.set(threads: load)

            let sequence: [(pct: Float, phase: String)] = levels.map { ($0, "sweep") } + [(1.0, "drift")]
            for (pct, phase) in sequence {
                try setFans(pct, minRPM: minRPM, maxRPM: maxRPM)
                log("  fans \(Int(pct * 100))% (\(phase)), \(Int(config.dwellSeconds)) s")
                try hold(config.dwellSeconds, phase: phase, fanPct: pct, abortOnFair: true)
            }
            return load
        } catch let reason as AbortReason {
            stoppedEarly = reason.description
            log("STOPPED EARLY: \(reason). Fans to maximum, load off.")
            stress.stop()
            _ = try? client.execute(.setMax)
            // Keep recording the cool-down so the log shows the recovery.
            _ = try? hold(60, phase: "abort_cool", fanPct: 1.0)
            throw reason
        }
    }

    /// After a clean run: load off, fans to Apple, record the recovery.
    public func coolDown() {
        stress.stop()
        _ = try? client.execute(.resetAuto)
        log("Cool-down capture, \(Int(config.coolSeconds)) s")
        _ = try? hold(config.coolSeconds, phase: "cool", fanPct: 0)
    }
}
