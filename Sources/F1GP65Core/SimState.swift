import Foundation

public enum AppScreen: Equatable, Sendable {
    case title
    case tracks
    case session
    case driverName
    case pits
    case grid
    case racing
    case results
}

public enum SessionMode: Int, CaseIterable, Sendable {
    case practice = 0
    case competition = 1

    public var displayName: String {
        switch self {
        case .practice: return "PRACTICE"
        case .competition: return "COMPETITION"
        }
    }
}

public enum RacePhase: Equatable, Sendable {
    case practice
    case qualifying
    case startingLights(elapsed: Double)
    case race
    case finished
}

public struct RivalCar: Sendable {
    public let profile: DriverProfile
    public var x: Double = 0
    public var y: Double = 0
    public var z: Double = 0
    public var yaw: Double = 0
    public var trackS: Double = 0
    public var latOffset: Double = 0
    public var targetLatOffset: Double = 0
    public var speed: Double = 0
    public var segmentIndex: Int = 0
    public var lap: Int = 0
    public var bestLap: Double? = nil
    public var currentLapStart: Double = 0
    public var finished: Bool = false
    public var totalTime: Double = 0
    public var retired: Bool = false
    public var passedHalfway: Bool = false
    /// Estimated RPM for Doppler-shifted rival V8 sound
    public var estRPM: Double {
        let mph = speed * 2.23693629
        if mph < 4 { return 1800 }
        let band = mph.truncatingRemainder(dividingBy: 31.0) / 31.0
        return 5600 + band * 4800
    }
}

public struct ReplayKeyframe: Sendable {
    public let time: Double
    public let carX: [Float]
    public let carY: [Float]
    public let carZ: [Float]
    public let carYaw: [Float]
    public let carSpeed: [Float]
}

public final class RaceReplayRecorder {
    public var frames: [ReplayKeyframe] = []
    private var nextSampleTime = 0.0
    public init() {}

    public func reset() {
        frames.removeAll(keepingCapacity: true)
        nextSampleTime = 0
    }

    public func recordIfDue(time: Double, player: CarPhysicsState, rivals: [RivalCar]) {
        guard time >= nextSampleTime, frames.count < 12000 else { return }
        nextSampleTime = time + 0.05 // 20 Hz keyframes
        var xs = [Float](repeating: 0, count: 20)
        var ys = [Float](repeating: 0, count: 20)
        var zs = [Float](repeating: 0, count: 20)
        var yaws = [Float](repeating: 0, count: 20)
        var sps = [Float](repeating: 0, count: 20)
        xs[0] = Float(player.x); ys[0] = Float(player.y); zs[0] = Float(player.z)
        yaws[0] = Float(player.yaw); sps[0] = Float(player.speedMS)
        for r in rivals where r.profile.id < 20 {
            let i = r.profile.id
            xs[i] = Float(r.x); ys[i] = Float(r.y); zs[i] = Float(r.z)
            yaws[i] = Float(r.yaw); sps[i] = Float(r.speed)
        }
        frames.append(ReplayKeyframe(time: time, carX: xs, carY: ys, carZ: zs, carYaw: yaws, carSpeed: sps))
    }
}

/// Complete game & simulation state for F1 GP 65 (typed Swift — no 6502 memory map).
public final class GameSim {
    public var screen: AppScreen = .title
    public var trackID: TrackID = .silverstone65
    public var track: TrackData = TrackData.load(.silverstone65)
    public var sessionMode: SessionMode = .practice
    public var raceClass: RaceClass = .amateur
    public var raceLaps: Int = 5
    public var playerName: String = "A. FRASER"
    public var setup: CarSetup = CarSetup.load(for: .silverstone65, fallback: TrackData.load(.silverstone65).recommendedSetup)

    // Session state
    public var phase: RacePhase = .practice
    public var paused: Bool = false
    public var showMap: Bool = true
    public var cleanHUD: Bool = false // F12 toggles clean cockpit view (no pills/mirrors)
    public var lineMode: RacingLineMode = .conservative
    public var soundOn: Bool = true
    public var casEnabled: Bool = true
    public var demoActive: Bool = false

    // Grid & cars
    public var profiles: [DriverProfile] = FictionalGrid.makeGrid(playerName: "A. FRASER")
    public var player = CarPhysicsState()
    public var rivals: [RivalCar] = []
    public var gridOrder: [Int] = Array(0..<20) // driver IDs in P1..P20 order
    public var standings: [Int] = Array(0..<20)
    public var qualifyingTimes: [Int: Double] = [:]

    // Timing & progress
    public var sessionTime: Double = 0
    public var lapNumber: Int = 1
    public var lapStartTime: Double = 0
    public var lastLapTime: Double? = nil
    public var bestLapTime: Double? = nil
    public var qualifyingDuration: Double = 180.0 // 3 minutes
    public var passedHalfway: Bool = false
    public var totalDistancePlayer: Double = 0
    public var prevTrackS: Double = 0
    public var lastFinishPlace: Int = 1
    public var alertBanner: String? = nil
    public var alertTimer: Double = 0

    // Replay & racing line
    public let replay = RaceReplayRecorder()
    public var lastReplay: [ReplayKeyframe] = []
    public var racingLine: RacingLine = RacingLine.build(for: TrackData.load(.silverstone65))

    // Audio & rumble outputs (read by app shell)
    public var playerRumble = RumbleOutput()
    public var rng: UInt32 = 0x1965_0033

    // Steering / AI tuning
    public var menuCursor: Int = 0
    public var pitSliderIndex: Int = 0

    // Fixed timestep accumulator
    private var accum = 0.0
    private let fixedDT = 1.0 / 120.0

    public init() {
        loadTrack(.silverstone65)
    }

    public func loadTrack(_ id: TrackID) {
        trackID = id
        track = TrackData.load(id)
        setup = CarSetup.load(for: id, fallback: track.recommendedSetup)
        racingLine = RacingLine.build(for: track)
        resetSessionForTrack(toPhase: .practice)
    }

    public func rebuildProfiles() {
        profiles = FictionalGrid.makeGrid(playerName: playerName)
    }

    public func startPractice(demo: Bool = false) {
        rebuildProfiles()
        sessionMode = .practice
        demoActive = demo
        resetSessionForTrack(toPhase: .practice)
        // Put the player right at the start straight with engine running & 1st gear ready? No, warm rolling in demo, cold start on grid in play!
        if demo {
            player.engineRunning = true
            player.rpm = 5400
            player.gear = 3
            player.vz = 32.0
        }
        screen = .racing
        paused = false
    }

    public func startQualifying() {
        rebuildProfiles()
        sessionMode = .competition
        demoActive = false
        resetSessionForTrack(toPhase: .qualifying)
        // Spawn rivals spread smoothly round the circuit so qualifying has live traffic
        for i in 0..<rivals.count {
            let frac = Double(i + 1) / Double(rivals.count + 1)
            let idx = Int(frac * Double(track.count)) % track.count
            let samp = track.sample(index: idx, t: 0)
            let lat = ((i % 2 == 0) ? -1.8 : 1.8)
            rivals[i].segmentIndex = idx
            rivals[i].trackS = track.points[idx].s
            rivals[i].latOffset = lat
            rivals[i].targetLatOffset = lat
            rivals[i].x = samp.x + samp.rx * lat
            rivals[i].y = samp.y
            rivals[i].z = samp.z + samp.rz * lat
            rivals[i].yaw = atan2(samp.tx, samp.tz)
            rivals[i].speed = samp.aiSpeed * rivals[i].profile.skill * raceClass.aiPaceScale * 0.90
            rivals[i].lap = 1
            rivals[i].currentLapStart = 0
        }
        screen = .racing
        paused = false
    }

    public func finishQualifyingAndShowGrid() {
        // Estimate remaining AI qualifying laps smoothly if they haven't completed one
        let baseLap = track.estimatedLapSeconds / max(0.82, raceClass.aiPaceScale)
        for i in 0..<rivals.count where rivals[i].bestLap == nil {
            let skillFactor = rivals[i].profile.skill
            rng = rng &* 1664525 &+ 1013904223
            let jitter = (Double((rng >> 16) & 0xFF) / 255.0 - 0.5) * 1.4
            rivals[i].bestLap = baseLap / skillFactor + jitter
        }
        qualifyingTimes.removeAll()
        var times: [(Int, Double)] = []
        if let pt = bestLapTime {
            qualifyingTimes[0] = pt
            times.append((0, pt))
        } else {
            times.append((0, 999.0))
        }
        for r in rivals {
            let t = r.bestLap ?? 999.0
            if r.bestLap != nil { qualifyingTimes[r.profile.id] = t }
            times.append((r.profile.id, t))
        }
        times.sort { $0.1 < $1.1 }
        gridOrder = times.map { $0.0 }
        standings = gridOrder
        screen = .grid
    }

    public func startRaceFromGrid() {
        rebuildProfiles()
        demoActive = false
        phase = .startingLights(elapsed: 0)
        sessionTime = 0
        lapNumber = 1
        lapStartTime = 0
        lastLapTime = nil
        bestLapTime = nil
        passedHalfway = false
        totalDistancePlayer = 0
        paused = false
        replay.reset()

        // 2x2 staggered 1965 starting grid behind the start/finish line (6m per row)
        rivals = profiles.dropFirst().map { RivalCar(profile: $0) }
        for (pos, driverID) in gridOrder.enumerated() {
            let row = pos / 2
            let col = pos % 2
            let backDist = 10.0 + Double(row) * 7.5 + (col == 1 ? 2.8 : 0.0)
            let s = track.wrapS(track.lengthMetres - backDist)
            let idx = indexForS(s)
            let lat = (col == 0 ? -2.4 : 2.4)
            if driverID == 0 {
                Lotus33Physics.place(&player, on: track, index: idx, latOffset: lat)
                prevTrackS = player.trackS
            } else if let rIdx = rivals.firstIndex(where: { $0.profile.id == driverID }) {
                let samp = track.sample(index: idx, t: 0)
                rivals[rIdx].segmentIndex = idx
                rivals[rIdx].trackS = s
                rivals[rIdx].latOffset = lat
                rivals[rIdx].targetLatOffset = lat
                rivals[rIdx].x = samp.x + samp.rx * lat
                rivals[rIdx].y = samp.y
                rivals[rIdx].z = samp.z + samp.rz * lat
                rivals[rIdx].yaw = atan2(samp.tx, samp.tz)
                rivals[rIdx].speed = 0
                rivals[rIdx].lap = 1
                rivals[rIdx].finished = false
                rivals[rIdx].retired = false
                rivals[rIdx].totalTime = 0
            }
        }
        screen = .racing
        alertBanner = "START ENGINE (T / Y)"
        alertTimer = 4.5
    }

    private func resetSessionForTrack(toPhase: RacePhase) {
        phase = toPhase
        sessionTime = 0
        lapNumber = 1
        lapStartTime = 0
        lastLapTime = nil
        bestLapTime = nil
        passedHalfway = false
        totalDistancePlayer = 0
        alertBanner = nil
        alertTimer = 0
        rivals = profiles.dropFirst().map { RivalCar(profile: $0) }
        Lotus33Physics.place(&player, on: track, index: track.wrapIndex(-12), latOffset: -1.8)
        prevTrackS = player.trackS
        gridOrder = Array(0..<20)
        standings = Array(0..<20)
        if toPhase == .practice && !demoActive {
            alertBanner = "HOLD T TO START · Q FOR 1ST"
            alertTimer = 4.0
        }
    }

    private func indexForS(_ s: Double) -> Int {
        let target = track.wrapS(s)
        var lo = 0, hi = track.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if track.points[mid].s <= target { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    public var playerPosition: Int {
        (standings.firstIndex(of: 0) ?? 0) + 1
    }

    public var qualifyingRemaining: Double {
        max(0, qualifyingDuration - sessionTime)
    }

    /// Update simulation by real frame delta `frameDT`.
    public func tick(frameDT: Double, rawInput: DriverInput) {
        guard screen == .racing, !paused else {
            playerRumble = RumbleOutput()
            return
        }
        let clamped = min(0.05, max(0.0, frameDT))
        accum += clamped
        var input = rawInput

        while accum >= fixedDT {
            accum -= fixedDT
            if demoActive {
                input = computeAutoDriverInput()
            }
            stepFixed(dt: fixedDT, input: input)
            input.shiftUp = false
            input.shiftDown = false
        }
    }

    private func stepFixed(dt: Double, input: DriverInput) {
        if alertTimer > 0 {
            alertTimer = max(0, alertTimer - dt)
            if alertTimer == 0 { alertBanner = nil }
        }

        // Handle starting lights sequence
        var effectiveInput = input
        var carsCanMove = true
        if case .startingLights(let elapsed) = phase {
            let next = elapsed + dt
            carsCanMove = false
            effectiveInput.throttle = min(effectiveInput.throttle, 1.0)
            // Player can start engine & rev freely on the grid!
            if next >= 5.2 {
                phase = .race
                alertBanner = "GO!"
                alertTimer = 1.4
                carsCanMove = true
            } else {
                phase = .startingLights(elapsed: next)
                if next > 4.0 { alertBanner = "GET SET" }
                else if next > 1.8 { alertBanner = "HOLD" }
            }
        }

        if carsCanMove {
            sessionTime += dt
            Lotus33Physics.step(&player, input: effectiveInput, setup: setup, track: track, dt: dt, rng: &rng)
        } else {
            // Allow starter & free-revving in neutral on the grid without jumping the start
            var gridIn = effectiveInput
            gridIn.brake = 1.0
            let savedGear = player.gear
            player.gear = 1
            Lotus33Physics.step(&player, input: gridIn, setup: setup, track: track, dt: dt, rng: &rng)
            player.gear = savedGear
            player.vz = 0; player.vx = 0; player.yawRate = 0
        }

        // Update AI rivals during qualifying & race
        if phase == .qualifying || phase == .race {
            updateRivals(dt: dt)
            resolveSolidCarCollisions()
            updateStandings()
        }

        // Track lap crossing for player
        updatePlayerLapProgress()

        // Qualifying timer expiration
        if phase == .qualifying && sessionTime >= qualifyingDuration {
            alertBanner = "TIME UP"
            alertTimer = 2.0
            finishQualifyingAndShowGrid()
            return
        }

        // Record replay during race
        if phase == .race {
            replay.recordIfDue(time: sessionTime, player: player, rivals: rivals)
        }

        // Compute rumble output
        playerRumble = RoadFeel.compute(player: player)
    }

    private func updatePlayerLapProgress() {
        let len = track.lengthMetres
        var ds = player.trackS - prevTrackS
        if ds < -len * 0.5 {
            // Crossed start/finish forward!
            ds += len
            if passedHalfway && player.vz > 1.0 {
                let lapTime = sessionTime - lapStartTime
                if lapTime > 12.0 {
                    lastLapTime = lapTime
                    if bestLapTime == nil || lapTime < bestLapTime! {
                        bestLapTime = lapTime
                    }
                    if phase == .race {
                        if lapNumber >= raceLaps {
                            phase = .finished
                            lastFinishPlace = playerPosition
                            lastReplay = replay.frames
                            screen = .results
                        } else {
                            lapNumber += 1
                            if lapNumber == raceLaps {
                                alertBanner = "FINAL LAP"
                                alertTimer = 2.4
                            }
                        }
                    } else {
                        lapNumber += 1
                    }
                }
                lapStartTime = sessionTime
                passedHalfway = false
            }
        } else if ds > len * 0.5 {
            ds -= len
        }
        prevTrackS = player.trackS
        if ds > 0 { totalDistancePlayer += ds }
        if player.trackS > len * 0.42 && player.trackS < len * 0.65 {
            passedHalfway = true
        }
    }

    private func updateRivals(dt: Double) {
        let len = track.lengthMetres
        let classScale = raceClass.aiPaceScale
        let fdScale = 1.0 // AI uses balanced track gearing

        for i in 0..<rivals.count {
            if rivals[i].retired || rivals[i].finished { continue }
            let seg = rivals[i].segmentIndex
            let samp = track.sample(index: seg, t: 0)
            let lookIdx = track.wrapIndex(seg + 10)
            let lookSpeed = track.points[lookIdx].aiSpeed

            // Per-marque balanced character: blend straight-line pace vs cornering & braking traits
            let liv = rivals[i].profile.livery
            let cornerFactor = min(1.0, abs(samp.curvature) / 0.018)
            let traitPace = liv.straightScale * (1.0 - cornerFactor) + liv.cornerScale * cornerFactor
            let topCap = 71.5 * fdScale * liv.straightScale
            let targetV = min(topCap,
                min(samp.aiSpeed, lookSpeed * 1.04) * rivals[i].profile.skill * classScale * traitPace)

            // Smooth acceleration / braking scaled by marque traits
            if rivals[i].speed < targetV {
                let a = max(1.4, (6.8 - 0.070 * rivals[i].speed) * liv.accelScale)
                rivals[i].speed = min(targetV, rivals[i].speed + a * dt)
            } else {
                let d = 10.2 * liv.brakeScale
                rivals[i].speed = max(targetV, rivals[i].speed - d * dt)
            }

            // Racing line offset: hug apex slightly based on curvature
            let apexLat = max(-(track.halfWidth - 1.6), min(track.halfWidth - 1.6, samp.curvature * 190.0))
            var desiredLat = apexLat + Double((i % 3) - 1) * 0.45
            // Steer gently around the player if coming up behind
            let dsToPlayer = wrappedDeltaS(from: rivals[i].trackS, to: player.trackS, length: len)
            if dsToPlayer > 0 && dsToPlayer < 18.0 && abs(rivals[i].latOffset - player.latOffset) < 2.4 {
                desiredLat = player.latOffset > 0 ? player.latOffset - 3.0 : player.latOffset + 3.0
                desiredLat = max(-(track.halfWidth - 1.3), min(track.halfWidth - 1.3, desiredLat))
            }
            rivals[i].latOffset += (desiredLat - rivals[i].latOffset) * min(1.0, dt * 2.2)

            // Advance along circuit
            let prevS = rivals[i].trackS
            let nextS = track.wrapS(prevS + rivals[i].speed * dt)
            rivals[i].trackS = nextS
            if nextS > len * 0.42 && nextS < len * 0.65 {
                rivals[i].passedHalfway = true
            }
            if nextS < prevS - len * 0.5 {
                let lapT = sessionTime - rivals[i].currentLapStart
                let minValidLap = max(25.0, track.estimatedLapSeconds * 0.65)
                if rivals[i].passedHalfway && lapT > minValidLap {
                    if rivals[i].bestLap == nil || lapT < rivals[i].bestLap! {
                        rivals[i].bestLap = lapT
                    }
                    if phase == .race {
                        if rivals[i].lap >= raceLaps {
                            rivals[i].finished = true
                            rivals[i].totalTime = sessionTime
                        } else {
                            rivals[i].lap += 1
                        }
                    } else {
                        rivals[i].lap += 1
                    }
                }
                rivals[i].passedHalfway = false
                rivals[i].currentLapStart = sessionTime
            }

            // Advance segment index smoothly
            while track.points[track.wrapIndex(rivals[i].segmentIndex + 1)].s > track.points[rivals[i].segmentIndex].s
                    && nextS >= track.points[track.wrapIndex(rivals[i].segmentIndex + 1)].s {
                rivals[i].segmentIndex = track.wrapIndex(rivals[i].segmentIndex + 1)
            }
            if nextS < prevS - len * 0.5 { rivals[i].segmentIndex = 0 }
            let segP = track.points[rivals[i].segmentIndex]
            let t = max(0.0, min(1.0, (nextS - segP.s) / max(segP.ds, 0.1)))
            let p = track.sample(index: rivals[i].segmentIndex, t: t)
            rivals[i].x = p.x + p.rx * rivals[i].latOffset
            rivals[i].y = p.y
            rivals[i].z = p.z + p.rz * rivals[i].latOffset
            rivals[i].yaw = atan2(p.tx, p.tz)
        }
    }

    private func resolveSolidCarCollisions() {
        let minDistX = 1.68 // car width
        let minDistZ = 3.55 // car length
        for i in 0..<rivals.count where !rivals[i].retired {
            let dx = rivals[i].x - player.x
            let dz = rivals[i].z - player.z
            let d = hypot(dx, dz)
            if d > 4.2 { continue }
            // Transform delta into player car frame
            let cosY = cos(player.yaw), sinY = sin(player.yaw)
            let localX = dx * cosY - dz * sinY
            let localZ = dx * sinY + dz * cosY
            if abs(localX) < minDistX && abs(localZ) < minDistZ {
                let overlapX = minDistX - abs(localX)
                let overlapZ = minDistZ - abs(localZ)
                let relSpeed = abs(player.vz - rivals[i].speed)
                player.impactForce = max(player.impactForce, min(1.0, relSpeed / 14.0 + 0.18))
                let clipScale = (!player.engineRunning && abs(player.vz) < 1.5) ? 0.35 : 1.0
                if overlapX < overlapZ {
                    let pushDir = localX >= 0 ? -1.0 : 1.0
                    let push = overlapX * 0.55
                    player.x += pushDir * push * cosY
                    player.z -= pushDir * push * sinY
                    player.vx += pushDir * 1.8 * clipScale
                    player.yawRate += pushDir * 0.25 * clipScale
                    rivals[i].latOffset -= pushDir * push * 0.7
                } else {
                    let pushDir = localZ >= 0 ? -1.0 : 1.0
                    player.x += pushDir * overlapZ * 0.6 * sinY
                    player.z += pushDir * overlapZ * 0.6 * cosY
                    let avgSpeed = (player.vz + rivals[i].speed) * 0.5
                    player.vz = avgSpeed * (localZ >= 0 ? 0.92 : 1.02)
                    rivals[i].speed = max(5.0, avgSpeed * (localZ >= 0 ? 1.03 : 0.90))
                    if relSpeed > 12.0 {
                        player.yawRate += (localX >= 0 ? -1 : 1) * 0.65 * clipScale
                    }
                }
            }
        }
    }

    private func updateStandings() {
        var scores: [(Int, Double)] = []
        let len = track.lengthMetres
        if phase == .qualifying {
            scores.append((0, bestLapTime.map { -$0 } ?? -9999.0))
            for r in rivals {
                scores.append((r.profile.id, r.bestLap.map { -$0 } ?? -9999.0))
            }
        } else {
            scores.append((0, Double(lapNumber - 1) * len + player.trackS))
            for r in rivals {
                let sc = r.finished ? Double(raceLaps + 1) * len - r.totalTime : Double(r.lap - 1) * len + r.trackS
                scores.append((r.profile.id, sc))
            }
        }
        scores.sort { $0.1 > $1.1 }
        standings = scores.map { $0.0 }
    }

    /// Smooth speed-adaptive Pure Pursuit demo/auto-driver following the safe racing line
    /// with full kinematic braking lookahead, yaw damping, and clean upshift/downshift timing.
    private func computeAutoDriverInput() -> DriverInput {
        var inp = DriverInput()
        inp.digitalSteer = false
        inp.casEnabled = true
        if !player.engineRunning {
            inp.starter = true
            return inp
        }
        if player.gear < 2 {
            inp.shiftUp = true
            return inp
        }

        let v = max(0.0, player.vz)
        let line = racingLine.conservative

        // 1. Speed-adaptive Pure Pursuit lookahead (smooth in hairpins, calm & steady at 140 mph)
        let lookDist = max(8.2, min(26.0, 6.8 + v * 0.31))
        var accDist = 0.0
        var lookSeg = player.segmentIndex
        var steps = 0
        while accDist < lookDist && steps < 40 {
            accDist += max(1.0, track.points[lookSeg].ds)
            lookSeg = track.wrapIndex(lookSeg + 1)
            steps += 1
        }
        let targetPt = line[lookSeg]
        let dx = targetPt.x - player.x
        let dz = targetPt.z - player.z
        let dist = max(2.0, hypot(dx, dz))
        let desiredYaw = atan2(dx, dz)
        var alpha = desiredYaw - player.yaw
        while alpha > .pi { alpha -= 2 * .pi }
        while alpha < -.pi { alpha += 2 * .pi }

        // Exact pure-pursuit curvature + front-wheel angle, normalized to current speed-dependent lock.
        // Damp ONLY excess yaw rate above the corner's steady-state yaw rate so we never fight turn-in!
        let vSteer = max(7.0, v)
        let curLock = min(Lotus33Physics.maxSteerAngle, atan(Lotus33Physics.wheelbase * 1.70 * Lotus33Physics.gravity / (vSteer * vSteer)) + 0.042)
        let ppCurv = 2.0 * sin(alpha) / dist
        let ppAngle = atan(Lotus33Physics.wheelbase * ppCurv)
        let targetYawRate = v * ppCurv
        let excessYaw = player.yawRate - targetYawRate
        let desiredRatio = max(-1.0, min(1.0, (ppAngle / max(0.04, curLock)) - excessYaw * 0.18))

        // Exact inverse of Lotus33Physics.shapeSteer(raw) = 0.42*u + 0.58*u^2 (0.02 deadzone)
        // so Pure Pursuit commands map 1:1 linearly onto front-wheel lock.
        let mag = abs(desiredRatio)
        let rawMag: Double
        if mag < 1e-4 {
            rawMag = 0.0
        } else {
            let u = (-0.42 + sqrt(0.42 * 0.42 + 4.0 * 0.58 * mag)) / (2.0 * 0.58)
            rawMag = min(1.0, 0.02 + u * 0.98)
        }
        inp.steer = desiredRatio < 0 ? -rawMag : rawMag

        // 2. Full kinematic braking lookahead using TRUE track curvature (never ppCurv, to avoid brake-loop!)
        let roadCurv = abs(track.points[player.segmentIndex].curvature)
        var vLimit = min(line[player.segmentIndex].speed * 0.85, 67.0)
        // Extra corner-entry/mid-corner grip cap for very tight hairpins (R < 50 m)
        if roadCurv > 0.020 {
            vLimit = min(vLimit, sqrt(0.94 * Lotus33Physics.gravity / roadCurv))
        }
        var scanDist = 0.0
        var scanSeg = player.segmentIndex
        let brakeCap = 7.0 // conservative deceleration (m/s^2) leaving ample bias-ply grip margin
        for _ in 0..<68 {
            scanDist += max(1.0, track.points[scanSeg].ds)
            scanSeg = track.wrapIndex(scanSeg + 1)
            let aheadCurv = abs(track.points[scanSeg].curvature)
            var vAhead = line[scanSeg].speed * 0.85
            if aheadCurv > 0.020 {
                vAhead = min(vAhead, sqrt(0.94 * Lotus33Physics.gravity / aheadCurv))
            }
            let vAllow = sqrt(vAhead * vAhead + 2.0 * brakeCap * scanDist)
            if vAllow < vLimit { vLimit = vAllow }
            if scanDist > 260.0 { break }
        }
        // Gently ease speed if drifting slightly wide off the track edge
        let offRatio = abs(player.latOffset) / max(1.0, track.halfWidth - 0.8)
        if offRatio > 0.80 {
            vLimit *= max(0.65, 1.0 - (offRatio - 0.80) * 1.0)
        }

        // Smooth throttle / brake modulation + natural 1965 throttle-feathering when catching a slide
        // and gentle trail-brake taper when turning hard (prevents split-mu kerb/grass spins!)
        let slideScale = max(0.20, 1.0 - max(0.0, abs(excessYaw) - 0.18) * 1.8 - max(0.0, abs(player.vx) - 2.2) * 0.25)
        let brakeCapSteer = max(0.45, 1.0 - max(0.0, abs(desiredRatio) - 0.30) * 0.70)
        let vErr = vLimit - v
        if vErr > 2.0 {
            inp.throttle = (abs(alpha) > 0.20 ? 0.55 : 1.0) * slideScale
            inp.brake = 0.0
        } else if vErr > -0.8 {
            inp.throttle = max(0.14, min(0.85, 0.30 + (vErr + 0.8) * 0.18)) * slideScale
            inp.brake = 0.0
        } else {
            inp.throttle = 0.0
            inp.brake = min(0.95 * brakeCapSteer, (-vErr - 0.5) / 6.5)
        }

        // 3. Clean shift timing (upshift near 12 o'clock redline, downshift cleanly under braking)
        if player.shiftTimer <= 0 {
            if player.rpm > 10150 && player.gear < 6 && inp.brake < 0.15 {
                inp.shiftUp = true
            } else if player.gear > 2 {
                let downThreshold = inp.brake > 0.25 ? 7300.0 : 6200.0
                if player.rpm < downThreshold {
                    inp.shiftDown = true
                }
            }
        }
        return inp
    }

    @inline(__always)
    private func wrappedDeltaS(from a: Double, to b: Double, length: Double) -> Double {
        var d = b - a
        if d < -length * 0.5 { d += length }
        if d > length * 0.5 { d -= length }
        return d
    }

    public func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "%d:%04.1f", mins, secs)
    }

    public func formatCountdown(_ seconds: Double) -> String {
        let clamped = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}
