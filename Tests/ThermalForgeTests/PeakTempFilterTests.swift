//
//  PeakTempFilterTests.swift
//  ThermalForge
//
//  Calibration decides on a median of recent peak readings, not a single one. The sequence
//  below is the real raw peak a MacBook Pro M4 Max reported at full fans during the sweep
//  (2026-12-05); one 85.7 °C sample used to end the whole calibration.
//

import Foundation
import Testing

@testable import ThermalForgeCore

@Suite("Calibration peak filter")
struct PeakTempFilterTests {

    @Test("No verdict until three samples: the first reading alone can't decide")
    func needsThreeSamples() {
        var f = PeakTempFilter()
        #expect(f.add(85.7) == nil)
        #expect(f.add(85.7) == nil)
        #expect(f.add(85.7) == 85.7)
    }

    @Test("The real flickering sequence never reaches the 84 °C ceiling after filtering")
    func flickerStaysUnderCeiling() {
        let raw: [Float] = [68.9, 81.1, 83.0, 67.9, 67.7, 85.7]
        var f = PeakTempFilter()
        let filtered = raw.compactMap { f.add($0) }
        #expect(filtered.count == 4)
        #expect(filtered.max()! < 84.0)
        // The raw sequence did trip it.
        #expect(raw.max()! >= 84.0)
    }

    @Test("A sustained hot run still comes through")
    func sustainedHeatIsSeen() {
        var f = PeakTempFilter()
        var last: Float?
        for _ in 0..<5 { last = f.add(90.0) }
        #expect(last == 90.0)
    }

    @Test("Median handles even and odd windows")
    func medianBasics() {
        #expect(PeakTempFilter.median([3, 1, 2]) == 2)
        #expect(PeakTempFilter.median([4, 1, 3, 2]) == 2.5)
    }
}
