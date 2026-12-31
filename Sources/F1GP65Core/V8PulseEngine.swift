import Foundation

/// Warm, musical procedural **1965 Coventry Climax FWMV Mk VI 1.5 L V8** synthesizer.
///
/// Built from smooth harmonic oscillators locked to the four-stroke V8 firing cycle
/// (primary 4th-order firing note + rich 2nd/6th/8th harmonics + subtle V8 bank burble),
/// gently sculpted through a warm resonant body/exhaust formant and silky low-pass filter
/// that removes the harsh buzzing spikes and high-frequency hiss of raw pulse trains.
public final class V8PulseEngine {
    private static let GAIN: Float = 0.28

    public var active = false
    public var starterOn = false
    public var targetRPM = 0.0
    public var targetThrottle = 0.0
    public var pitchScale: Double = 1.0

    private var rpm: Float = 1400
    private var throttle: Float = 0
    private var prevThrottle: Float = 0
    private var level: Float = 0

    // Continuous crankshaft angle in 4-stroke cycles (1 cycle = 2 rev = 8 firings)
    private var crankPhase: Double = 0
    private var starterPhase: Double = 0
    private var starterCrank: Double = 0
    private var starterSpeed: Double = 0
    private var random: UInt32 = 17
    private var crackleEnv: Float = 0

    // Smooth analog-style filters (warm low-mid body + gentle top-end roll-off)
    private var lp1: Float = 0, lp2: Float = 0, lp3: Float = 0
    private var hp: Float = 0
    private var bodyA: Float = 0, bodyB: Float = 0
    private var formA: Float = 0, formB: Float = 0
    private var noiseLP: Float = 0

    private var rate: Double = 0
    private var dt: Float = 0
    private var rpmEase: Float = 0, thEase: Float = 0, lvEase: Float = 0

    public init(pitchScale: Double = 1.0) {
        self.pitchScale = pitchScale
    }

    private func setRate(_ r: Double) {
        rate = r
        dt = Float(1.0 / r)
        let ease = { (t: Double) in Float(1.0 - exp(-1.0 / (r * t))) }
        rpmEase = ease(0.036)
        thEase = ease(0.028)
        lvEase = ease(0.040)
    }

    @inline(__always) private func noise() -> Float {
        random = random &* 1664525 &+ 1013904223
        return Float(random >> 8) / 8388608.0 - 1.0
    }

    private func starterSample() -> Float {
        let target = starterOn ? 1.0 : 0.0
        starterSpeed += (target - starterSpeed) * (starterOn ? 0.00022 : 0.0006)
        if starterSpeed < 0.02 { return 0 }
        starterCrank = (starterCrank + starterSpeed * 280.0 / 60.0 / rate).truncatingRemainder(dividingBy: 1.0)
        // Soft chugging compression throb (no harsh piercing whistle)
        let chug = 0.65 + 0.35 * sin(2.0 * .pi * starterCrank * 8.0)
        let toothHz = starterSpeed * 280.0 / 60.0 * 44.0
        starterPhase = (starterPhase + toothHz / rate).truncatingRemainder(dividingBy: 1.0)
        let whine = sin(2.0 * .pi * starterPhase) * 0.8 + sin(4.0 * .pi * starterPhase) * 0.2
        return Float(whine * starterSpeed * chug * 0.08)
    }

    public func nextSample(_ sampleRate: Double) -> Float {
        if sampleRate != rate { setRate(sampleRate) }
        let crankSnd = active ? starterSample() : 0
        let on = active && targetRPM > 250
        if level < 0.0005 {
            if !on { level = 0; return crankSnd }
            rpm = Float(Swift.max(targetRPM, 850))
        }
        level += ((on ? 1.0 : 0.0) - level) * lvEase
        if on {
            rpm += (Float(Swift.max(targetRPM * pitchScale, 750)) - rpm) * rpmEase
            let thT = Float(Swift.max(0.0, Swift.min(1.0, targetThrottle)))
            throttle += (thT - throttle) * thEase
            // Gentle lift-off overrun burble
            if prevThrottle - throttle > 0.004 && rpm > 4800 && noise() > 0.90 {
                crackleEnv = Swift.max(crackleEnv, 0.22 + 0.18 * abs(noise()))
            }
            prevThrottle = throttle
        }
        crackleEnv *= expf(-dt * 28.0)
        return engineSample() * V8PulseEngine.GAIN * level + crankSnd
    }

    private func engineSample() -> Float {
        // Fundamental 4-stroke cycle frequency (2 crankshaft revolutions)
        let cycleHz = Double(rpm) / 120.0
        crankPhase = (crankPhase + cycleHz * Double(dt)).truncatingRemainder(dividingBy: 1.0)
        let p = Float(crankPhase * 2.0 * .pi)

        // Subtle throttle load & speed-dependent warmth
        let load = 0.28 + 0.72 * throttle
        let revNorm = min(1.0, max(0.0, (rpm - 1400.0) / 9200.0))

        // Classic 1.5L 90° V8 harmonic spectrum (smooth sine partials = rich purr & singing howl, zero mosquito buzz!)
        // Order 8 = primary firing rate (4 pulses/rev)
        // Order 4 = V8 bank-to-bank growl (2 pulses/rev)
        // Order 2 = subtle lumpy idle/midrange burble
        let o2  = sinf(p * 2.0) * (0.24 - 0.10 * revNorm)
        let o4  = sinf(p * 4.0 + 0.35) * (0.34 - 0.08 * revNorm)
        let o6  = sinf(p * 6.0 + 0.9) * (0.14 + 0.08 * revNorm)
        let o8  = sinf(p * 8.0) * (0.58 + 0.20 * revNorm)
        let o12 = sinf(p * 12.0 + 0.5) * (0.16 + 0.14 * load * revNorm)
        let o16 = sinf(p * 16.0 + 1.1) * (0.18 * load + 0.12 * revNorm)
        let o24 = sinf(p * 24.0) * (0.065 * load * revNorm)

        // Soft asymmetrical exhaust pulse fullness
        var raw = o2 + o4 + o6 + o8 + o12 + o16 + o24
        raw = tanhf(raw * (0.65 + 0.55 * load))

        // Very gentle air/induction texture (low-passed so it never hisses harshly!)
        let tex = noise() * (0.05 + 0.08 * load + crackleEnv * 0.65)
        noiseLP += (tex - noiseLP) * min(0.5, 2.0 * Float.pi * (650.0 + 1100.0 * revNorm) * dt)
        let shaped = raw + noiseLP * (0.55 + 0.35 * sinf(p * 8.0))

        // Warm exhaust chest resonance (~155 Hz)
        let wBody = 2.0 * Float.pi * 155.0 * dt
        bodyA += wBody * bodyB
        bodyB += wBody * (shaped - bodyA) - wBody * 0.48 * bodyB

        // Musical midrange bark formant (~720-1250 Hz following revs softly)
        let wForm = 2.0 * Float.pi * (680.0 + 540.0 * revNorm) * dt
        formA += wForm * formB
        formB += wForm * (shaped - formA) - wForm * 0.60 * formB

        var out = shaped * 0.62 + bodyA * 0.30 + formA * (0.18 + 0.22 * load)

        // 3-pole silky low-pass filter rolling off fatiguing highs (>1.1 kHz at idle, >3.0 kHz flat-out)
        let fc = min(3100.0, 950.0 + 1500.0 * revNorm + 650.0 * load)
        let kLP = min(0.42, 1.0 - expf(-2.0 * Float.pi * fc * dt))
        lp1 += (out - lp1) * kLP
        lp2 += (lp1 - lp2) * kLP
        lp3 += (lp2 - lp3) * kLP

        // Remove DC rumble below ~38 Hz
        hp += (lp3 - hp) * (1.0 - expf(-2.0 * Float.pi * 38.0 * dt))
        out = lp3 - hp

        // Soft limiter for smooth headphone/speaker listening
        return tanhf(out * (0.85 + 0.25 * load))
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
                let vol = atten * atten * 0.24
                let pan = Float(max(-1.0, min(1.0, c.pan)))
                gains[i] = (vol * (0.65 - 0.35 * pan), vol * (0.65 + 0.35 * pan))
                let doppler = max(0.78, min(1.26, 343.0 / max(150.0, 343.0 + c.relSpeed)))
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
