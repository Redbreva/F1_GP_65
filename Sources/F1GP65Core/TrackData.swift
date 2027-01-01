import Foundation

public enum TrackID: String, CaseIterable, Codable, Sendable {
    case silverstone65 = "Silverstone65"
    case brandsHatch = "BrandsHatch"
    case brandsHatch64 = "BrandsHatch64"
    case oultonPark = "OultonPark"
    case oultonPark63 = "OultonPark63"
    case snetterton = "Snetterton"
    case snetterton63 = "Snetterton63"

    public var displayName: String {
        switch self {
        case .silverstone65: return "Silverstone 65"
        case .brandsHatch: return "Brands Hatch"
        case .brandsHatch64: return "Brands Hatch 64"
        case .oultonPark: return "Oulton Park"
        case .oultonPark63: return "Oulton Park 63"
        case .snetterton: return "Snetterton"
        case .snetterton63: return "Snetterton 63"
        }
    }

    public var shortName: String {
        switch self {
        case .silverstone65: return "S65"
        case .brandsHatch: return "BRH"
        case .brandsHatch64: return "B64"
        case .oultonPark: return "OUL"
        case .oultonPark63: return "O63"
        case .snetterton: return "SNE"
        case .snetterton63: return "S63"
        }
    }
}

public struct TrackPoint: Sendable {
    public let x: Double
    public let y: Double
    public let z: Double
    /// Cumulative arc length from start/finish line (metres)
    public let s: Double
    /// Segment length to next point (metres)
    public let ds: Double
    /// Unit forward tangent in XZ plane
    public let tx: Double
    public let tz: Double
    /// Unit rightward normal in XZ plane (clockwise from forward)
    public let rx: Double
    public let rz: Double
    /// Signed curvature (1/m): positive = right turn, negative = left turn
    public let curvature: Double
    /// Longitudinal slope dy/ds
    public let slope: Double
    /// Baseline AI corner/straight speed (m/s)
    public let aiSpeed: Double
    public let kerbLeft: Bool
    public let kerbRight: Bool
}

public struct SceneryTree: Sendable {
    public let x: Double
    public let y: Double
    public let z: Double
    public let kind: Int
    public let height: Double
    public var trunkRadius: Double { max(0.32, min(0.66, height * 0.045)) }
}

public struct SceneryStand: Sendable {
    public let x: Double
    public let y: Double
    public let z: Double
    public let along: Double
    public let kind: Int
}

public struct TrackCorner: Sendable {
    public let name: String
    public let fractionStart: Double
    public let fractionEnd: Double
    public let gearHint: Int
    public let note: String
}

private struct RawSetup: Decodable {
    let finalDrive: Int
    let brakeBias: Int
    let antiRoll: Int
}

private struct RawTrackFile: Decodable {
    let id: String
    let name: String
    let country: String
    let event: String
    let eraNote: String
    let recommendedSetup: RawSetup
    let lengthMetres: Double
    let roadWidthMetres: Double
    let kerbWidthMetres: Double
    let segmentCount: Int
    let estimatedLapSeconds: Double
    let points: [[Double]]
    let trees: [[Double]]
    let stands: [[Double]]
}

public final class TrackData: @unchecked Sendable {
    /// Distance from tarmac edge to the solid wooden catch fence (metres).
    public static let fenceRunOff: Double = 15.0
    /// Minimum distance from tarmac edge to any solid tree trunk (metres).
    /// Slightly inside `fenceRunOff` so trees sit further off-track yet remain genuinely hittable!
    public static let minTreeRunOff: Double = 12.2

    public let id: TrackID
    public let name: String
    public let country: String
    public let event: String
    public let eraNote: String
    public let recommendedSetup: CarSetup
    public let lengthMetres: Double
    public let roadWidthMetres: Double
    public let halfWidth: Double
    public let kerbWidthMetres: Double
    public let estimatedLapSeconds: Double
    public let points: [TrackPoint]
    public let trees: [SceneryTree]
    public let stands: [SceneryStand]
    public let corners: [TrackCorner]

    /// Bounding box in XZ metres for track map rendering
    public let minX: Double
    public let maxX: Double
    public let minZ: Double
    public let maxZ: Double

    public var count: Int { points.count }

    private static var cache: [TrackID: TrackData] = [:]
    private static let lock = NSLock()

    public static func load(_ id: TrackID) -> TrackData {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[id] { return cached }
        guard let url = Bundle.module.url(forResource: id.rawValue, withExtension: "json", subdirectory: "Resources/Tracks")
            ?? Bundle.module.url(forResource: id.rawValue, withExtension: "json", subdirectory: "Tracks")
            ?? Bundle.module.url(forResource: id.rawValue, withExtension: "json")
        else {
            fatalError("Missing track JSON resource: \(id.rawValue).json")
        }
        let data = try! Data(contentsOf: url)
        let raw = try! JSONDecoder().decode(RawTrackFile.self, from: data)
        let built = TrackData(id: id, raw: raw)
        cache[id] = built
        return built
    }

    public static func loadAll() -> [TrackData] {
        TrackID.allCases.map { load($0) }
    }

    private init(id: TrackID, raw: RawTrackFile) {
        self.id = id
        self.name = raw.name
        self.country = raw.country
        self.event = raw.event
        self.eraNote = raw.eraNote
        self.recommendedSetup = CarSetup(
            finalDrive: raw.recommendedSetup.finalDrive,
            brakeBias: raw.recommendedSetup.brakeBias,
            antiRoll: raw.recommendedSetup.antiRoll
        )
        self.roadWidthMetres = raw.roadWidthMetres
        self.halfWidth = raw.roadWidthMetres * 0.5
        self.kerbWidthMetres = raw.kerbWidthMetres
        self.estimatedLapSeconds = raw.estimatedLapSeconds

        let n = raw.points.count
        var pts: [TrackPoint] = []
        pts.reserveCapacity(n)
        var sAcc = 0.0
        var mnX = Double.greatestFiniteMagnitude
        var mxX = -Double.greatestFiniteMagnitude
        var mnZ = Double.greatestFiniteMagnitude
        var mxZ = -Double.greatestFiniteMagnitude

        for i in 0..<n {
            let cur = raw.points[i]
            let prev = raw.points[(i - 1 + n) % n]
            let next = raw.points[(i + 1) % n]
            let x = cur[0], y = cur[1], z = cur[2]
            let ds = hypot(next[0] - x, next[2] - z)
            let dx = next[0] - prev[0]
            let dz = next[2] - prev[2]
            let len = max(hypot(dx, dz), 1e-6)
            let tx = dx / len
            let tz = dz / len
            // Rightward normal for clockwise top-down XZ (Y up)
            let rx = tz
            let rz = -tx
            pts.append(TrackPoint(
                x: x, y: y, z: z,
                s: sAcc, ds: ds,
                tx: tx, tz: tz, rx: rx, rz: rz,
                curvature: cur[3],
                slope: cur[4],
                aiSpeed: cur[5],
                kerbLeft: cur[6] > 0.5,
                kerbRight: cur[7] > 0.5
            ))
            sAcc += ds
            if x < mnX { mnX = x }
            if x > mxX { mxX = x }
            if z < mnZ { mnZ = z }
            if z > mxZ { mxZ = z }
        }
        self.points = pts
        self.lengthMetres = sAcc
        self.minX = mnX; self.maxX = mxX; self.minZ = mnZ; self.maxZ = mxZ

        let rawStands = raw.stands.map {
            SceneryStand(x: $0[0], y: $0[1], z: $0[2], along: $0[3], kind: Int($0[4]))
        }
        self.stands = rawStands

        // Single source of truth for BOTH rendering and solid physics collisions:
        // push any legacy tree that sits too close to the tarmac edge further back (>= minTreeRunOff),
        // and cap uniformly at 480 trees so every single rendered tree is solid (zero invisible trees!).
        let minClear = halfWidth + TrackData.minTreeRunOff
        var cleanTrees: [SceneryTree] = []
        let step = max(1, raw.trees.count / 480)
        for idx in stride(from: 0, to: raw.trees.count, by: step) {
            let t = raw.trees[idx]
            var tx = t[0], ty = t[1], tz = t[2]
            // Find nearest centreline point
            var bestI = 0
            var bestD2 = Double.greatestFiniteMagnitude
            for k in 0..<pts.count {
                let dx = tx - pts[k].x, dz = tz - pts[k].z
                let d2 = dx * dx + dz * dz
                if d2 < bestD2 { bestD2 = d2; bestI = k }
            }
            let d = sqrt(bestD2)
            if d < minClear {
                let nx = d > 1e-3 ? (tx - pts[bestI].x) / d : pts[bestI].rx
                let nz = d > 1e-3 ? (tz - pts[bestI].z) / d : pts[bestI].rz
                let push = minClear + Double((idx * 17) % 5) * 0.45
                let candX = pts[bestI].x + nx * push
                let candZ = pts[bestI].z + nz * push
                // Skip if pushing out drops the tree onto a grandstand or pit garage
                if rawStands.contains(where: { hypot(candX - $0.x, candZ - $0.z) < 19.0 }) { continue }
                tx = candX; tz = candZ
            }
            cleanTrees.append(SceneryTree(x: tx, y: ty, z: tz, kind: Int(t[3]), height: t[4]))
        }
        self.trees = cleanTrees
        self.corners = TrackData.defaultCorners(for: id)
    }

    @inline(__always)
    public func wrapIndex(_ i: Int) -> Int {
        let n = points.count
        let r = i % n
        return r < 0 ? r + n : r
    }

    @inline(__always)
    public func wrapS(_ s: Double) -> Double {
        var r = s.truncatingRemainder(dividingBy: lengthMetres)
        if r < 0 { r += lengthMetres }
        return r
    }

    /// World position, tangent, right normal, elevation, slope, curvature at segment index + fractional t [0,1).
    public func sample(index: Int, t: Double = 0.0) -> (x: Double, y: Double, z: Double, tx: Double, tz: Double, rx: Double, rz: Double, slope: Double, curvature: Double, aiSpeed: Double) {
        let i0 = wrapIndex(index)
        let i1 = wrapIndex(i0 + 1)
        let p0 = points[i0], p1 = points[i1]
        let u = t
        let x = p0.x + (p1.x - p0.x) * u
        let y = p0.y + (p1.y - p0.y) * u
        let z = p0.z + (p1.z - p0.z) * u
        let txRaw = p0.tx + (p1.tx - p0.tx) * u
        let tzRaw = p0.tz + (p1.tz - p0.tz) * u
        let len = max(hypot(txRaw, tzRaw), 1e-6)
        let tx = txRaw / len
        let tz = tzRaw / len
        return (x, y, z, tx, tz, tz, -tx,
                p0.slope + (p1.slope - p0.slope) * u,
                p0.curvature + (p1.curvature - p0.curvature) * u,
                p0.aiSpeed + (p1.aiSpeed - p0.aiSpeed) * u)
    }

    /// World XZ -> track centreline projection around a hint segment (fast local search, falls back to global).
    public func project(x: Double, z: Double, hintIndex: Int?) -> (index: Int, t: Double, s: Double, latOffset: Double, y: Double, slope: Double, tx: Double, tz: Double, rx: Double, rz: Double, distSq: Double) {
        let n = points.count
        var bestI = 0
        var bestD2 = Double.greatestFiniteMagnitude
        if let hint = hintIndex {
            let window = 32
            for d in -window...window {
                let i = wrapIndex(hint + d)
                let p = points[i]
                let dx = x - p.x, dz = z - p.z
                let d2 = dx * dx + dz * dz
                if d2 < bestD2 { bestD2 = d2; bestI = i }
            }
        }
        if hintIndex == nil || bestD2 > 400.0 {
            for i in 0..<n {
                let p = points[i]
                let dx = x - p.x, dz = z - p.z
                let d2 = dx * dx + dz * dz
                if d2 < bestD2 { bestD2 = d2; bestI = i }
            }
        }
        // Check segment starting at bestI and previous segment
        let c0 = bestI
        let cPrev = wrapIndex(bestI - 1)
        func evalSeg(_ i: Int) -> (Double, Double) {
            let p0 = points[i], p1 = points[wrapIndex(i + 1)]
            let sx = p1.x - p0.x, sz = p1.z - p0.z
            let len2 = max(sx * sx + sz * sz, 1e-6)
            let t = max(0.0, min(1.0, ((x - p0.x) * sx + (z - p0.z) * sz) / len2))
            let px = p0.x + sx * t, pz = p0.z + sz * t
            let d2 = (x - px) * (x - px) + (z - pz) * (z - pz)
            return (t, d2)
        }
        let (t0, d0) = evalSeg(c0)
        let (tp, dp) = evalSeg(cPrev)
        let segI = dp < d0 ? cPrev : c0
        let t = dp < d0 ? tp : t0
        let d2 = min(d0, dp)
        let samp = sample(index: segI, t: t)
        let dx = x - samp.x, dz = z - samp.z
        let lat = dx * samp.rx + dz * samp.rz
        let s = points[segI].s + t * points[segI].ds
        return (segI, t, s, lat, samp.y, samp.slope, samp.tx, samp.tz, samp.rx, samp.rz, d2)
    }

    public func cornerName(at s: Double) -> TrackCorner? {
        let f = wrapS(s) / lengthMetres
        return corners.first { f >= $0.fractionStart && f <= $0.fractionEnd }
    }

    private static func defaultCorners(for id: TrackID) -> [TrackCorner] {
        switch id {
        case .silverstone65:
            return [
                TrackCorner(name: "Copse", fractionStart: 0.07, fractionEnd: 0.12, gearHint: 4, note: "Fast right onto Maggotts."),
                TrackCorner(name: "Becketts", fractionStart: 0.26, fractionEnd: 0.32, gearHint: 2, note: "Classic outer triangle right-hander."),
                TrackCorner(name: "Chapel Curve", fractionStart: 0.35, fractionEnd: 0.39, gearHint: 4, note: "Flat-out launch onto Hangar Straight."),
                TrackCorner(name: "Stowe", fractionStart: 0.53, fractionEnd: 0.58, gearHint: 3, note: "Fast sweeping right — no Vale chicane."),
                TrackCorner(name: "Club", fractionStart: 0.65, fractionEnd: 0.71, gearHint: 3, note: "Wide right onto Abbey Straight."),
                TrackCorner(name: "Abbey", fractionStart: 0.77, fractionEnd: 0.82, gearHint: 4, note: "Sweeping left up Farm Straight."),
                TrackCorner(name: "Woodcote", fractionStart: 0.93, fractionEnd: 0.98, gearHint: 5, note: "Flat-out drift onto the pit straight."),
            ]
        case .brandsHatch:
            return [
                TrackCorner(name: "Paddock Hill Bend", fractionStart: 0.06, fractionEnd: 0.14, gearHint: 3, note: "Blind plunge right — brake before the crest."),
                TrackCorner(name: "Druids", fractionStart: 0.18, fractionEnd: 0.26, gearHint: 2, note: "Uphill hairpin right."),
                TrackCorner(name: "Graham Hill Bend", fractionStart: 0.29, fractionEnd: 0.35, gearHint: 3, note: "Downhill left into Cooper Straight."),
                TrackCorner(name: "Surtees", fractionStart: 0.38, fractionEnd: 0.44, gearHint: 3, note: "Smooth left leading onto the GP loop."),
                TrackCorner(name: "Hawthorn Hill", fractionStart: 0.54, fractionEnd: 0.60, gearHint: 4, note: "Blind right over the ridge."),
                TrackCorner(name: "Westfield", fractionStart: 0.66, fractionEnd: 0.72, gearHint: 3, note: "Fast right dropping into Dingle Dell."),
                TrackCorner(name: "Dingle Dell", fractionStart: 0.75, fractionEnd: 0.82, gearHint: 3, note: "Quick dip and crest."),
                TrackCorner(name: "Stirling's & Clearways", fractionStart: 0.86, fractionEnd: 0.95, gearHint: 3, note: "Long right onto Brabham Straight."),
            ]
        case .brandsHatch64:
            return [
                TrackCorner(name: "Paddock Hill Bend", fractionStart: 0.09, fractionEnd: 0.15, gearHint: 3, note: "Blind plunge right — brake before the crest."),
                TrackCorner(name: "Druids", fractionStart: 0.19, fractionEnd: 0.24, gearHint: 2, note: "Uphill hairpin right."),
                TrackCorner(name: "Graham Hill Bend", fractionStart: 0.25, fractionEnd: 0.30, gearHint: 2, note: "Downhill left into Cooper Straight."),
                TrackCorner(name: "Surtees", fractionStart: 0.35, fractionEnd: 0.41, gearHint: 3, note: "Smooth left onto the GP loop."),
                TrackCorner(name: "Hawthorn Hill", fractionStart: 0.54, fractionEnd: 0.60, gearHint: 4, note: "Fast sweeping right over the ridge."),
                TrackCorner(name: "Westfield", fractionStart: 0.63, fractionEnd: 0.69, gearHint: 3, note: "Blind right dropping to Dingle Dell."),
                TrackCorner(name: "Dingle Dell", fractionStart: 0.73, fractionEnd: 0.78, gearHint: 3, note: "Quick dip and crest."),
                TrackCorner(name: "Stirling's", fractionStart: 0.79, fractionEnd: 0.85, gearHint: 2, note: "Tight left back toward Clearways."),
                TrackCorner(name: "Clearways", fractionStart: 0.90, fractionEnd: 0.96, gearHint: 3, note: "Long right onto Brabham Straight."),
            ]
        case .oultonPark:
            return [
                TrackCorner(name: "Old Hall", fractionStart: 0.06, fractionEnd: 0.13, gearHint: 3, note: "Fast sweeping right after the pits."),
                TrackCorner(name: "Cascades", fractionStart: 0.22, fractionEnd: 0.30, gearHint: 3, note: "Plunging left toward the lake."),
                TrackCorner(name: "Island Bend", fractionStart: 0.40, fractionEnd: 0.47, gearHint: 4, note: "Quick left setting up Shell Oils."),
                TrackCorner(name: "Shell Oils", fractionStart: 0.52, fractionEnd: 0.60, gearHint: 2, note: "Tight hairpin right."),
                TrackCorner(name: "Druids", fractionStart: 0.70, fractionEnd: 0.78, gearHint: 3, note: "Double-apex right."),
                TrackCorner(name: "Lodge", fractionStart: 0.88, fractionEnd: 0.95, gearHint: 2, note: "Hard braking before the uphill exit."),
            ]
        case .oultonPark63:
            return [
                TrackCorner(name: "Old Hall", fractionStart: 0.04, fractionEnd: 0.10, gearHint: 3, note: "Fast right after the pit straight."),
                TrackCorner(name: "Cascades", fractionStart: 0.16, fractionEnd: 0.22, gearHint: 3, note: "Plunging left toward the lake."),
                TrackCorner(name: "Island Bend", fractionStart: 0.29, fractionEnd: 0.35, gearHint: 4, note: "Sweeping left into the southern loop."),
                TrackCorner(name: "Esso Hairpin", fractionStart: 0.36, fractionEnd: 0.42, gearHint: 2, note: "Tight hairpin right (later Shell Oils)."),
                TrackCorner(name: "Britten's", fractionStart: 0.46, fractionEnd: 0.52, gearHint: 2, note: "Narrow exit bend past the lake."),
                TrackCorner(name: "Knickerbrook", fractionStart: 0.61, fractionEnd: 0.68, gearHint: 3, note: "Fast pre-chicane right into Clay Hill."),
                TrackCorner(name: "Druids", fractionStart: 0.76, fractionEnd: 0.83, gearHint: 3, note: "Double-apex parkland right."),
                TrackCorner(name: "Lodge", fractionStart: 0.89, fractionEnd: 0.95, gearHint: 2, note: "Tight right back onto the straight."),
            ]
        case .snetterton:
            return [
                TrackCorner(name: "Riches", fractionStart: 0.08, fractionEnd: 0.15, gearHint: 4, note: "Flat-out nerve test right."),
                TrackCorner(name: "Sears", fractionStart: 0.20, fractionEnd: 0.28, gearHint: 3, note: "Right-hander onto the back straight."),
                TrackCorner(name: "Esses", fractionStart: 0.46, fractionEnd: 0.57, gearHint: 2, note: "Heavy braking from top speed."),
                TrackCorner(name: "Coram", fractionStart: 0.72, fractionEnd: 0.82, gearHint: 4, note: "Long sweeping right — hold the drift."),
                TrackCorner(name: "Russell", fractionStart: 0.88, fractionEnd: 0.96, gearHint: 2, note: "Tight flick back to the start straight."),
            ]
        case .snetterton63:
            return [
                TrackCorner(name: "Riches", fractionStart: 0.12, fractionEnd: 0.20, gearHint: 4, note: "Fast sweeping right off Senna Straight."),
                TrackCorner(name: "Sears", fractionStart: 0.26, fractionEnd: 0.32, gearHint: 2, note: "Tight right onto the Norwich Straight."),
                TrackCorner(name: "Bomb Hole", fractionStart: 0.57, fractionEnd: 0.65, gearHint: 2, note: "Heavy braking dip at the far end."),
                TrackCorner(name: "Coram", fractionStart: 0.68, fractionEnd: 0.86, gearHint: 4, note: "Long sweeping right — balance the drift."),
                TrackCorner(name: "Russell", fractionStart: 0.87, fractionEnd: 0.92, gearHint: 2, note: "Sharp left back to the pit straight."),
            ]
        }
    }
}
