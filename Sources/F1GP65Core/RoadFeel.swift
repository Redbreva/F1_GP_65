import Foundation

public struct RumbleOutput: Equatable, Sendable {
    /// Continuous rumble intensity (0..1): grass, kerbs, tyre slip
    public var continuous: Float = 0
    /// High-frequency buzz (0..1): progressive bias-ply tyre squeal / drift
    public var sharp: Float = 0
    /// One-shot knock intensity (0..1): car bump or catch-fence impact
    public var knock: Float = 0

    public init(continuous: Float = 0, sharp: Float = 0, knock: Float = 0) {
        self.continuous = continuous
        self.sharp = sharp
        self.knock = knock
    }
}

public enum RoadFeel {
    public static func compute(player: CarPhysicsState) -> RumbleOutput {
        let speedAbs = abs(player.vz)
        let speedFrac = Float(min(1.0, speedAbs / 50.0))
        let speedMPH = speedAbs * 2.23693629

        // (a) G-force / grip limit warning rumble — synced with the dashboard GRIP skid bulb!
        let gLoad = speedMPH > 12.0 ? max(hypot(player.latG, player.longG * 0.65) / 1.25, max(player.frontSlip, player.rearSlip)) : 0.0
        var gHum: Float = 0
        var gSharp: Float = 0
        var gKnock: Float = 0
        if gLoad >= 0.90 {
            let u = Float(min(1.0, (gLoad - 0.90) / 0.25))
            gHum = 0.72 + 0.28 * u
            gSharp = 0.65 + 0.20 * u
            // Subtle tyre-scrub chatter pulses on the absolute limit so DualSense feels it unmistakably
            let chatter = sin(player.trackS * 5.2)
            if chatter > 0.65 {
                gKnock = 0.28 + 0.20 * u
            }
        } else if gLoad >= 0.72 {
            let u = Float((gLoad - 0.72) / 0.18)
            gHum = 0.36 + 0.30 * u
            gSharp = 0.42 + 0.18 * u
        }

        // (b) Kerb rumble strips — rhythmic tyre chatter synced with distance along track
        var kerbHum: Float = 0
        var kerbKnock: Float = 0
        if (player.onKerbLeft || player.onKerbRight) && speedMPH > 6.0 {
            let wave = sin(player.trackS * 7.2)
            let pulse = Float(0.5 + 0.5 * wave)
            kerbHum = (0.36 + 0.42 * pulse) * max(0.35, speedFrac)
            if wave > 0.78 {
                kerbKnock = min(0.58, 0.24 + 0.34 * speedFrac)
            }
        }

        // (c) Grass / off-track bumps (deeper, low-frequency rumble)
        let grass: Float = (player.onGrassLeft || player.onGrassRight) && speedMPH > 4.0
            ? Float(min(0.88, 0.28 + player.bumpIntensity * 0.60 + 0.18 * Double(speedFrac)))
            : 0

        let knock: Float = max(Float(min(1.0, player.impactForce)), max(kerbKnock, gKnock))
        let continuous = min(1.0, max(gHum, max(grass, kerbHum)))
        let sharp: Float
        if gHum >= grass && gHum >= kerbHum {
            sharp = gSharp
        } else if kerbHum >= grass {
            sharp = 0.52
        } else {
            sharp = 0.16
        }

        return RumbleOutput(
            continuous: continuous,
            sharp: sharp,
            knock: knock
        )
    }
}
