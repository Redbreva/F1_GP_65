import Foundation

/// Player control inputs fed into `Lotus33Physics.step(...)`.
public struct DriverInput: Sendable {
    /// -1.0 (full left) ... +1.0 (full right)
    public var steer: Double = 0
    /// 0.0 ... 1.0
    public var throttle: Double = 0
    /// 0.0 ... 1.0
    public var brake: Double = 0
    /// Held starter motor key (`T` / `Y`)
    public var starter: Bool = false
    /// Discrete shift requests (cleared after step)
    public var shiftUp: Bool = false
    public var shiftDown: Bool = false
    /// Computer-assisted steering (gentler damping for digital keyboard)
    public var casEnabled: Bool = false
    /// True when steering comes from digital keys (uses smooth ramp & fast self-centering)
    public var digitalSteer: Bool = false
    /// Optional faster steering key modifier (Space)
    public var fastSteer: Bool = false

    public init() {}
}

/// Complete physical state of the player's 1965 Lotus 33 (Climax FWMV Mk VI 4-valve V8).
/// Units: SI (metres, seconds, radians, kg, N, Nm).
/// Coordinate frame: X = right/East, Y = up, Z = forward/North; yaw = 0 faces +Z, positive yaw turns RIGHT (CW from above).
public struct CarPhysicsState: Sendable {
    public var x: Double = 0
    public var y: Double = 0
    public var z: Double = 0
    public var yaw: Double = 0      // radians, CW from +Z
    public var vx: Double = 0       // rightward speed in car frame (m/s)
    public var vz: Double = 0       // forward speed in car frame (m/s)
    public var yawRate: Double = 0  // rad/s, positive = nose turning right

    public var pitch: Double = 0    // radians, positive = nose up
    public var roll: Double = 0     // radians, positive = leaning right
    public var rideHeight: Double = 0 // jump height above track surface (m)
    public var verticalVel: Double = 0

    // Powertrain
    public var engineRunning: Bool = false
    public var starterCranking: Bool = false
    public var starterTimer: Double = 0
    public var rpm: Double = 0
    public var gear: Int = 1 // 0 = Reverse, 1 = Neutral, 2..6 = 1st..5th
    public var clutch: Double = 1.0 // 0 = disengaged, 1 = locked
    public var shiftTimer: Double = 0
    public var throttleApplied: Double = 0
    public var brakeApplied: Double = 0
    public var steerWheelAngle: Double = 0 // radians at road wheels (positive = right)
    public var steerInputSmoothed: Double = 0 // -1..+1 smoothed driver steering input
    public var visualSteerRatio: Double = 0 // -1..+1 for steering wheel sprite

    // Track projection & feedback
    public var segmentIndex: Int = 0
    public var segmentT: Double = 0
    public var trackS: Double = 0
    public var latOffset: Double = 0 // positive = right of centreline
    public var trackSlope: Double = 0
    public var onGrassLeft: Bool = false
    public var onGrassRight: Bool = false
    public var onKerbLeft: Bool = false
    public var onKerbRight: Bool = false

    // Tyre slip / feedback metrics (0..1+)
    public var frontSlip: Double = 0
    public var rearSlip: Double = 0
    public var latG: Double = 0
    public var longG: Double = 0
    public var longitudinalAccel: Double = 0 // m/s^2 for load transfer
    public var bumpIntensity: Double = 0
    public var impactForce: Double = 0 // single-step shock (0..1)
    public var fenceCrashTimer: Double = 0 // >0 during catch-fence crash sequence

    public var speedMS: Double { hypot(vx, vz) }
    public var speedMPH: Double { abs(vz) * 2.23693629 }
    public var forwardSpeedMPH: Double { vz * 2.23693629 }

    public var gearDisplay: String {
        switch gear {
        case 0: return "R"
        case 1: return "N"
        default: return String(gear - 1)
        }
    }

    public init() {}
}

/// Pure floating-point 1965 Lotus 33 physics model.
///
/// Key historic characteristics:
/// - **Zero aerodynamic downforce** (`Cl = 0`) — cornering grip never grows with speed.
/// - **Slim monocoque drag** (`Cd * A = 0.345 m^2`) — ~155-160 mph down Hangar Straight.
/// - **Coventry Climax FWMV Mk VI** 1.5 L 4-valve 90° V8: 212 bhp @ 10,300 rpm, 161 Nm @ 8,900 rpm.
/// - **Dunlop R6 bias-ply tyres**: smooth progressive slip-angle curve with gentle breakaway past ~10°,
///   producing a catchable 1960s four-wheel drift balanced on the throttle.
/// - **Three-slider setup**: Final Drive, Brake Bias, and Anti-Roll Balance.
public enum Lotus33Physics {
    // Vehicle specs (1965 Lotus 33 + driver + half fuel)
    public static let mass = 545.0             // kg
    public static let gravity = 9.81           // m/s^2
    public static let wheelbase = 2.31         // m
    public static let frontCG = 1.386          // m (CG to front axle -> 40% front static load)
    public static let rearCG = 0.924           // m (CG to rear axle -> 60% rear static load)
    public static let cgHeight = 0.29          // m
    public static let yawInertia = 540.0       // kg·m^2 (agile mid-engine polar moment)

    // Aerodynamics — WINGLESS 1965 F1 (open wheels create realistic Cd ~0.62 on slim 0.74 m^2 tub)
    public static let airDensity = 1.225       // kg/m^3
    public static let frontalArea = 0.74       // m^2 (Lotus 25/33 low reclined tub)
    public static let dragCoeff = 0.62         // Cd (open wheels, no wings)
    public static let downforceCoeff = 0.0     // Strictly ZERO aero downforce
    public static let rollingResist = 0.014    // N / N vertical load

    // Tyres (Dunlop R6 cross-ply, tuned for authentic historic feel on Revs-scale corners)
    public static let wheelRadius = 0.305      // m (~24" outer diameter on 6.50-15 rear)
    public static let peakMuTarmac = 1.38      // warm race tarmac peak grip (no aero!)
    public static let peakMuKerb = 1.22        // slightly slicker painted kerb
    public static let peakMuGrass = 0.42       // wet British grass verge
    public static let brakePeakForce = 6400.0  // N total peak braking force (~1.20g)

    // Steering
    public static let maxSteerAngle = 16.5 * Double.pi / 180.0 // ~16.5 deg lock

    // Engine & 5-speed gearbox (ZF 5DS10 / Hewland ratios)
    public static let idleRPM = 1400.0
    public static let redlineRPM = 10600.0
    public static let revCutRPM = 10850.0
    public static let finalDriveBase = 4.78
    /// Gear ratios for [Reverse, Neutral, 1st, 2nd, 3rd, 4th, 5th]
    public static let gearRatios: [Double] = [-3.10, 0.0, 2.92, 1.98, 1.48, 1.18, 0.99]
    public static let drivetrainEfficiency = 0.90

    /// Coventry Climax FWMV Mk VI (1965 4-valve 1.5L V8) torque curve in Nm.
    /// Peaks at ~161 Nm @ 8,900 rpm -> ~212 bhp (158 kW) @ 10,300 rpm.
    public static func engineTorqueNm(at rpm: Double) -> Double {
        let r = max(0.0, rpm)
        if r >= revCutRPM { return 0.0 }
        let curve: [(Double, Double)] = [
            (0,     45),
            (1500,  86),
            (3000, 108),
            (4500, 126),
            (6000, 142),
            (7500, 154),
            (8900, 161),
            (9800, 156),
            (10300, 146.5), // 146.5 * 10300 / 9549.3 = 158.0 kW = 211.9 bhp!
            (10600, 132),
            (10850, 0),
        ]
        for i in 0..<(curve.count - 1) {
            let (r0, t0) = curve[i]
            let (r1, t1) = curve[i + 1]
            if r <= r1 {
                let u = (r - r0) / max(r1 - r0, 1.0)
                return t0 + (t1 - t0) * u
            }
        }
        return 0.0
    }

    /// Smooth controller steering curve (PS5 DualSense / Xbox).
    /// Tiny 2% deadzone, gentle progressive off-centre response for calm straights + full cornering bite.
    public static func shapeSteer(_ raw: Double) -> Double {
        let mag = abs(raw)
        if mag <= 0.02 { return 0.0 }
        let u = min(1.0, (mag - 0.02) / 0.98)
        let curved = 0.42 * u + 0.58 * pow(u, 2.0)
        return raw < 0 ? -curved : curved
    }

    /// Simplified progressive Dunlop R6 bias-ply slip-angle function (returns normalized lateral grip -1..+1).
    /// Peaks near ~11 deg (0.19 rad), then trails off gently so slides are long and catchable.
    /// Rear (6.50-15) has higher cornering stiffness than narrower front (5.00-15).
    @inline(__always)
    private static func biasPlyLateral(_ alpha: Double, stiffness B: Double) -> Double {
        let C = 1.48  // shape factor -> peak ~1.0 with soft tail above ~11 deg
        let D = 1.0
        let E = -0.35 // smooth progressive curvature
        let ba = B * alpha
        return D * sin(C * atan(ba - E * (ba - atan(ba))))
    }

    /// Place a car cleanly on the starting line or track segment.
    public static func place(_ s: inout CarPhysicsState, on track: TrackData, index: Int, latOffset: Double = 0, facingForward: Bool = true) {
        let samp = track.sample(index: index, t: 0)
        s = CarPhysicsState()
        s.x = samp.x + samp.rx * latOffset
        s.y = samp.y
        s.z = samp.z + samp.rz * latOffset
        s.yaw = atan2(samp.tx, samp.tz) + (facingForward ? 0 : .pi)
        s.segmentIndex = track.wrapIndex(index)
        s.trackS = track.points[s.segmentIndex].s
        s.latOffset = latOffset
        s.trackSlope = samp.slope
        s.gear = 1 // Neutral on grid
        s.engineRunning = false
        s.rpm = 0
    }

    /// Step physics by `dt` seconds (caller should pass fixed substep, e.g. 1/120 s).
    public static func step(_ s: inout CarPhysicsState, input: DriverInput, setup: CarSetup, track: TrackData, dt: Double, rng: inout UInt32) {
        s.impactForce = max(0, s.impactForce - dt * 10.0)

        // Catch-fence crash recovery countdown
        if s.fenceCrashTimer > 0 {
            s.fenceCrashTimer = max(0, s.fenceCrashTimer - dt)
            s.vx *= exp(-6.0 * dt)
            s.vz *= exp(-5.0 * dt)
            s.yawRate *= exp(-7.0 * dt)
            s.x += (cos(s.yaw) * s.vx + sin(s.yaw) * s.vz) * dt
            s.z += (-sin(s.yaw) * s.vx + cos(s.yaw) * s.vz) * dt
            s.rpm = s.engineRunning ? max(idleRPM, s.rpm - 4500 * dt) : 0
            let proj = track.project(x: s.x, z: s.z, hintIndex: s.segmentIndex)
            let hardFenceLimit = track.halfWidth + TrackData.fenceRunOff - 0.85
            if abs(proj.latOffset) > hardFenceLimit {
                let clampedLat = proj.latOffset > 0 ? hardFenceLimit : -hardFenceLimit
                let samp = track.sample(index: proj.index, t: proj.t)
                s.x = samp.x + samp.rx * clampedLat
                s.z = samp.z + samp.rz * clampedLat
                s.latOffset = clampedLat
                s.vx *= -0.15
                s.vz *= 0.45
            } else {
                s.latOffset = proj.latOffset
            }
            s.segmentIndex = proj.index
            s.segmentT = proj.t
            s.trackS = proj.s
            s.y = proj.y
            if s.fenceCrashTimer == 0 {
                // Re-place gently just inside the verge, in Neutral ready to pull away
                let safeLat = max(-(track.halfWidth - 1.2), min(track.halfWidth - 1.2, proj.latOffset))
                let samp = track.sample(index: proj.index, t: proj.t)
                s.x = samp.x + samp.rx * safeLat
                s.z = samp.z + samp.rz * safeLat
                s.yaw = atan2(samp.tx, samp.tz)
                s.vx = 0; s.vz = 0; s.yawRate = 0
                s.latOffset = safeLat
                s.gear = 1 // Reset to Neutral after a crash (stalls keep their gear)
                s.shiftTimer = 0
                s.clutch = 1.0
                s.steerInputSmoothed = 0
                s.steerWheelAngle = 0
                s.visualSteerRatio = 0
            }
            return
        }

        // Gear shifts (smooth clutch-grace on R <-> N <-> 1st so reversing never stalls the engine!)
        let prevGear = s.gear
        if s.shiftTimer > 0 {
            s.shiftTimer = max(0, s.shiftTimer - dt)
            s.clutch = 0.0
        } else {
            s.clutch = min(1.0, s.clutch + dt * 5.0)
        }
        if input.shiftUp && s.gear < 6 && s.shiftTimer <= 0.02 {
            s.gear += 1
            s.shiftTimer = 0.14
            s.clutch = 0.0
        }
        if input.shiftDown && s.gear > 0 && s.shiftTimer <= 0.02 {
            s.gear -= 1
            s.shiftTimer = 0.14
            s.clutch = 0.0
        }
        // Shifting between Reverse, Neutral, and 1st gives gentle clutch slip instead of stalling
        if s.gear != prevGear && (s.gear <= 2 && prevGear <= 2) && s.engineRunning {
            s.rpm = max(s.rpm, idleRPM + 400)
        }

        // Throttle & brake smoothing
        let thTarget = max(0, min(1, input.throttle))
        let brTarget = max(0, min(1, input.brake))
        s.throttleApplied += (thTarget - s.throttleApplied) * min(1, dt * 18.0)
        s.brakeApplied += (brTarget - s.brakeApplied) * min(1, dt * 16.0)

        // Steering input: smooth ramp for digital keyboard keys + speed-sensitive lock for controllable high-speed tracking
        let rawSteer = max(-1.0, min(1.0, input.steer))
        if input.digitalSteer {
            if abs(rawSteer) < 0.01 {
                // Fast self-centering when key released
                let recenterRate = 7.5
                s.steerInputSmoothed *= exp(-recenterRate * dt)
                if abs(s.steerInputSmoothed) < 0.005 { s.steerInputSmoothed = 0 }
            } else {
                // Gentle ramp on tap (0.12s tap -> crisp line trim), faster with Space
                let rampRate = input.fastSteer ? 5.2 : 3.2
                let step = rawSteer > s.steerInputSmoothed ? rampRate * dt : -rampRate * dt
                let next = s.steerInputSmoothed + step
                if (rawSteer > s.steerInputSmoothed && next >= rawSteer) || (rawSteer < s.steerInputSmoothed && next <= rawSteer) {
                    s.steerInputSmoothed = rawSteer
                } else {
                    s.steerInputSmoothed = next
                }
            }
        } else {
            let shaped = shapeSteer(rawSteer)
            s.steerInputSmoothed += (shaped - s.steerInputSmoothed) * min(1.0, dt * 16.0)
        }

        // Map smoothed input (-1..+1) to front wheel lock giving full access to peak tyre grip at cornering speeds
        // (includes slip-angle headroom so 65 mph full lock hits peak ~1.35g instead of saturating at 3 deg!)
        let shapedForLock = input.digitalSteer ? (s.steerInputSmoothed * (0.45 + 0.55 * abs(s.steerInputSmoothed))) : s.steerInputSmoothed
        let vSteer = max(7.0, abs(s.vz))
        let maxLatTarget = 1.70 * gravity
        let speedLock = min(maxSteerAngle, atan(wheelbase * maxLatTarget / (vSteer * vSteer)) + 0.042)
        let revSteerScale = s.gear == 0 ? 0.58 : 1.0 // Calmer steering in Reverse
        let targetWheel = shapedForLock * speedLock * revSteerScale
        s.steerWheelAngle += (targetWheel - s.steerWheelAngle) * min(1.0, dt * 18.0)
        s.visualSteerRatio = s.steerInputSmoothed

        // Starter motor & engine start
        if !s.engineRunning {
            s.starterCranking = input.starter
            if input.starter {
                s.starterTimer += dt
                s.rpm = 380 + 80 * sin(s.starterTimer * 28.0)
                if s.starterTimer > 0.65 {
                    s.engineRunning = true
                    s.starterCranking = false
                    s.starterTimer = 0
                    s.rpm = idleRPM + 900
                }
            } else {
                s.starterTimer = max(0, s.starterTimer - dt * 2.0)
                s.rpm = max(0, s.rpm - 1800 * dt)
            }
        } else {
            s.starterCranking = false
        }

        // Track surface check (left/right wheels relative to track halfWidth)
        let halfCar = 0.72
        let leftEdge = s.latOffset - halfCar
        let rightEdge = s.latOffset + halfCar
        s.onGrassLeft = leftEdge < -track.halfWidth
        s.onGrassRight = rightEdge > track.halfWidth
        let segPt = track.points[s.segmentIndex]
        s.onKerbLeft = segPt.kerbLeft && leftEdge < -(track.halfWidth - track.kerbWidthMetres) && !s.onGrassLeft
        s.onKerbRight = segPt.kerbRight && rightEdge > (track.halfWidth - track.kerbWidthMetres) && !s.onGrassRight

        func surfaceMu(_ grass: Bool, _ kerb: Bool) -> Double {
            if grass { return peakMuGrass }
            if kerb { return peakMuKerb }
            return peakMuTarmac
        }
        let muBase = 0.5 * (surfaceMu(s.onGrassLeft, s.onKerbLeft) + surfaceMu(s.onGrassRight, s.onKerbRight))

        // Vertical load transfer (purely mechanical — zero downforce!)
        let totalWeight = mass * gravity
        let loadTransfer = max(-totalWeight * 0.28, min(totalWeight * 0.28,
            mass * s.longitudinalAccel * cgHeight / wheelbase))
        let fzFront = max(mass * gravity * 0.14, totalWeight * (rearCG / wheelbase) - loadTransfer)
        let fzRear = max(mass * gravity * 0.14, totalWeight * (frontCG / wheelbase) + loadTransfer)

        // Anti-Roll Balance slider (1 = loose/sharp turn-in, 20 = neutral, 40 = stable/understeer)
        // Subtle authentic stagger for 1965 Dunlop R6 5.00-15 front vs 6.50-15 rear — agile turn-in, calm rear!
        let arb = setup.antiRollBias
        let muFrontLat = muBase * 0.95 * (1.0 - arb)
        let muRearLat = muBase * 1.11 * (1.0 + arb)

        // Powertrain: RPM <-> wheel speed coupling
        let ratio = gearRatios[s.gear]
        let totalRatio = ratio * finalDriveBase * setup.finalDriveRatioMultiplier
        let isEngaged = s.engineRunning && s.gear != 1 && s.shiftTimer <= 0.0
        var driveForceRear = 0.0

        if s.engineRunning {
            if !isEngaged {
                // Free-revving in Neutral or during clutch shift
                let targetRPM = s.throttleApplied > 0.05
                    ? idleRPM + (redlineRPM - idleRPM) * pow(s.throttleApplied, 0.85)
                    : idleRPM
                let revRate = targetRPM > s.rpm ? 7.5 : 3.6
                s.rpm += (targetRPM - s.rpm) * min(1.0, dt * revRate)
                s.rpm = min(revCutRPM, max(idleRPM * 0.9, s.rpm))
            } else {
                let wheelOmega = s.vz / wheelRadius
                let wheelRPM = abs(wheelOmega * totalRatio) * 60.0 / (2.0 * .pi)
                let isLowGearManeuver = (s.gear == 0 || s.gear == 2) // Reverse or 1st gear
                // Smooth clutch slip in Reverse / 1st so manoeuvring off the grass never stalls the car!
                let launchSlip = (s.throttleApplied > 0.1 && wheelRPM < 4200.0 && abs(s.vz) < 16.0)
                    || (isLowGearManeuver && abs(s.vz) < 11.0 && wheelRPM < idleRPM * 1.15)
                if launchSlip {
                    let targetLaunchRPM = max(wheelRPM, idleRPM + 2400.0 * s.throttleApplied)
                    s.rpm += (targetLaunchRPM - s.rpm) * min(1.0, dt * 8.0)
                } else {
                    s.rpm = max(idleRPM * 0.65, min(revCutRPM + 150, wheelRPM))
                }
                // Stall ONLY in higher gears (2nd-5th) when lugged to a stop without throttle
                if !isLowGearManeuver && abs(s.vz) < 0.8 && s.throttleApplied < 0.05 && s.rpm < idleRPM * 0.72 {
                    s.engineRunning = false
                    s.rpm = 0
                } else if s.rpm < revCutRPM {
                    let isReverse = (s.gear == 0)
                    // Gentle, controllable reverse throttle & speed limit (~23 mph)
                    let effThrottle = isReverse ? (abs(s.vz) > 10.5 ? 0.0 : s.throttleApplied * 0.65) : s.throttleApplied
                    let engTorque = engineTorqueNm(at: s.rpm) * effThrottle
                    // Realistic 1.5L V8 engine braking (~22-28 Nm at high revs — NEVER 400+ Nm lockup!)
                    let engBrake = (1.0 - effThrottle) * (0.0026 * s.rpm)
                    let netTorque = engTorque - engBrake
                    driveForceRear = (netTorque * totalRatio * drivetrainEfficiency / wheelRadius) * s.clutch
                }
            }
        }

        // Braking force split by Brake Bias slider (50%..70% front)
        let brakeDir: Double = s.vz > 0.15 ? -1.0 : (s.vz < -0.15 ? 1.0 : 0.0)
        let fBrakeTotal = brakePeakForce * s.brakeApplied
        let fzBrakeFront = fBrakeTotal * setup.frontBrakeFraction * brakeDir
        let fzBrakeRear = fBrakeTotal * (1.0 - setup.frontBrakeFraction) * brakeDir

        let fzReqFront = fzBrakeFront
        let fzReqRear = driveForceRear + fzBrakeRear

        // Tyre lateral & steering forces MUST scale strictly by ROLLING speed |vz| (never sideways shove |vx|!)
        // so turning or holding full lock when parked, stalled, or clipped sideways NEVER rotates the car!
        let groundSpeed = hypot(s.vx, s.vz)
        let rollingSpeed = abs(s.vz)
        let lateralSpeedScale = rollingSpeed < 0.55 ? 0.0 : min(1.0, (rollingSpeed - 0.55) / 3.2)

        // Slip angles (regularized at very low speed)
        let vAbs = max(rollingSpeed, 3.0)
        let alphaFront = atan2(s.vx + s.yawRate * frontCG, vAbs) - s.steerWheelAngle * (s.vz >= -0.5 ? 1.0 : -1.0)
        let alphaRear = atan2(s.vx - s.yawRate * rearCG, vAbs)

        // Friction capacity per axle
        let maxFrontLong = fzFront * muBase
        let maxFrontLat = fzFront * muFrontLat
        let maxRearLong = fzRear * muBase
        let maxRearLat = fzRear * muRearLat

        // Combine longitudinal demand with remaining lateral capacity (friction ellipse)
        // Floor remaining lateral grip smoothly so hard straight-line braking stays composed & controllable
        let fzFrontAct = max(-maxFrontLong, min(maxFrontLong, fzReqFront))
        let frontRemain = sqrt(max(0.0, 1.0 - pow(fzFrontAct / max(maxFrontLong, 1.0), 2)))
        var fxFront = -biasPlyLateral(alphaFront, stiffness: 8.8) * maxFrontLat * max(0.50, frontRemain) * lateralSpeedScale

        let fzRearAct = max(-maxRearLong, min(maxRearLong, fzReqRear))
        let rearRemain = sqrt(max(0.0, 1.0 - pow(fzRearAct / max(maxRearLong, 1.0), 2)))
        // Power-oversteer: heavy throttle near rear grip limit gently unloads lateral grip (never during braking!)
        let powerOversteer = (s.throttleApplied > 0.72 && fzReqRear > maxRearLong * 0.78) ? 0.85 : 1.0
        var fxRear = -biasPlyLateral(alphaRear, stiffness: 11.2) * maxRearLat * max(0.58, rearRemain) * powerOversteer * lateralSpeedScale

        // Solid standstill / stalled-car hold:
        // If stalled and not rolling significantly, dissipate any rival-clip shove cleanly with zero steering spin!
        let stalledCrawl = !s.engineRunning && rollingSpeed < 1.5
        if stalledCrawl {
            fxFront = 0; fxRear = 0
            s.vx *= exp(-9.5 * dt)
            s.vz *= exp(-7.5 * dt)
            s.yawRate *= exp(-11.0 * dt)
            if groundSpeed < 0.25 && abs(s.yawRate) < 0.03 {
                s.vx = 0; s.vz = 0; s.yawRate = 0
            }
        } else if groundSpeed < 0.35 && abs(fzReqRear) < 120.0 && s.throttleApplied < 0.05 {
            s.vx = 0; s.vz = 0; s.yawRate = 0
            fxFront = 0; fxRear = 0
        } else if abs(s.vz) < 1.2 && s.throttleApplied < 0.05 && s.brakeApplied > 0.05 {
            s.vx *= exp(-12.0 * dt)
            s.vz *= exp(-12.0 * dt)
            s.yawRate *= exp(-14.0 * dt)
            fxFront = 0; fxRear = 0
        }

        // Light yaw damping (never fights cornering turn-in; steadies straight-line heavy braking)
        var extraYawDamp = 0.0
        if groundSpeed > 3.0 {
            let straightBrake = s.brakeApplied > 0.25 && abs(s.steerInputSmoothed) < 0.25
            let dampCoeff = input.casEnabled ? 520.0 : (straightBrake ? 1050.0 : 210.0)
            extraYawDamp = -s.yawRate * dampCoeff
        }

        // Slip intensity for audio / rumble
        s.frontSlip = min(1.5, abs(alphaFront) / 0.19) * (abs(s.vz) > 4.0 ? 1.0 : 0.0)
        s.rearSlip = min(1.5, max(abs(alphaRear) / 0.19, abs(fzReqRear) / max(maxRearLong, 1.0) - 0.85)) * (abs(s.vz) > 4.0 ? 1.0 : 0.0)

        // Aerodynamic quadratic body drag (ZERO downforce!) + rolling resistance + slope gravity
        let speed = hypot(s.vx, s.vz)
        let aeroDrag = 0.5 * airDensity * dragCoeff * frontalArea * speed * speed
        let fDragZ = speed > 0.01 ? -aeroDrag * (s.vz / speed) : 0.0
        let fDragX = speed > 0.01 ? -aeroDrag * (s.vx / speed) : 0.0
        let grassDrag = (s.onGrassLeft && s.onGrassRight) ? 1850.0 : ((s.onGrassLeft || s.onGrassRight) ? 680.0 : 0.0)
        let fRollZ = -(s.vz > 0.2 ? totalWeight * rollingResist : (s.vz < -0.2 ? -totalWeight * rollingResist : 0.0)) - s.vz * (grassDrag * 0.04)
        let fSlopeZ = -totalWeight * sin(atan(s.trackSlope))

        // Rotate front axle force by steerAngle (small angle correction for drag while turning)
        let cosS = cos(s.steerWheelAngle)
        let sinS = sin(s.steerWheelAngle)
        let fxFrontBody = fxFront * cosS
        let fzFrontBody = fzFrontAct - fxFront * sinS

        let totalFx = fxFrontBody + fxRear + fDragX
        let totalFz = fzFrontBody + fzRearAct + fDragZ + fRollZ + fSlopeZ
        let yawTorque = frontCG * fxFrontBody - rearCG * fxRear + extraYawDamp

        // Car-frame equations of motion (with rotating-frame Coriolis terms)
        let ax = totalFx / mass - s.yawRate * s.vz
        let az = totalFz / mass + s.yawRate * s.vx
        let angAccel = yawTorque / yawInertia

        s.vx += ax * dt
        s.vz += az * dt
        s.yawRate += angAccel * dt
        // Tiny aerodynamic/mechanical yaw damping for numerical stability
        s.yawRate *= exp(-0.18 * dt)
        // Kinematic ceiling at walking speeds so stalling/crawling can never pivot the car on the spot
        if abs(s.vz) < 3.0 && !stalledCrawl {
            let maxKinYaw = abs(s.vz) / wheelbase * abs(tan(s.steerWheelAngle)) + (abs(s.vz) < 0.4 ? 0.0 : 0.02)
            if abs(s.yawRate) > maxKinYaw {
                s.yawRate = s.yawRate >= 0 ? maxKinYaw : -maxKinYaw
            }
        }
        s.yaw += s.yawRate * dt
        while s.yaw >= 2 * .pi { s.yaw -= 2 * .pi }
        while s.yaw < 0 { s.yaw += 2 * .pi }

        // Stop tiny creep in reverse/neutral
        if abs(s.vz) < 0.08 && abs(s.vx) < 0.08 && s.throttleApplied < 0.02 { s.vz = 0; s.vx = 0 }

        // Integrate world XZ
        let cosY = cos(s.yaw), sinY = sin(s.yaw)
        s.x += (cosY * s.vx + sinY * s.vz) * dt
        s.z += (-sinY * s.vx + cosY * s.vz) * dt

        // G-meters and suspension pitch/roll
        let trueLongA = totalFz / mass
        let trueLatA = totalFx / mass
        s.longitudinalAccel += (trueLongA - s.longitudinalAccel) * min(1.0, dt * 10.0)
        s.longG = trueLongA / gravity
        s.latG = trueLatA / gravity
        // Positive pitch lifts nose (+Z toward +Y). Braking (longG < 0) DIVES the front suspension (pitch < 0)!
        let targetPitch = s.longG * 0.032 + atan(s.trackSlope) * 0.92
        let targetRoll = s.latG * 0.032
        s.pitch += (targetPitch - s.pitch) * min(1.0, dt * 10.0)
        s.roll += (targetRoll - s.roll) * min(1.0, dt * 10.0)

        // Track projection
        let proj = track.project(x: s.x, z: s.z, hintIndex: s.segmentIndex)
        s.segmentIndex = proj.index
        s.segmentT = proj.t
        s.trackS = proj.s
        s.latOffset = proj.latOffset
        s.trackSlope = proj.slope

        // Grass/kerb bumps
        if s.onGrassLeft || s.onGrassRight {
            rng = rng &* 1664525 &+ 1013904223
            let jitter = Double((rng >> 16) & 0xFF) / 255.0
            s.bumpIntensity = min(1.0, (abs(s.vz) / 40.0) * (0.45 + 0.55 * jitter))
            if s.rideHeight <= 0.001 && jitter > 0.88 && abs(s.vz) > 12.0 {
                s.verticalVel = 0.65 * jitter
            }
        } else if s.onKerbLeft || s.onKerbRight {
            s.bumpIntensity = min(0.7, abs(s.vz) / 50.0) * 0.55
        } else {
            s.bumpIntensity = 0
        }

        // Vertical bounce
        if s.rideHeight > 0 || s.verticalVel > 0 {
            s.verticalVel -= gravity * 1.4 * dt
            s.rideHeight += s.verticalVel * dt
            if s.rideHeight <= 0 {
                s.rideHeight = 0
                s.verticalVel = 0
            }
        }
        s.y = proj.y + s.rideHeight

        // Solid tree trunk collisions (exact same `track.trees` rendered in 3D)
        if abs(s.latOffset) > track.halfWidth + TrackData.minTreeRunOff - 2.2 {
            let carRadius = 1.02
            for tree in track.trees {
                let dx = s.x - tree.x
                let dz = s.z - tree.z
                let minD = carRadius + tree.trunkRadius
                let d2 = dx * dx + dz * dz
                if d2 < minD * minD {
                    let d = max(1e-4, sqrt(d2))
                    let nx = dx / d, nz = dz / d
                    // Push cleanly outside solid trunk
                    s.x = tree.x + nx * (minD + 0.08)
                    s.z = tree.z + nz * (minD + 0.08)
                    let wx = cos(s.yaw) * s.vx + sin(s.yaw) * s.vz
                    let wz = -sin(s.yaw) * s.vx + cos(s.yaw) * s.vz
                    let vn = wx * nx + wz * nz
                    let speed = hypot(wx, wz)
                    if vn < 0 {
                        let newWx = wx - 1.32 * vn * nx
                        let newWz = wz - 1.32 * vn * nz
                        s.vx = (cos(s.yaw) * newWx - sin(s.yaw) * newWz) * 0.48
                        s.vz = (sin(s.yaw) * newWx + cos(s.yaw) * newWz) * 0.48
                        s.yawRate += (nx * wz - nz * wx) * 0.045
                    }
                    s.impactForce = max(s.impactForce, min(1.0, max(0.42, speed / 12.0)))
                    if speed > 11.5 {
                        s.fenceCrashTimer = 1.9
                        s.impactForce = 1.0
                    }
                    break
                }
            }
        }

        // Solid perimeter catch fence (road half-width + generous 15.0 m run-off; NEVER pass-through!)
        let fenceLimit = track.halfWidth + TrackData.fenceRunOff - 0.85
        if abs(s.latOffset) > fenceLimit {
            let samp = track.sample(index: proj.index, t: proj.t)
            let sideSign: Double = s.latOffset > 0 ? 1.0 : -1.0
            let clampedLat = sideSign * (fenceLimit - 0.08)
            s.x = samp.x + samp.rx * clampedLat
            s.z = samp.z + samp.rz * clampedLat
            s.latOffset = clampedLat

            // Reflect outward velocity back off the solid fence (both slow scrubs AND high-speed crashes!)
            let wx = cos(s.yaw) * s.vx + sin(s.yaw) * s.vz
            let wz = -sin(s.yaw) * s.vx + cos(s.yaw) * s.vz
            let outward = (wx * samp.rx + wz * samp.rz) * sideSign
            let impactSpeed = max(0.0, outward) + abs(s.vz * 0.30)
            if outward > 0 {
                let rxOut = samp.rx * sideSign
                let rzOut = samp.rz * sideSign
                let newWx = wx - 1.38 * outward * rxOut
                let newWz = wz - 1.38 * outward * rzOut
                s.vx = (cos(s.yaw) * newWx - sin(s.yaw) * newWz) * 0.62
                s.vz = (sin(s.yaw) * newWx + cos(s.yaw) * newWz) * 0.62
            } else {
                s.vz *= 0.68
            }

            if impactSpeed > 16.0 {
                s.fenceCrashTimer = 1.9
                s.impactForce = 1.0
                s.yawRate += -sideSign * 1.4
            } else {
                s.impactForce = max(s.impactForce, min(0.88, max(0.32, impactSpeed / 16.0)))
                s.yawRate += -sideSign * min(0.8, impactSpeed * 0.06)
            }
        }
    }
}
