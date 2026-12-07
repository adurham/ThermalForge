//
//  SmartStop.swift
//  ThermalForge
//
//  Smart's switch-off for a sensor-based calibration. The original rule turns the fans off the
//  moment the temperature is under the stop point and not rising. That hunts when the fans can
//  take the sensor from far above the stop point to far below it in seconds (a MacBook Pro M4 Pro
//  under a moderate load: 9 off/on flips in 4 minutes), so a calibration that carries
//  `stopDwellSeconds` uses this instead. Calibrations without the field keep the original rule.
//

import Foundation

/// An exponential moving average with a time constant, for a sensor that flickers.
public struct SmoothedTemp {
    public static let timeConstant: Double = 6
    private var value: Float?
    private var last: Date?
    public init() {}

    public mutating func reset() { value = nil; last = nil }

    public mutating func update(_ raw: Float, now: Date) -> Float {
        guard let v = value, let t = last else {
            value = raw; last = now
            return raw
        }
        let dt = max(now.timeIntervalSince(t), 0)
        let alpha = Float(1 - exp(-dt / Self.timeConstant))
        let next = v + (raw - v) * alpha
        value = next; last = now
        return next
    }
}

/// When Smart may hand the fans back to Apple: only from the minimum fan speed, only after they
/// have been on for `minOn` seconds, and only once the temperature has stayed under the stop
/// point for `dwell` seconds without a break.
public struct SmartStopGate {
    public static let defaultMinOn: TimeInterval = 90
    private var onSince: Date?
    private var belowSince: Date?
    public init() {}

    public mutating func reset() { onSince = nil; belowSince = nil }
    public mutating func fansTurnedOn(at now: Date) { onSince = now; belowSince = nil }

    public mutating func shouldStop(temp: Float, stop: Float, atMinFan: Bool, now: Date,
                                    dwell: TimeInterval, minOn: TimeInterval = SmartStopGate.defaultMinOn) -> Bool {
        if temp < stop { if belowSince == nil { belowSince = now } } else { belowSince = nil }
        guard atMinFan, let on = onSince, now.timeIntervalSince(on) >= minOn,
              let below = belowSince, now.timeIntervalSince(below) >= dwell else { return false }
        return true
    }
}
