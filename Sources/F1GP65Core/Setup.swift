import Foundation

/// Three-slider mechanical pit setup for the wingless 1965 Lotus 33.
/// Every slider runs 1...40 (20 = neutral / standard baseline).
public struct CarSetup: Codable, Equatable, Sendable {
    public var finalDrive: Int
    public var brakeBias: Int
    public var antiRoll: Int

    public static let standard = CarSetup(finalDrive: 20, brakeBias: 24, antiRoll: 20)

    public init(finalDrive: Int = 20, brakeBias: Int = 24, antiRoll: Int = 20) {
        self.finalDrive = max(1, min(40, finalDrive))
        self.brakeBias = max(1, min(40, brakeBias))
        self.antiRoll = max(1, min(40, antiRoll))
    }

    /// Multiplier on overall final drive ratio (>1.0 = shorter gears / stronger accel, <1.0 = taller gears / higher Vmax).
    /// Slider 1 = 0.88 (very tall, ~166 mph theoretical), 20 = 1.00 (~155 mph), 40 = 1.16 (short, punchy out of slow bends).
    /// Wait: intuitively players expect RIGHT = taller / faster top speed, LEFT = shorter / quicker acceleration.
    /// So slider 1 = SHORT (high ratio 1.16x), slider 20 = STD (1.00x), slider 40 = TALL (low ratio 0.86x).
    public var finalDriveRatioMultiplier: Double {
        let u = Double(finalDrive - 1) / 39.0 // 0..1
        return 1.16 - 0.30 * u
    }

    /// Approximate theoretical top speed in 5th at 10,600 rpm (mph) for HUD/pit display.
    public var estimatedTopSpeedMPH: Int {
        Int((154.0 / finalDriveRatioMultiplier).rounded())
    }

    /// Fraction of braking torque sent to the front axle (0.50 at slider 1 -> 0.70 at slider 40).
    public var frontBrakeFraction: Double {
        let u = Double(brakeBias - 1) / 39.0
        return 0.50 + 0.20 * u
    }

    /// Front braking share as integer percent (50..70).
    public var frontBrakePercent: Int {
        Int((frontBrakeFraction * 100.0).rounded())
    }

    /// Anti-roll balance factor:
    /// Slider 1 = Soft front / Stiff rear (sharp turn-in, eager to oversteer / tail-happy drift).
    /// Slider 20 = Neutral.
    /// Slider 40 = Stiff front / Soft rear (planted rear, safer braking & exit, mild understeer).
    /// Returns grip modifier applied to front vs rear (positive = more rear grip relative to front).
    public var antiRollBias: Double {
        let u = (Double(antiRoll) - 20.0) / 20.0 // -0.95..+1.0
        return u * 0.14
    }

    public var antiRollLabel: String {
        if antiRoll <= 12 { return "LOOSE" }
        if antiRoll <= 17 { return "AGILE" }
        if antiRoll <= 23 { return "BALANCED" }
        if antiRoll <= 29 { return "STABLE" }
        return "UNDERSTEER"
    }

    public var finalDriveLabel: String {
        if finalDrive <= 12 { return "SHORT" }
        if finalDrive <= 27 { return "MEDIUM" }
        return "TALL"
    }

    public mutating func set(index: Int, value: Int) {
        let clamped = max(1, min(40, value))
        switch index {
        case 0: finalDrive = clamped
        case 1: brakeBias = clamped
        case 2: antiRoll = clamped
        default: break
        }
    }

    public func value(index: Int) -> Int {
        switch index {
        case 0: return finalDrive
        case 1: return brakeBias
        case 2: return antiRoll
        default: return 20
        }
    }

    // Per-track persistence
    private static func key(_ track: TrackID) -> String { "F1GP65.setup.\(track.rawValue)" }

    public static func load(for track: TrackID, fallback: CarSetup) -> CarSetup {
        guard let data = UserDefaults.standard.data(forKey: key(track)),
              let decoded = try? JSONDecoder().decode(CarSetup.self, from: data)
        else { return fallback }
        return decoded
    }

    public func save(for track: TrackID) {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: CarSetup.key(track))
        }
    }
}
