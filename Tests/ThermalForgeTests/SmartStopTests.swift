//
//  SmartStopTests.swift
//  ThermalForge
//

import Foundation
import Testing

@testable import ThermalForgeCore

@Suite("Smart stop dwell and sweep load by sensor")
struct SmartStopTests {

    private let t0 = Date(timeIntervalSince1970: 2_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    // MARK: SmartStopGate

    @Test("Never stops from high RPM, however long the temperature is low")
    func notFromHighRPM() {
        var g = SmartStopGate()
        g.fansTurnedOn(at: at(0))
        for s in stride(from: 0.0, through: 300, by: 5) {
            #expect(g.shouldStop(temp: 50, stop: 60, atMinFan: false, now: at(s), dwell: 60) == false)
        }
    }

    @Test("Never stops inside the minimum on time")
    func minOn() {
        var g = SmartStopGate()
        g.fansTurnedOn(at: at(0))
        for s in stride(from: 0.0, to: 89, by: 5) {
            #expect(g.shouldStop(temp: 50, stop: 60, atMinFan: true, now: at(s), dwell: 30) == false)
        }
    }

    @Test("Stops only after the dwell under the stop point, at minimum fan, after the minimum on time")
    func stopsAfterDwell() {
        var g = SmartStopGate()
        g.fansTurnedOn(at: at(0))
        // On for 100 s already, then below stop from t=100: dwell 60 -> stops at t>=160.
        #expect(g.shouldStop(temp: 58, stop: 60, atMinFan: true, now: at(100), dwell: 60) == false)
        #expect(g.shouldStop(temp: 58, stop: 60, atMinFan: true, now: at(150), dwell: 60) == false)
        #expect(g.shouldStop(temp: 58, stop: 60, atMinFan: true, now: at(161), dwell: 60) == true)
    }

    @Test("One reading back above the stop point restarts the dwell")
    func dwellRestarts() {
        var g = SmartStopGate()
        g.fansTurnedOn(at: at(0))
        _ = g.shouldStop(temp: 58, stop: 60, atMinFan: true, now: at(100), dwell: 60)
        #expect(g.shouldStop(temp: 61, stop: 60, atMinFan: true, now: at(150), dwell: 60) == false)
        #expect(g.shouldStop(temp: 58, stop: 60, atMinFan: true, now: at(160), dwell: 60) == false)   // dwell restarted at 160
        #expect(g.shouldStop(temp: 58, stop: 60, atMinFan: true, now: at(215), dwell: 60) == false)
        #expect(g.shouldStop(temp: 58, stop: 60, atMinFan: true, now: at(221), dwell: 60) == true)
    }

    @Test("Turning the fans on again clears the old dwell")
    func turnOnResets() {
        var g = SmartStopGate()
        g.fansTurnedOn(at: at(0))
        _ = g.shouldStop(temp: 58, stop: 60, atMinFan: true, now: at(100), dwell: 60)
        g.fansTurnedOn(at: at(200))
        #expect(g.shouldStop(temp: 58, stop: 60, atMinFan: true, now: at(250), dwell: 60) == false)
    }

    // MARK: SmoothedTemp

    @Test("A one-sample spike barely moves the smoothed value")
    func spikeIsSmoothed() {
        var s = SmoothedTemp()
        var v = s.update(56, now: at(0))
        for i in 1...10 { v = s.update(56, now: at(Double(i) * 0.5)) }
        let spiked = s.update(64.5, now: at(5.5))
        #expect(spiked < 58.5)
        #expect(abs(v - 56) < 0.01)
    }

    @Test("A sustained change comes through")
    func sustainedChange() {
        var s = SmoothedTemp()
        _ = s.update(56, now: at(0))
        var v: Float = 0
        for i in 1...60 { v = s.update(80, now: at(Double(i))) }
        #expect(abs(v - 80) < 0.5)
    }

    // MARK: Load selection by sensor

    private func step(_ n: Int, hot: Float, sensor: Float?) -> SweepMath.LadderStep {
        .init(threads: n, hotspotMedian: hot, worstPressure: .nominal, sensorMedian: sensor)
    }

    @Test("With a sensor target, the load stops climbing once the sensor passes target + slack")
    func targetStopsClimb() {
        // M4 Pro with the heavy kernel (illustrative): sensor at full fans rises with threads.
        let steps = [step(1, hot: 60, sensor: 52), step(2, hot: 64, sensor: 56), step(4, hot: 70, sensor: 61),
                     step(6, hot: 76, sensor: 66), step(8, hot: 80, sensor: 72)]
        #expect(SweepMath.selectLoad(steps, hotspotLimit: 100, sensorTarget: 62) == 4)
        #expect(SweepMath.selectLoad(steps, hotspotLimit: 100, sensorTarget: 66) == 6)
        // Without a target the heaviest step under the hotspot limit wins, as before.
        #expect(SweepMath.selectLoad(steps, hotspotLimit: 100) == 8)
    }

    @Test("The hotspot limit still wins over the sensor target")
    func hotspotStillLimits() {
        let steps = [step(1, hot: 60, sensor: 52), step(2, hot: 101, sensor: 55)]
        #expect(SweepMath.selectLoad(steps, hotspotLimit: 100, sensorTarget: 62) == 1)
    }

    // MARK: Calibration field

    @Test("stopDwellSeconds round-trips, is set for sweep calibrations, and is absent in old files")
    func calibrationField() throws {
        let levels = [SweepCalibration.Level(fanPct: 1.0, equilTemp: 62, samples: 30),
                      SweepCalibration.Level(fanPct: 0.23, equilTemp: 88, samples: 30)]
        let a = SweepCalibration.Analysis(key: "TCMb", levels: levels, idleP95: 61.5, drift: nil)
        let data = SweepCalibration.calibration(from: a, machine: "Mac16,7", fans: 2, maxRPM: 5777, minRPM: 1350,
                                                calibratedAt: "2026-12-07T17:00:00Z")
        #expect(data.stopDwellSeconds == 60)
        let back = try JSONDecoder().decode(CalibrationData.self, from: JSONEncoder().encode(data))
        #expect(back.stopDwellSeconds == 60)
        // At and below the temperature full fans reach under the sweep load, the table asks for the
        // minimum fan (here the 60 °C entry, under the 62 °C that full fans held).
        #expect(abs((back.fanPercentForTemp(60) ?? 1) - Float(1350.0 / 5777.0)) < 0.005)

        let old = """
        {"machine":"Mac16,6","fans":2,"maxRPM":7826,"minRPM":2317,"calibratedAt":"2026-12-05T23:52:24Z",
         "mode":"sweep","metric":"key:TCMb","floorTemp":64,"stopTemp":59,
         "measurements":[{"targetTemp":60,"holdingRPMPercent":0.296},{"targetTemp":85,"holdingRPMPercent":0.92}]}
        """.data(using: .utf8)!
        #expect(try JSONDecoder().decode(CalibrationData.self, from: old).stopDwellSeconds == nil)
    }

    @Test("idleP95 reads only the idle phase and skips floor readings")
    func idleP95Reads() {
        var csv = "ts,phase,fan_pct,threads,pressure,fan0_rpm,fan1_rpm,fan_mode,TCMb\n"
        for v in [52.0, 53.0, 54.0, 55.0, 56.0, 57.0, 58.0, 59.0, 60.0, 61.0] {
            csv += "t,idle,0.00,0,0,0,0,system,\(v)\n"
        }
        csv += "t,idle,0.00,0,0,0,0,system,40.0\n"       // the sensor's floor: not a temperature
        csv += "t,sweep,1.00,6,0,5700,5700,manual,99.0\n"  // not idle
        #expect(SweepCalibration.idleP95(csv: csv, key: "TCMb") == 61.0)
        #expect(SweepCalibration.idleP95(csv: csv, key: "TCDX") == nil)
    }
}
