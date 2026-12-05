//
//  SweepCalibrationTests.swift
//  ThermalForge
//
//  The sweep numbers are from a MacBook Pro M4 Max (2026-12-05): TCMb at the end of each dwell, with
//  the 12-thread load, at 100 / 80 / 60 / 45 / 29.6 % fans.
//

import Foundation
import Testing

@testable import ThermalForgeCore

@Suite("Sweep calibration")
struct SweepCalibrationTests {

    /// A CSV with a TCMb column. `rows` are (phase, fanPct, [TCMb readings, 2 s apart]).
    private func csv(_ rows: [(String, String, [String])]) -> String {
        var out = "ts,phase,fan_pct,threads,pressure,fan0_rpm,fan1_rpm,fan_mode,TCMb,Tp06\n"
        var t = 0
        for (phase, fan, values) in rows {
            for v in values {
                out += "2026-12-05T23:00:\(String(format: "%02d", t % 60))Z,\(phase),\(fan),12,0,0,0,manual,\(v),70\n"
                t += 2
            }
        }
        return out
    }

    private func dwell(_ temp: Float, n: Int = 90) -> [String] { Array(repeating: String(temp), count: n) }

    private var levels: [(String, String, [String])] {
        [("sweep", "1.00", dwell(64.2)), ("sweep", "0.80", dwell(67.0)), ("sweep", "0.60", dwell(71.8)),
         ("sweep", "0.45", dwell(80.2)), ("sweep", "0.30", dwell(90.3, n: 68))]
    }

    @Test("Each dwell is judged on its last 60 seconds")
    func tailOnly() throws {
        // A cool start that then settles: only the last 30 readings count.
        let rows = [("sweep", "1.00", dwell(50, n: 60) + dwell(64.2, n: 30)),
                    ("sweep", "0.45", dwell(80.2))]
        let a = try SweepCalibration.analyze(csv: csv(rows), key: "TCMb")
        #expect(a.levels.map(\.equilTemp) == [64.2, 80.2])
    }

    @Test("The real sweep builds the expected Smart table")
    func goldenCurve() throws {
        let a = try SweepCalibration.analyze(csv: csv(levels), key: "TCMb")
        #expect(a.levels.count == 5)
        let data = SweepCalibration.calibration(from: a, machine: "Mac16,6", fans: 2, maxRPM: 7826, minRPM: 2317,
                                                calibratedAt: "2026-12-05T23:30:00Z")
        let expected: [Float] = [0.2961, 0.3532, 0.6211, 0.7532, 0.8425, 0.9193]
        #expect(data.measurements.map(\.targetTemp) == [60, 65, 70, 75, 80, 85])
        for (m, e) in zip(data.measurements, expected) { #expect(abs(m.holdingRPMPercent - e) < 0.002) }
        #expect(data.validationError == nil)
        #expect(data.controlKey == "TCMb")
        #expect(data.metric == "key:TCMb")
    }

    @Test("Floor readings are not temperatures: 40.0 and blanks are skipped")
    func floorIsSkipped() throws {
        let noisy = (0..<90).map { $0 % 3 == 0 ? "40.0" : ($0 % 3 == 1 ? "" : "66.0") }
        let rows = [("sweep", "1.00", noisy), ("sweep", "0.45", dwell(80.2))]
        let a = try SweepCalibration.analyze(csv: csv(rows), key: "TCMb")
        #expect(a.levels.first?.equilTemp == 66.0)
    }

    @Test("A dwell with too few valid readings is dropped, and one level is not enough")
    func notEnough() {
        let sparse = Array(repeating: "", count: 85) + Array(repeating: "70", count: 5)
        let rows = [("sweep", "1.00", dwell(64.2)), ("sweep", "0.45", sparse)]
        #expect(throws: SweepCalibration.Failure.self) {
            try SweepCalibration.analyze(csv: csv(rows), key: "TCMb")
        }
    }

    @Test("Switch-on and switch-off come from the idle capture, five degrees apart")
    func thresholdsFromIdle() throws {
        let idle = (0..<30).map { String(55.5 + Float($0) * 0.18) }   // 55.5 ... 60.7
        let a = try SweepCalibration.analyze(csv: csv([("idle", "0.00", idle)] + levels), key: "TCMb")
        let p95 = try #require(a.idleP95)
        #expect(p95 > 60 && p95 < 61)
        let limits = SweepCalibration.thresholds(idleP95: p95)
        #expect(limits.floor == 64)
        #expect(limits.stop == 59)
    }

    @Test("The drift dwell is reported against the first 100% dwell")
    func drift() throws {
        let a = try SweepCalibration.analyze(csv: csv(levels + [("drift", "1.00", dwell(65.9))]), key: "TCMb")
        #expect(abs((a.drift ?? 0) - 1.7) < 0.01)
        let b = try SweepCalibration.analyze(csv: csv(levels), key: "TCMb")
        #expect(b.drift == nil)
    }

    @Test("A column that is not in the file is an error")
    func missingColumn() {
        #expect(throws: SweepCalibration.Failure.self) {
            try SweepCalibration.analyze(csv: csv(levels), key: "TCDX")
        }
    }

    @Test("Smart's sensor is read with the GPU folded in, and a missing sensor is nil")
    func controlTemperature() {
        func status(_ t: [String: Float]) -> ThermalStatus { ThermalStatus(fans: [], temperatures: t) }
        #expect(status(["TCMb": 64, "Tg05": 53]).controlTemperature(sensor: "TCMb") == 64)
        #expect(status(["TCMb": 64, "Tg05": 71]).controlTemperature(sensor: "TCMb") == 71)
        #expect(status(["Tg05": 71]).controlTemperature(sensor: "TCMb") == nil)
        #expect(status(["TCMb": 40.0, "Tg05": 71]).controlTemperature(sensor: "TCMb") == nil)
    }

    @Test("Calibrations without a metric are peak calibrations and keep Smart's own limits")
    func legacyCalibration() throws {
        let old = """
        {"machine":"Mac14,14","fans":2,"maxRPM":3625,"minRPM":1000,"calibratedAt":"2026-12-05T21:29:52Z",
         "mode":"standard","measurements":[{"targetTemp":60,"holdingRPMPercent":0.47},
         {"targetTemp":85,"holdingRPMPercent":1.0}]}
        """.data(using: .utf8)!
        let d = try JSONDecoder().decode(CalibrationData.self, from: old)
        #expect(d.metric == nil && d.controlKey == nil && d.floorTemp == nil && d.stopTemp == nil)
        #expect(d.isValid)
    }

    @Test("A hot hotspot raises the control temperature; a normal one leaves it alone")
    func hotspotGuards() {
        // The 12-thread sweep at 30% fans reached a 101 C hotspot with the sensor at 90 C; at 100%
        // fans the hotspot sat near 70 C with the sensor at 64 C.
        #expect(SmartGuards.controlTemp(base: 64, hotspotWindowMax: 70) == 64)
        #expect(SmartGuards.controlTemp(base: 64, hotspotWindowMax: nil) == 64)
        #expect(SmartGuards.controlTemp(base: 64, hotspotWindowMax: 96) == 80)
        #expect(SmartGuards.controlTemp(base: 88, hotspotWindowMax: 96) == 88)   // never lowers it
        #expect(SmartGuards.controlTemp(base: 64, hotspotWindowMax: 105) == 100)
        #expect(SmartGuards.controlTemp(base: 64, hotspotWindowMax: 112) == 100)
    }
}
