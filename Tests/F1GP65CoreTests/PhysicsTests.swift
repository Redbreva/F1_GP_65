import XCTest
@testable import F1GP65Core

final class PhysicsTests: XCTestCase {
    func testPeriodTracksLoad() {
        XCTAssertEqual(TrackID.allCases, [.silverstone, .brandsHatch, .oultonPark, .snetterton])
        for id in TrackID.allCases {
            let t = TrackData.load(id)
            XCTAssertGreaterThan(t.lengthMetres, 2500)
            XCTAssertGreaterThan(t.points.count, 500)
            XCTAssertGreaterThan(t.trees.count, 100)
            print("\(id.rawValue): \(Int(t.lengthMetres))m, width=\(t.roadWidthMetres)m, est=\(t.estimatedLapSeconds)s")
        }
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
        let track = TrackData.load(.silverstone)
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

    func testDemoAutoDriverRunsCleanlyAtSilverstone() {
        let sim = GameSim()
        sim.loadTrack(.silverstone)
        sim.startPractice(demo: true)
        for _ in 0..<(60 * 15) {
            sim.tick(frameDT: 1.0 / 60.0, rawInput: DriverInput())
        }
        XCTAssertGreaterThan(sim.totalDistancePlayer, 350.0)
        XCTAssertEqual(sim.player.fenceCrashTimer, 0.0, "Demo auto-driver should stay on track")
    }
}
