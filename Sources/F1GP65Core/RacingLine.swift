import Foundation

public enum RacingLineMode: Int, CaseIterable, Sendable {
    case off = 0
    case conservative = 1
    case optimised = 2

    public var shortLabel: String {
        switch self {
        case .off: return "OFF"
        case .conservative: return "SAFE"
        case .optimised: return "FAST"
        }
    }

    public mutating func cycle() {
        self = RacingLineMode(rawValue: (rawValue + 1) % 3) ?? .off
    }
}

public enum LineZone: Sendable {
    case throttle
    case lift
    case brake
}

public struct RacingLinePoint: Sendable {
    public let x: Double
    public let y: Double
    public let z: Double
    public let latOffset: Double
    public let speed: Double
    public let zone: LineZone
    public let brakeMarker: Bool
}

/// Optimal Practice-only racing line computed directly from the track curvature
/// and wingless 1965 Lotus 33 mechanical grip & braking limits.
public final class RacingLine: @unchecked Sendable {
    public let conservative: [RacingLinePoint]
    public let optimised: [RacingLinePoint]

    private init(conservative: [RacingLinePoint], optimised: [RacingLinePoint]) {
        self.conservative = conservative
        self.optimised = optimised
    }

    public static func build(for track: TrackData) -> RacingLine {
        RacingLine(
            conservative: compute(track: track, muLat: 1.15, maxLatFrac: 0.72, brakeG: 9.2),
            optimised: compute(track: track, muLat: 1.32, maxLatFrac: 0.86, brakeG: 10.6)
        )
    }

    private static func compute(track: TrackData, muLat: Double, maxLatFrac: Double, brakeG: Double) -> [RacingLinePoint] {
        let n = track.count
        let usableHalf = max(1.0, (track.halfWidth - 1.35) * maxLatFrac)

        // Smooth lateral offset: hug inside at apexes, swing wide on entry/exit
        var lat = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let k = track.points[i].curvature
            let apex = max(-usableHalf, min(usableHalf, k * 230.0))
            lat[i] = apex
        }
        // Smooth over 7 segments
        for _ in 0..<2 {
            var next = lat
            for i in 0..<n {
                var sum = 0.0
                for d in -3...3 { sum += lat[track.wrapIndex(i + d)] }
                next[i] = sum / 7.0
            }
            lat = next
        }

        // World coordinates along line
        var xs = [Double](repeating: 0, count: n)
        var ys = [Double](repeating: 0, count: n)
        var zs = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let p = track.points[i]
            xs[i] = p.x + p.rx * lat[i]
            ys[i] = p.y
            zs[i] = p.z + p.rz * lat[i]
        }

        // Curvature of the racing line itself (cuts corners -> wider effective radius!)
        var ds = [Double](repeating: 0, count: n)
        var v = [Double](repeating: 71.0, count: n)
        for i in 0..<n {
            let i0 = track.wrapIndex(i - 2), i1 = track.wrapIndex(i + 2)
            let n1 = track.wrapIndex(i + 1)
            ds[i] = max(0.5, hypot(xs[n1] - xs[i], zs[n1] - zs[i]))
            let ax = xs[i] - xs[i0], az = zs[i] - zs[i0]
            let bx = xs[i1] - xs[i], bz = zs[i1] - zs[i]
            let la = max(0.1, hypot(ax, az)), lb = max(0.1, hypot(bx, bz))
            let dth = abs(atan2(ax * bz - az * bx, ax * bx + az * bz))
            let k = dth / (0.5 * (la + lb))
            if k > 0.0005 {
                v[i] = min(71.0, sqrt(muLat * 9.81 / k))
            }
        }
        // Backward braking pass
        for _ in 0..<3 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                let in_ = track.wrapIndex(i + 1)
                v[i] = min(v[i], sqrt(v[in_] * v[in_] + 2.0 * brakeG * ds[i]))
            }
        }
        // Forward acceleration pass
        for _ in 0..<3 {
            for i in 0..<n {
                let in_ = track.wrapIndex(i + 1)
                let aFwd = max(1.4, 7.0 - 0.072 * v[i])
                v[in_] = min(v[in_], sqrt(v[i] * v[i] + 2.0 * aFwd * ds[i]))
            }
        }

        var out: [RacingLinePoint] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let nextV = v[track.wrapIndex(i + 1)]
            let dv = (nextV - v[i]) / ds[i] * v[i] // approx m/s^2
            let zone: LineZone
            if dv < -3.2 {
                zone = .brake
            } else if dv < 0.8 && v[i] < 62.0 {
                zone = .lift
            } else {
                zone = .throttle
            }
            out.append(RacingLinePoint(
                x: xs[i], y: ys[i], z: zs[i],
                latOffset: lat[i], speed: v[i],
                zone: zone, brakeMarker: false
            ))
        }
        // Mark the start of each braking zone
        var marked = out
        for i in 0..<n {
            let prev = out[track.wrapIndex(i - 1)].zone
            if out[i].zone == .brake && prev != .brake {
                let p = out[i]
                marked[i] = RacingLinePoint(x: p.x, y: p.y, z: p.z, latOffset: p.latOffset, speed: p.speed, zone: p.zone, brakeMarker: true)
            }
        }
        return marked
    }
}
