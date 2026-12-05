//
//  HeadlessProfileTests.swift
//  ThermalForge
//
//  The shipped headless profile (Scripts/headless/exo.json) must decode with the same
//  Codable path `thermalforge watch --profile-file` uses, and its curve must stay
//  within the calibrated 58 C -> min ... 92 C -> max envelope.
//

import Foundation
import Testing

@testable import ThermalForgeCore

@Suite("Headless profile file")
struct HeadlessProfileTests {

    private static func loadExo() throws -> FanProfile {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // ThermalForgeTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repo root
        let data = try Data(contentsOf: repo.appendingPathComponent("Scripts/headless/exo.json"))
        return try JSONDecoder().decode(FanProfile.self, from: data)
    }

    @Test("exo.json decodes to the intended curve")
    func decodes() throws {
        let p = try Self.loadExo()
        #expect(p.id == "exo")
        #expect(p.curve.startTemp == 58)
        #expect(p.curve.ceilingTemp == 92)
        #expect(p.curve.maxRPMPercent == 1.0)
        #expect(p.curve.curveShape == .easeOut)
        #expect(p.curve.handsOff == false)
        // Hysteresis the profile contract demands: stop at least 5 C under start.
        #expect(p.curve.startTemp - p.curve.stopTemp >= 5)
    }

    @Test("smart.json is exactly the built-in Smart profile, so `watch` runs tickSmart")
    func smartMatchesBuiltIn() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repo.appendingPathComponent("Scripts/headless/smart.json"))
        let p = try JSONDecoder().decode(FanProfile.self, from: data)
        #expect(p == FanProfile.smart)
        #expect(p.id == "smart")   // ThermalMonitor routes on this id
    }

    @Test("exo curve never runs below the calibrated RPM at each calibration point")
    func atLeastCalibratedRPM() throws {
        let p = try Self.loadExo()
        let maxRPM: Float = 3625
        // (temp C, RPM the smctl 'exo' curve held at that temp); ours may be higher, never lower.
        let calibrated: [(Float, Float)] = [(65, 1500), (72, 2100), (78, 2700), (85, 3200)]
        for (temp, rpm) in calibrated {
            let pct = try #require(p.curve.targetPercent(at: temp, fansCurrentlyRunning: true))
            #expect(pct * maxRPM >= rpm, "at \(temp) C: \(pct * maxRPM) RPM < calibrated \(rpm)")
        }
        // At and above the ceiling the fans are at max.
        #expect(p.curve.targetPercent(at: 92, fansCurrentlyRunning: true) == 1.0)
        #expect(p.curve.targetPercent(at: 100, fansCurrentlyRunning: true) == 1.0)
        // Below the stop threshold the profile hands the fans back to Apple.
        #expect(p.curve.targetPercent(at: 50, fansCurrentlyRunning: true) == nil)
    }
}
