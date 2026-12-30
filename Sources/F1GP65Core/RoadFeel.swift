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
        let speedFrac = Float(min(1.0, abs(player.vz) / 50.0))
        let grass: Float = (player.onGrassLeft || player.onGrassRight) ? Float(min(1.0, player.bumpIntensity * 0.75 + 0.15 * Double(speedFrac))) : 0
        let kerb: Float = (player.onKerbLeft || player.onKerbRight) ? Float(min(0.65, player.bumpIntensity * 0.9)) : 0
        let slip: Float = Float(max(0.0, min(1.0, max(player.frontSlip, player.rearSlip) - 0.55) * 1.4)) * speedFrac
        let knock: Float = Float(min(1.0, player.impactForce))
        return RumbleOutput(
            continuous: min(1.0, max(grass, kerb) + slip * 0.25),
            sharp: slip,
            knock: knock
        )
    }
}
