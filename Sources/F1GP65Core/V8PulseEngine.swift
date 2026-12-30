import Foundation

/// Procedural 1965 Coventry Climax FWMV Mk VI **90° flat-plane V8** exhaust synthesis.
///
/// Eight cylinders firing at even 90° crank intervals into shorter, un-silenced open
/// "bundle-of-snakes" megaphone pipes — higher-pitched, sharper, and barkier than a
/// silenced four-cylinder F3 car. Also adds subtle lift-off overrun crackles!
public final class V8PulseEngine {
    /// Slight manufacturing variance per cylinder in pulse strength & timing.
    private static let STRENGTH: [Float] = [1.00, 0.97, 1.03, 0.96, 1.02, 0.95, 1.01, 0.98]
    private static let TIMING: [Float]   = [0.00, 0.015, -0.018, 0.012, -0.010, 0.020, -0.014, 0.008]
    /// Shorter open megaphone echo time (s) for crisp V8 howl
    private static let ECHO: Float = 0.0034
    private static let GAIN: Float = 0.42

    public var active = false
    public var starterOn = false
    public var targetRPM = 0.0
    public var targetThrottle = 0.0
    public var pitchScale: Double = 1.0 // slight tint for rival marques

    private struct Pulse { var age: Float; var strength: Float }
    private var pulses: [Pulse] = []
    private static let PIPE = 16384
    private var pipe = [Float](repeating: 0, count: PIPE)
    private var pipeAt = 0
    private var pipeLP: Float = 0
    private var rpm: Float = 1400
    private var throttle: Float = 0
    private var prevThrottle: Float = 0
    private var level: Float = 0
    private var crank = 0.0
    private var nextCyl = 0
    private var random: UInt32 = 17
    private var lp1: Float = 0, lp2: Float = 0
    private var bodyA: Float = 0, bodyB: Float = 0
    private var hp: Float = 0
    private var noiseLP: Float = 0, noiseBP1: Float = 0, noiseBP2: Float = 0
    private var svLow: Float = 0, svBand: Float = 0
    private var starterPhase: Double = 0
    private var starterCrank: Double = 0
    private var starterSpeed: Double = 0
    private var crackleEnv: Float = 0

    private var rate = 0.0
    private var dt: Float = 0
    private var rpmEase: Float = 0, thEase: Float = 0, lvEase: Float = 0
    private var echo = 0
    private var k48: Float = 0, k38: Float = 0, k28: Float = 0, k65: Float = 0, k002: Float = 0

    public init(pitchScale: Double = 1.0) {
        self.pitchScale = pitchScale
        pulses.reserveCapacity(16)
    }

    private func setRate(_ r: Double) {
        rate = r
        dt = Float(1.0 / r)
        let ease = { (t: Double) in Float(1.0 - exp(-1.0 / (r * t))) }
        rpmEase = ease(0.032); thEase = ease(0.020); lvEase = ease(0.030)
        echo = Swift.min(Int(V8PulseEngine.ECHO * Float(r)), V8PulseEngine.PIPE - 1)
        k48 = scaled(0.48); k38 = scaled(0.38); k28 = scaled(0.28); k65 = scaled(0.65); k002 = scaled(0.002)
    }

    private func scaled(_ k: Float) -> Float {
        rate == 44100 ? k : 1.0 - powf(1.0 - k, Float(44100.0 / rate))
    }

    @inline(__always) private func noise() -> Float {
        random = random &* 1664525 &+ 1013904223
        return Float(random >> 8) / 8388608.0 - 1.0
    }

    private func starterSample() -> Float {
        let target = starterOn ? 1.0 : 0.0
        starterSpeed += (target - starterSpeed) * (starterOn ? 0.00018 : 0.0005)
        if starterSpeed < 0.02 { return 0 }
        starterCrank = (starterCrank + starterSpeed * 310.0 / 60.0 / rate).truncatingRemainder(dividingBy: 1.0)
        let load = 1.0 + 0.35 * sin(2.0 * .pi * starterCrank * 8.0) // 8-cylinder compression pulses!
        let toothHz = starterSpeed * 310.0 / 60.0 * 96.0
        starterPhase = (starterPhase + toothHz / rate).truncatingRemainder(dividingBy: 1.0)
        let whine = sin(2.0 * .pi * starterPhase) * 0.65 + sin(4.0 * .pi * starterPhase) * 0.35
        return Float(whine * starterSpeed * load * 0.14)
    }

    public func nextSample(_ sampleRate: Double) -> Float {
        if sampleRate != rate { setRate(sampleRate) }
        let crankSnd = active ? starterSample() : 0
        let on = active && targetRPM > 250
        if level < 0.0005 {
            if !on { level = 0; return crankSnd }
            rpm = Float(Swift.max(targetRPM, 700))
        }
        level += ((on ? 1.0 : 0.0) - level) * lvEase
        if on {
            rpm += (Float(Swift.max(targetRPM * pitchScale, 600)) - rpm) * rpmEase
            let thT = Float(Swift.max(0.0, Swift.min(1.0, targetThrottle)))
            throttle += (0.14 + 0.86 * thT - throttle) * thEase
            // Overrun crackle on lift-off at higher revs
            if prevThrottle - throttle > 0.002 && rpm > 4200 && noise() > 0.82 {
                crackleEnv = Swift.max(crackleEnv, 0.35 + 0.45 * abs(noise()))
            }
            prevThrottle = throttle
        }
        crackleEnv *= expf(-dt * 45.0)
        return engineSample() * V8PulseEngine.GAIN * level + crankSnd
    }

    private func engineSample() -> Float {
        let n = 8
        // Four-stroke V8 completes 8 firings per 2 crankshaft revolutions (rpm / 120 cycles/sec)
        crank += Double(rpm) / 120.0 * Double(dt)
        if crank >= (Double(nextCyl + 1) + Double(V8PulseEngine.TIMING[(nextCyl + 1) % n])) / Double(n) {
            let s = V8PulseEngine.STRENGTH[nextCyl] * (0.28 + 0.72 * throttle) * (1.0 + 0.04 * noise())
            if pulses.count < 16 { pulses.append(Pulse(age: 0, strength: s)) }
            nextCyl = (nextCyl + 1) % n
            if nextCyl == 0 { crank -= 1.0 }
        }

        var gas: Float = 0
        let tau = 0.00105 * (2000.0 / (rpm + 700.0)) + 0.00024
        var p = 0
        while p < pulses.count {
            let a = pulses[p].age / tau
            gas += a * expf(1.0 - a) * pulses[p].strength
            pulses[p].age += dt
            if pulses[p].age > tau * 10.0 {
                pulses.swapAt(p, pulses.count - 1)
                pulses.removeLast()
            } else {
                p += 1
            }
        }

        // Open megaphone pipe reflection
        let mask = V8PulseEngine.PIPE - 1
        pipeLP += (pipe[(pipeAt - echo) & mask] - pipeLP) * k48
        let out = gas - 0.62 * pipeLP
        pipe[pipeAt] = out
        pipeAt = (pipeAt + 1) & mask

        // Combustion rasp + overrun pop
        let hiss = noise() * (gas + crackleEnv * 1.4)
        noiseLP += (hiss - noiseLP) * k38
        let rasp = hiss - noiseLP
        noiseBP1 += (rasp - noiseBP1) * k28

        // Minimal period silencing: crisp, metallic top end + lower mid body resonance
        let x = out + noiseBP1 * (0.20 + 0.30 * throttle)
        let cut = scaled(0.26 + 0.16 * throttle)
        lp1 += (x - lp1) * cut
        lp2 += (lp1 - lp2) * cut
        let w = 2.0 * Float.pi * 165.0 * dt
        bodyA += w * bodyB
        bodyB += w * (lp2 - bodyA) - w * 0.30 * bodyB

        noiseBP2 += (rasp - noiseBP2) * k65
        var y = lp2 + 0.22 * bodyA + noiseBP2 * (0.18 + 0.34 * throttle)
        hp += (y - hp) * k002
        y -= hp

        // Track the firing fundamental (4 pulses/rev * rpm/60)
        let f = 2.0 * sinf(Float.pi * Swift.min(0.45, 0.42 * rpm * Float(n) / 120.0 * dt))
        let high = y - svLow - 1.1 * svBand
        svBand += f * high
        svLow += f * svBand

        return tanhf(high * 1.55)
    }
}

/// Stereo Doppler-shifted mix of up to 3 nearest rival 1965 V8 cars.
public final class RivalV8Mix {
    private var voices = [V8PulseEngine(), V8PulseEngine(), V8PulseEngine()]
    private var gains: [(l: Float, r: Float)] = [(0, 0), (0, 0), (0, 0)]

    public init() {}

    public func update(cars: [(dist: Double, pan: Double, rpm: Double, throttle: Double, pitch: Double, relSpeed: Double)], active: Bool) {
        let sorted = cars.filter { $0.dist < 140.0 }.sorted { $0.dist < $1.dist }
        for i in 0..<3 {
            if active && i < sorted.count {
                let c = sorted[i]
                let atten = Float(max(0.0, 1.0 - c.dist / 140.0))
                let vol = atten * atten * 0.32
                let pan = Float(max(-1.0, min(1.0, c.pan)))
                gains[i] = (vol * (0.65 - 0.35 * pan), vol * (0.65 + 0.35 * pan))
                let doppler = max(0.76, min(1.30, 343.0 / max(150.0, 343.0 + c.relSpeed)))
                voices[i].active = true
                voices[i].targetRPM = c.rpm * doppler
                voices[i].targetThrottle = c.throttle
                voices[i].pitchScale = c.pitch
            } else {
                voices[i].active = false
                gains[i] = (0, 0)
            }
        }
    }

    public func nextStereo(_ sampleRate: Double) -> (Float, Float) {
        var l: Float = 0, r: Float = 0
        for i in 0..<3 {
            let s = voices[i].nextSample(sampleRate)
            l += s * gains[i].l
            r += s * gains[i].r
        }
        return (l, r)
    }
}
