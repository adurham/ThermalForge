//
//  FixedLoadSweepTests.swift
//  ThermalForge
//

import Foundation
import Testing

@testable import ThermalForgeCore

@Suite("Fixed-load sweep")
struct FixedLoadSweepTests {

    @Test("Median of odd, even and empty inputs")
    func median() {
        #expect(SweepMath.median([3, 1, 2]) == 2)
        #expect(SweepMath.median([4, 1, 3, 2]) == 2.5)
        #expect(SweepMath.median([]) == nil)
    }

    @Test("The hotspot ignores the 40.0 floor and absent keys, and non-CPU keys")
    func validHotspot() {
        // Real snapshot shapes from a MacBook Pro M4 Max.
        let real: [String: Float] = ["Tp06": 78, "Tp02": 70, "TCMb": 61, "Tg05": 90, "TB0T": 99]
        let floored: [String: Float] = ["Tp06": 40, "Tp02": 40, "TCMb": 62, "Tg05": 51]
        let missing: [String: Float] = ["TCMb": 62, "Tg05": 51]
        let cold: [String: Float] = ["Tp06": 40, "Tp02": 40]
        #expect(SweepMath.validHotspot(real) == 78)
        #expect(SweepMath.validHotspot(floored) == 62)
        #expect(SweepMath.validHotspot(missing) == 62)
        #expect(SweepMath.validHotspot(cold) == nil)
        #expect(SweepMath.validHotspot([:]) == nil)
    }

    private func step(_ n: Int, _ hot: Float?, _ p: ThermalPressureLevel = .nominal) -> SweepMath.LadderStep {
        .init(threads: n, hotspotMedian: hot, worstPressure: p)
    }

    @Test("The load is the heaviest step that stayed nominal and under the limit")
    func selectLoadClimbs() {
        let steps = [step(1, 70), step(2, 76), step(4, 88), step(8, 104)]
        #expect(SweepMath.selectLoad(steps, hotspotLimit: 100) == 4)
    }

    @Test("A step with non-nominal thermal pressure stops the climb, even if it was cool")
    func pressureStopsClimb() {
        let steps = [step(1, 70), step(2, 80, .fair), step(4, 60)]
        #expect(SweepMath.selectLoad(steps, hotspotLimit: 100) == 1)
    }

    @Test("Nothing is chosen when the lightest step already fails")
    func lightestFails() {
        #expect(SweepMath.selectLoad([step(1, 101)], hotspotLimit: 100) == nil)
        #expect(SweepMath.selectLoad([], hotspotLimit: 100) == nil)
    }

    @Test("Fan levels run high to low and end at the minimum")
    func levels() {
        let l = SweepMath.fanLevels(minPct: 0.296)
        #expect(l.first == 1.0)
        #expect(l.last == 0.296)
        #expect(l == l.sorted(by: >))
    }
}
