import XCTest
@testable import F1GP65Core

final class PhysicsTests: XCTestCase {
    func testPeriodTracksLoad() {
        XCTAssertEqual(TrackID.allCases, [
            .silverstone65,
            .brandsHatch64,
            .oultonPark63,
            .snetterton63,
        ])
        for id in TrackID.allCases {
            let t = TrackData.load(id)
            XCTAssertGreaterThan(t.lengthMetres, 2500)
            XCTAssertGreaterThan(t.points.count, 500)
            XCTAssertGreaterThan(t.trees.count, 100)
            print("\(id.rawValue): \(Int(t.lengthMetres))m, width=\(t.roadWidthMetres)m, pits=\(t.stands.filter { $0.kind == 1 }.count), stands=\(t.stands.count), trees=\(t.trees.count), est=\(t.estimatedLapSeconds)s")
        }
    }

    func testCleanRoomHistoricTracksMetadata() {
        let bh = TrackData.load(.brandsHatch64)
        XCTAssertGreaterThan(bh.lengthMetres, 3850)
        XCTAssertEqual(bh.stands.filter { $0.kind == 1 }.count, 3)

        let op = TrackData.load(.oultonPark63)
        XCTAssertGreaterThan(op.lengthMetres, 4250)
        XCTAssertEqual(op.stands.filter { $0.kind == 1 }.count, 3)

        let sn = TrackData.load(.snetterton63)
        XCTAssertGreaterThan(sn.lengthMetres, 3150)
        XCTAssertEqual(sn.stands.filter { $0.kind == 1 }.count, 3)
    }

    func testRivalTeamProfilesDifferAndStayBalanced() {
        for liv in TeamLivery.allCases {
            let avg = (liv.straightScale + liv.cornerScale + liv.accelScale + liv.brakeScale) * 0.25
            XCTAssertEqual(avg, 1.008, accuracy: 0.02, "\(liv.teamName) traits should be balanced trade-offs")
        }
        // Rossetti is faster in a straight line; Caledonia is quicker through corners
        XCTAssertGreaterThan(TeamLivery.rossetti.straightScale, TeamLivery.caledonia.straightScale)
        XCTAssertGreaterThan(TeamLivery.caledonia.cornerScale, TeamLivery.rossetti.cornerScale)
        // Bourne brakes later than Ardenne
        XCTAssertGreaterThan(TeamLivery.bourne.brakeScale, TeamLivery.belge.brakeScale)
    }

    func testQualifyingIgnoresPartialOutLap() {
        let sim = GameSim()
        sim.loadTrack(.silverstone65)
        sim.startQualifying()
        // Run 30s — rivals spawned near start/finish will cross the line early, MUST NOT log a ~20s lap!
        for _ in 0..<(60 * 30) {
            sim.tick(frameDT: 1.0 / 60.0, rawInput: DriverInput())
        }
        sim.finishQualifyingAndShowGrid()
        XCTAssertEqual(sim.gridOrder.count, 20)
        for (_, t) in sim.qualifyingTimes {
            XCTAssertGreaterThan(t, 80.0, "Partial out-lap must never be recorded as a qualifying time")
        }
        // Fast rival (#2 G. Henderson, skill 1.01) should qualify well ahead of #40 I. Mackay (skill 0.89)
        let henPos = sim.gridOrder.firstIndex(of: 1) ?? 20
        let macPos = sim.gridOrder.firstIndex(of: 19) ?? 0
        XCTAssertLessThan(henPos, macPos, "Faster driver should outqualify slower driver")
    }

    func testSilverstone65CleanRoomAccuracyAndDemo() {
        let t = TrackData.load(.silverstone65)
        XCTAssertEqual(t.lengthMetres, 4710.6, accuracy: 10.0, "Silverstone 65 should match historic 4.711 km layout")
        XCTAssertEqual(t.roadWidthMetres, 13.7, accuracy: 0.2)
        XCTAssertEqual(t.stands.filter { $0.kind == 1 }.count, 4, "1965 pit garages along start/finish straight")
        XCTAssertGreaterThanOrEqual(t.stands.filter { $0.kind == 0 }.count, 16, "Accurately placed grandstands")
        let sim = GameSim()
        sim.loadTrack(.silverstone65)
        sim.startPractice(demo: true)
        for _ in 0..<(60 * 15) {
            sim.tick(frameDT: 1.0 / 60.0, rawInput: DriverInput())
        }
        XCTAssertGreaterThan(sim.totalDistancePlayer, 350.0)
        XCTAssertEqual(sim.player.fenceCrashTimer, 0.0, "Demo auto-driver should stay on track at Silverstone 65")
    }

    func testLotus33PowerAndTorque() {
        let peakTorque = Lotus33Physics.engineTorqueNm(at: 8900)
        XCTAssertEqual(peakTorque, 161.0, accuracy: 2.0)
        let peakKW = Lotus33Physics.engineTorqueNm(at: 10300) * 10300.0 / 9549.3
        let bhp = peakKW * 1.34102
        XCTAssertEqual(bhp, 212.0, accuracy: 4.0)
        XCTAssertEqual(Lotus33Physics.downforceCoeff, 0.0, "1965 Lotus 33 must have zero aero downforce")
    }

    func testThreeSetupSliders() {
        var s = CarSetup.standard
        s.set(index: 0, value: 1)
        let shortTop = s.estimatedTopSpeedMPH
        s.set(index: 0, value: 40)
        let tallTop = s.estimatedTopSpeedMPH
        XCTAssertGreaterThan(tallTop, shortTop + 30)

        s.set(index: 1, value: 1)
        XCTAssertEqual(s.frontBrakePercent, 50)
        s.set(index: 1, value: 40)
        XCTAssertEqual(s.frontBrakePercent, 70)

        s.set(index: 2, value: 1)
        XCTAssertLessThan(s.antiRollBias, -0.10)
        s.set(index: 2, value: 40)
        XCTAssertGreaterThan(s.antiRollBias, 0.10)
    }

    func testTopSpeedAndStraightLineAccel() {
        let track = TrackData.load(.silverstone65)
        var s = CarPhysicsState()
        Lotus33Physics.place(&s, on: track, index: 0)
        s.engineRunning = true; s.gear = 2; s.rpm = 4500
        var inp = DriverInput(); inp.throttle = 1.0
        var rng: UInt32 = 42
        let dt = 1.0 / 120.0
        var maxMPH = 0.0
        var t60 = 0.0, t100 = 0.0
        for step in 0..<(120 * 28) {
            if s.rpm > 10350 && s.gear < 6 && s.shiftTimer <= 0 { inp.shiftUp = true } else { inp.shiftUp = false }
            // Keep car centred on virtual flat tarmac straight for pure powertrain/drag check
            s.x = track.points[0].x; s.z = track.points[0].z; s.latOffset = 0; s.trackSlope = 0; s.fenceCrashTimer = 0
            Lotus33Physics.step(&s, input: inp, setup: CarSetup(finalDrive: 20, brakeBias: 24, antiRoll: 20), track: track, dt: dt, rng: &rng)
            s.vx = 0; s.yawRate = 0; s.onGrassLeft = false; s.onGrassRight = false
            let mph = s.speedMPH
            let t = Double(step) * dt
            if t60 == 0 && mph >= 60 { t60 = t }
            if t100 == 0 && mph >= 100 { t100 = t }
            maxMPH = max(maxMPH, mph)
        }
        print(String(format: "Lotus 33 (FD=20): 0-60=%.2fs, 0-100=%.2fs, Vmax=%.1f mph", t60, t100, maxMPH))
        XCTAssertGreaterThan(maxMPH, 150.0)
        XCTAssertLessThan(maxMPH, 168.0)
    }

    func testV8AudioGeneratesNonSilentSamples() {
        let eng = V8PulseEngine()
        eng.active = true
        eng.targetRPM = 8200
        eng.targetThrottle = 1.0
        var peak: Float = 0
        for _ in 0..<2048 {
            let v = abs(eng.nextSample(44100))
            XCTAssertFalse(v.isNaN)
            peak = max(peak, v)
        }
        XCTAssertGreaterThan(peak, 0.05)
    }

    func testDemoAutoDriverRunsCleanlyOnAllTracks() {
        for id in TrackID.allCases {
            let sim = GameSim()
            sim.loadTrack(id)
            sim.startPractice(demo: true)
            var maxAbsLat = 0.0
            var maxSpeedMPH = 0.0
            var crashCount = 0
            var offTrackTicks = 0
            var prevCrash = 0.0
            var firstOffLog: String? = nil
            let totalTicks = 60 * 140 // full lap+ (140 simulated seconds) per circuit!
            for tick in 0..<totalTicks {
                sim.tick(frameDT: 1.0 / 60.0, rawInput: DriverInput())
                let absLat = abs(sim.player.latOffset)
                maxAbsLat = max(maxAbsLat, absLat)
                maxSpeedMPH = max(maxSpeedMPH, sim.player.speedMPH)
                if absLat > sim.track.halfWidth + 0.6 {
                    offTrackTicks += 1
                    if firstOffLog == nil {
                        let p = sim.player
                        let seg = p.segmentIndex
                        let pt = sim.track.points[seg]
                        firstOffLog = String(format: "firstOff@t=%.1fs seg=%d(frac=%.2f) v=%.1fm/s(%.0fmph) lat=%.2f/%.2f curv=%+.4f lineSpd=%.1f yawRate=%+.2f steer=%+.2f",
                                             Double(tick)/60.0, seg, Double(seg)/Double(sim.track.count), p.vz, p.speedMPH, p.latOffset, sim.track.halfWidth, pt.curvature, sim.racingLine.conservative[seg].speed, p.yawRate, p.visualSteerRatio)
                    }
                }
                if sim.player.fenceCrashTimer > 0 && prevCrash == 0 { crashCount += 1 }
                prevCrash = sim.player.fenceCrashTimer
            }
            let offPct = Double(offTrackTicks) / Double(totalTicks) * 100.0
            print(String(format: "DEMO %-14@: dist=%4.0fm vmax=%5.1fmph max|lat|=%4.2fm (halfW=%4.2fm) off=%.1f%% crashes=%d %@",
                         id.rawValue, sim.totalDistancePlayer, maxSpeedMPH, maxAbsLat, sim.track.halfWidth, offPct, crashCount, firstOffLog ?? "OK"))
            XCTAssertGreaterThan(sim.totalDistancePlayer, 1500.0, "\(id.rawValue): demo should cover strong distance in 60s")
            XCTAssertEqual(crashCount, 0, "\(id.rawValue): demo auto-driver must not crash")
            XCTAssertLessThan(offPct, 2.0, "\(id.rawValue): demo should stay on the tarmac")
        }
    }

    func testStationarySteeringDoesNotMoveCar() {
        let track = TrackData.load(.silverstone65)
        var s = CarPhysicsState()
        Lotus33Physics.place(&s, on: track, index: 0)
        s.engineRunning = true; s.gear = 1 // Neutral, parked!
        let startX = s.x, startZ = s.z, startYaw = s.yaw
        var inp = DriverInput()
        inp.steer = 1.0
        inp.digitalSteer = true
        var rng: UInt32 = 1
        for _ in 0..<(120 * 2) {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        }
        XCTAssertEqual(s.x, startX, accuracy: 1e-6, "Turning wheel when parked must not move car X")
        XCTAssertEqual(s.z, startZ, accuracy: 1e-6, "Turning wheel when parked must not move car Z")
        XCTAssertEqual(s.yaw, startYaw, accuracy: 1e-6, "Turning wheel when parked must not rotate car")
        XCTAssertGreaterThan(s.visualSteerRatio, 0.8, "Visual wheel should still turn when parked")
    }

    func testKeyboardTapAt100MPHIsSmoothAndControllable() {
        let track = TrackData.load(.silverstone65)
        var s = CarPhysicsState()
        Lotus33Physics.place(&s, on: track, index: 0)
        s.engineRunning = true; s.gear = 5; s.vz = 44.7; s.rpm = 8200 // 100 mph!
        let startYaw = s.yaw
        var rng: UInt32 = 7
        var inp = DriverInput()
        inp.digitalSteer = true
        inp.casEnabled = true
        inp.throttle = 0.6

        // 0.12 s right tap
        inp.steer = 1.0
        for _ in 0..<14 {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        }
        // Release for 0.8 s
        inp.steer = 0.0
        for _ in 0..<96 {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        }
        var dYaw = s.yaw - startYaw
        while dYaw > .pi { dYaw -= 2 * .pi }
        while dYaw < -.pi { dYaw += 2 * .pi }
        let dYawDeg = dYaw * 180.0 / .pi
        print(String(format: "100 mph 0.12s key tap -> dYaw=%.1f deg, final yawRate=%.2f rad/s, latG=%.2f", dYawDeg, s.yawRate, s.latG))
        XCTAssertGreaterThan(dYawDeg, 0.3, "Tap must steer right noticeably")
        XCTAssertLessThan(dYawDeg, 14.0, "Brief key tap at 100 mph must not snap into grandstand")
        XCTAssertLessThan(abs(s.yawRate), 0.25, "Car must settle smoothly after key release")
    }

    func testHardBrakingFrom130MPHOnControllerStaysStraight() {
        let track = TrackData.load(.silverstone65)
        var s = CarPhysicsState()
        Lotus33Physics.place(&s, on: track, index: 0)
        s.engineRunning = true; s.gear = 6; s.vz = 58.1; s.rpm = 9200 // 130 mph
        let startYaw = s.yaw
        var inp = DriverInput()
        inp.digitalSteer = false
        inp.casEnabled = false // DualSense mode!
        inp.throttle = 0.0
        inp.brake = 1.0
        inp.steer = 0.06 // realistic slight thumbstick drift off dead-centre
        var rng: UInt32 = 99
        for _ in 0..<(120 * 2) {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
            // Keep on flat tarmac straight
            s.x = track.points[0].x; s.z = track.points[0].z; s.latOffset = 0; s.trackSlope = 0
            s.onGrassLeft = false; s.onGrassRight = false; s.fenceCrashTimer = 0
        }
        var dYaw = s.yaw - startYaw
        while dYaw > .pi { dYaw -= 2 * .pi }
        while dYaw < -.pi { dYaw += 2 * .pi }
        let dYawDeg = abs(dYaw * 180.0 / .pi)
        print(String(format: "130 mph hard brake (DualSense, 2s) -> speed=%.1f mph, |dYaw|=%.2f deg, |yawRate|=%.3f", s.speedMPH, dYawDeg, abs(s.yawRate)))
        XCTAssertLessThan(s.speedMPH, 90.0, "Brakes must slow car strongly")
        XCTAssertLessThan(dYawDeg, 6.0, "Straight-line hard braking must not spin out on controller")
        XCTAssertLessThan(abs(s.yawRate), 0.15, "No residual spin after braking")
    }

    func testStalledInGearSteeringDoesNotSpinCarOnSpot() {
        let track = TrackData.load(.silverstone65)
        var s = CarPhysicsState()
        Lotus33Physics.place(&s, on: track, index: 0)
        s.engineRunning = false // Stalled!
        s.gear = 2              // Left in 1st gear!
        s.vz = 0.55             // Tiny forward creep at moment of stall
        let startYaw = s.yaw
        var inp = DriverInput()
        inp.digitalSteer = false
        inp.steer = 1.0
        var rng: UInt32 = 3
        for _ in 0..<(120 * 2) {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        }
        var dYaw = s.yaw - startYaw
        while dYaw > .pi { dYaw -= 2 * .pi }
        while dYaw < -.pi { dYaw += 2 * .pi }
        let dYawDeg = abs(dYaw * 180.0 / .pi)
        XCTAssertEqual(s.gear, 2, "Stall must keep current gear selected")
        XCTAssertLessThan(dYawDeg, 1.0, "Stalled car must not spin on the spot when steering")
    }

    func testStalledFullLockClippedByRivalDoesNotKeepSpinning() {
        let track = TrackData.load(.silverstone65)
        var s = CarPhysicsState()
        Lotus33Physics.place(&s, on: track, index: 0)
        s.engineRunning = false // Stalled after a crash!
        s.gear = 1              // Stopped
        s.steerWheelAngle = Lotus33Physics.maxSteerAngle // Full right lock held!
        s.visualSteerRatio = 1.0
        // Simulate getting clipped sideways by a passing rival car
        s.vx = 2.2
        s.yawRate = 0.35
        let startYaw = s.yaw
        var inp = DriverInput()
        inp.digitalSteer = false
        inp.steer = 1.0 // Player is STILL holding full lock!
        var rng: UInt32 = 9
        for _ in 0..<(120 * 3) {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        }
        var dYaw = s.yaw - startYaw
        while dYaw > .pi { dYaw -= 2 * .pi }
        while dYaw < -.pi { dYaw += 2 * .pi }
        let dYawDeg = abs(dYaw * 180.0 / .pi)
        print(String(format: "Stalled+fullLock clipped by rival (3s): dYaw=%.2f deg, final yawRate=%.4f, vx=%.4f", dYawDeg, s.yawRate, s.vx))
        XCTAssertLessThan(abs(s.yawRate), 0.01, "Clipped stalled car must stop rotating even on full lock")
        XCTAssertLessThan(abs(s.vx), 0.01, "Sideways clip velocity must settle cleanly")
        XCTAssertLessThan(dYawDeg, 5.0, "Brief shunt must not keep spinning the car around")
    }

    func testCrashResetsGearToNeutral() {
        let track = TrackData.load(.silverstone65)
        var s = CarPhysicsState()
        Lotus33Physics.place(&s, on: track, index: 0)
        s.gear = 4 // 3rd gear
        s.engineRunning = true
        s.fenceCrashTimer = 0.05
        var rng: UInt32 = 5
        for _ in 0..<12 {
            Lotus33Physics.step(&s, input: DriverInput(), setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        }
        XCTAssertEqual(s.fenceCrashTimer, 0.0)
        XCTAssertEqual(s.gear, 1, "Recovering from a crash must reset gear to Neutral")
    }

    func testBrakingDivesNoseAndAccelLiftsNose() {
        let track = TrackData.load(.silverstone65)
        var s = CarPhysicsState()
        Lotus33Physics.place(&s, on: track, index: 0)
        s.engineRunning = true; s.gear = 5; s.vz = 54.0; s.rpm = 8800; s.trackSlope = 0
        var inp = DriverInput(); inp.brake = 1.0
        var rng: UInt32 = 11
        for _ in 0..<60 {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
            s.trackSlope = 0; s.onGrassLeft = false; s.onGrassRight = false
        }
        print(String(format: "Hard brake pitch = %.4f rad (%.2f deg, expect negative/dive)", s.pitch, s.pitch * 180 / .pi))
        XCTAssertLessThan(s.pitch, -0.015, "Hard braking must dive the nose (negative pitch)")

        s.vz = 18.0; s.gear = 3; s.rpm = 6500; s.longitudinalAccel = 0; s.pitch = 0
        inp.brake = 0.0; inp.throttle = 1.0
        for _ in 0..<60 {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
            s.trackSlope = 0; s.onGrassLeft = false; s.onGrassRight = false
        }
        print(String(format: "Hard accel pitch = %.4f rad (%.2f deg, expect positive/lift)", s.pitch, s.pitch * 180 / .pi))
        XCTAssertGreaterThan(s.pitch, 0.005, "Hard acceleration must lift the nose (positive pitch)")
    }

    func testReverseAndFirstDoNotStall() {
        let track = TrackData.load(.silverstone65)
        var s = CarPhysicsState()
        Lotus33Physics.place(&s, on: track, index: 0)
        s.engineRunning = true; s.gear = 1; s.rpm = 1800
        var rng: UInt32 = 13
        // Shift to Reverse with zero throttle
        var inp = DriverInput(); inp.shiftDown = true
        Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        inp.shiftDown = false
        for _ in 0..<60 {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        }
        XCTAssertEqual(s.gear, 0)
        XCTAssertTrue(s.engineRunning, "Shifting into Reverse must not stall")
        // Reverse gently
        inp.throttle = 0.5
        for _ in 0..<120 {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        }
        XCTAssertLessThan(s.vz, -2.0)
        XCTAssertGreaterThan(s.vz, -11.5, "Reverse speed should stay calm and capped")
        // Shift R -> N -> 1st with zero throttle
        inp.throttle = 0.0; inp.shiftUp = true
        Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        inp.shiftUp = false
        for _ in 0..<24 { Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng) }
        inp.shiftUp = true
        Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        inp.shiftUp = false
        for _ in 0..<60 { Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng) }
        XCTAssertEqual(s.gear, 2)
        XCTAssertTrue(s.engineRunning, "Shifting from Reverse back to 1st must not stall")
    }

    func testSmoothDualSenseSteeringCurve() {
        XCTAssertEqual(Lotus33Physics.shapeSteer(0.01), 0.0)
        let s15 = Lotus33Physics.shapeSteer(0.15)
        let s30 = Lotus33Physics.shapeSteer(0.30)
        let s50 = Lotus33Physics.shapeSteer(0.50)
        let s80 = Lotus33Physics.shapeSteer(0.80)
        let s100 = Lotus33Physics.shapeSteer(1.00)
        print(String(format: "DualSense steer curve: 15%%=%.3f 30%%=%.3f 50%%=%.3f 80%%=%.3f 100%%=%.3f", s15, s30, s50, s80, s100))
        XCTAssertGreaterThan(s15, 0.06, "No huge null zone off-centre")
        XCTAssertGreaterThan(s30, s15)
        XCTAssertLessThan(s50, 0.45)
        XCTAssertLessThan(s100 - s80, 0.36, "No violent cliff in top 20% of stick travel")
    }

    func testClubCornerAt65MPHAndHairpinAt45MPH() {
        let track = TrackData.load(.silverstone65)
        func steadyTurn(mph: Double) -> (latG: Double, radius: Double) {
            var s = CarPhysicsState()
            Lotus33Physics.place(&s, on: track, index: 0)
            s.engineRunning = true; s.gear = 4; s.vz = mph / 2.23693629; s.rpm = 7000
            var inp = DriverInput(); inp.digitalSteer = false; inp.casEnabled = false
            inp.steer = 1.0; inp.throttle = 0.35
            var rng: UInt32 = 17
            var peakLatG = 0.0
            for _ in 0..<(120 * 2) {
                Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
                s.vz = mph / 2.23693629 // maintain constant test speed
                s.onGrassLeft = false; s.onGrassRight = false; s.trackSlope = 0; s.fenceCrashTimer = 0
                peakLatG = max(peakLatG, abs(s.latG))
            }
            let r = (s.vz * s.vz) / max(0.5, peakLatG * Lotus33Physics.gravity)
            return (peakLatG, r)
        }
        let club = steadyTurn(mph: 65.0)
        let pin = steadyTurn(mph: 45.0)
        print(String(format: "Club 65 mph full lock: peakLatG=%.2fg, radius=%.1fm (Club R=77m, Maggotts R=57m)", club.latG, club.radius))
        print(String(format: "Hairpin 45 mph full lock: peakLatG=%.2fg, radius=%.1fm (Woodcote R=41m)", pin.latG, pin.radius))
        XCTAssertGreaterThan(club.latG, 1.20, "Must pull >= 1.20g at 65 mph to hold Club comfortably")
        XCTAssertLessThan(club.radius, 72.0, "65 mph turning radius must comfortably clear Club (R=77m)")
        XCTAssertLessThan(pin.radius, 35.0, "45 mph turning radius must comfortably clear Woodcote (R=41m)")
    }

    func testSolidFenceAndTreesBlockPassThrough() {
        let track = TrackData.load(.silverstone65)
        var s = CarPhysicsState()
        let fenceLimit = track.halfWidth + TrackData.fenceRunOff - 0.85
        Lotus33Physics.place(&s, on: track, index: 10, latOffset: fenceLimit - 0.5)
        s.engineRunning = true; s.gear = 4; s.vx = 28.0; s.vz = 30.0
        var rng: UInt32 = 99
        var inp = DriverInput(); inp.throttle = 1.0
        var peakImpact = 0.0
        for _ in 0..<60 {
            Lotus33Physics.step(&s, input: inp, setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
            XCTAssertLessThanOrEqual(abs(s.latOffset), fenceLimit + 0.01, "Solid fence must never allow pass-through")
            peakImpact = max(peakImpact, s.impactForce)
        }
        XCTAssertGreaterThan(peakImpact, 0.8, "High-speed hit into solid fence must register a strong impact")

        // Direct collision against a solid tree trunk
        guard let tree = track.trees.first else { return XCTFail("Expected trees on Silverstone 65") }
        var ts = CarPhysicsState()
        let proj = track.project(x: tree.x, z: tree.z, hintIndex: 0)
        ts.x = tree.x; ts.z = tree.z; ts.y = tree.y
        ts.segmentIndex = proj.index; ts.latOffset = proj.latOffset
        ts.engineRunning = true; ts.gear = 3; ts.vz = 15.0
        Lotus33Physics.step(&ts, input: DriverInput(), setup: .standard, track: track, dt: 1.0 / 120.0, rng: &rng)
        let distAfter = hypot(ts.x - tree.x, ts.z - tree.z)
        XCTAssertGreaterThanOrEqual(distAfter, 1.0 + tree.trunkRadius, "Car must be pushed outside solid tree trunk")
        XCTAssertGreaterThan(ts.impactForce, 0.4, "Hitting a tree trunk must register a strong impact")
    }

    func testRumbleForGForceAndKerbs() {
        var p = CarPhysicsState()
        p.vz = 30.0 // ~67 mph
        let calm = RoadFeel.compute(player: p)
        XCTAssertEqual(calm.continuous, 0)
        XCTAssertEqual(calm.knock, 0)

        // Amber G-force warning zone (latG = 1.0 => gLoad = 0.80)
        p.latG = 1.0
        let amber = RoadFeel.compute(player: p)
        XCTAssertGreaterThan(amber.continuous, 0.22)
        XCTAssertGreaterThan(amber.sharp, 0.40)

        // Red G-force limit (latG = 1.25 => gLoad = 1.00)
        p.latG = 1.25
        let red = RoadFeel.compute(player: p)
        XCTAssertGreaterThan(red.continuous, 0.65)
        XCTAssertGreaterThan(red.sharp, 0.70)

        // Kerb rumble strip
        p.latG = 0
        p.onKerbLeft = true
        p.trackS = 1.0
        let kerb = RoadFeel.compute(player: p)
        XCTAssertGreaterThan(kerb.continuous, 0.30)
        XCTAssertEqual(kerb.sharp, 0.52, accuracy: 0.01)
    }
}
