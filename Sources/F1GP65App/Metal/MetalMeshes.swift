import Metal
import simd
import F1GP65Core

/// 64-byte vertex matching `VertexIn` in `MetalShaders.swift`.
struct Vtx {
    var pos: SIMD4<Float>    // xyz, w=1
    var norm: SIMD4<Float>   // xyz, w=matID
    var col: SIMD4<Float>    // rgba
    var extra: SIMD4<Float>  // u, v, metallic, roughness
}

enum MatID {
    static let tarmac: Float = 1
    static let grass: Float = 2
    static let carPaint: Float = 3
    static let metal: Float = 4
    static let tyre: Float = 5
    static let wood: Float = 6
    static let building: Float = 7
    static let foliage: Float = 8
    static let bale: Float = 9
    static let racingLine: Float = 10
    static let perspex: Float = 11
}

final class GPUMesh {
    let buffer: MTLBuffer
    let vertexCount: Int
    init?(device: MTLDevice, vertices: [Vtx]) {
        guard !vertices.isEmpty,
              let buf = device.makeBuffer(bytes: vertices, length: vertices.count * MemoryLayout<Vtx>.stride, options: .storageModeShared)
        else { return nil }
        self.buffer = buf
        self.vertexCount = vertices.count
    }
}

final class MeshBuilder {
    var verts: [Vtx] = []

    func reserve(_ n: Int) { verts.reserveCapacity(verts.count + n) }

    func tri(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>,
             n0: SIMD3<Float>? = nil, n1: SIMD3<Float>? = nil, n2: SIMD3<Float>? = nil,
             col: SIMD4<Float>, mat: Float,
             uv0: SIMD2<Float> = .zero, uv1: SIMD2<Float> = .zero, uv2: SIMD2<Float> = .zero,
             metallic: Float = 0, roughness: Float = 0.5) {
        let flat = simd_normalize(simd_cross(p1 - p0, p2 - p0))
        let nn0 = n0 ?? flat, nn1 = n1 ?? flat, nn2 = n2 ?? flat
        verts.append(Vtx(pos: SIMD4(p0, 1), norm: SIMD4(nn0, mat), col: col, extra: SIMD4(uv0.x, uv0.y, metallic, roughness)))
        verts.append(Vtx(pos: SIMD4(p1, 1), norm: SIMD4(nn1, mat), col: col, extra: SIMD4(uv1.x, uv1.y, metallic, roughness)))
        verts.append(Vtx(pos: SIMD4(p2, 1), norm: SIMD4(nn2, mat), col: col, extra: SIMD4(uv2.x, uv2.y, metallic, roughness)))
    }

    func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
              col: SIMD4<Float>, mat: Float,
              uva: SIMD2<Float> = SIMD2(0, 0), uvb: SIMD2<Float> = SIMD2(1, 0),
              uvc: SIMD2<Float> = SIMD2(1, 1), uvd: SIMD2<Float> = SIMD2(0, 1),
              metallic: Float = 0, roughness: Float = 0.5) {
        tri(a, b, c, col: col, mat: mat, uv0: uva, uv1: uvb, uv2: uvc, metallic: metallic, roughness: roughness)
        tri(a, c, d, col: col, mat: mat, uv0: uva, uv1: uvc, uv2: uvd, metallic: metallic, roughness: roughness)
    }

    func box(center: SIMD3<Float>, half: SIMD3<Float>, yaw: Float = 0, col: SIMD4<Float>, mat: Float, metallic: Float = 0, roughness: Float = 0.65) {
        let m = M4.rotYaw(yaw)
        func p(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
            let v = m * SIMD4(x * half.x, y * half.y, z * half.z, 0)
            return center + SIMD3(v.x, v.y, v.z)
        }
        let p000 = p(-1,-1,-1), p100 = p(1,-1,-1), p110 = p(1,1,-1), p010 = p(-1,1,-1)
        let p001 = p(-1,-1, 1), p101 = p(1,-1, 1), p111 = p(1,1, 1), p011 = p(-1,1, 1)
        quad(p001, p101, p111, p011, col: col, mat: mat, metallic: metallic, roughness: roughness) // +Z
        quad(p100, p000, p010, p110, col: col, mat: mat, metallic: metallic, roughness: roughness) // -Z
        quad(p101, p100, p110, p111, col: col, mat: mat, metallic: metallic, roughness: roughness) // +X
        quad(p000, p001, p011, p010, col: col, mat: mat, metallic: metallic, roughness: roughness) // -X
        quad(p011, p111, p110, p010, col: col, mat: mat, metallic: metallic, roughness: roughness) // +Y
        quad(p000, p100, p101, p001, col: col, mat: mat, metallic: metallic, roughness: roughness) // -Y
    }

    /// Smooth cylinder / tapered tube between two arbitrary 3D points.
    func tube(from a: SIMD3<Float>, to b: SIMD3<Float>, r0: Float, r1: Float? = nil, segs: Int = 10,
              col: SIMD4<Float>, mat: Float, metallic: Float = 0, roughness: Float = 0.25, caps: Bool = true) {
        let rb = r1 ?? r0
        let axis = b - a
        let len = simd_length(axis)
        guard len > 1e-4 else { return }
        let d = axis / len
        let ref = abs(d.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let u = simd_normalize(simd_cross(ref, d))
        let v = simd_cross(d, u)
        for i in 0..<segs {
            let t0 = Float(i) / Float(segs) * 2 * .pi
            let t1 = Float(i + 1) / Float(segs) * 2 * .pi
            let n0 = u * cos(t0) + v * sin(t0)
            let n1 = u * cos(t1) + v * sin(t1)
            let p00 = a + n0 * r0, p01 = a + n1 * r0
            let p10 = b + n0 * rb, p11 = b + n1 * rb
            tri(p00, p01, p11, n0: n0, n1: n1, n2: n1, col: col, mat: mat, uv0: SIMD2(t0, 0), uv1: SIMD2(t1, 0), uv2: SIMD2(t1, 1), metallic: metallic, roughness: roughness)
            tri(p00, p11, p10, n0: n0, n1: n1, n2: n0, col: col, mat: mat, uv0: SIMD2(t0, 0), uv1: SIMD2(t1, 1), uv2: SIMD2(t0, 1), metallic: metallic, roughness: roughness)
            if caps {
                tri(a, p01, p00, n0: -d, n1: -d, n2: -d, col: col, mat: mat, metallic: metallic, roughness: roughness)
                tri(b, p10, p11, n0: d, n1: d, n2: d, col: col, mat: mat, metallic: metallic, roughness: roughness)
            }
        }
    }

    /// Smooth ellipsoid / sphere (used for sculpted foliage, helmet, mirrors).
    func ellipsoid(center: SIMD3<Float>, radii: SIMD3<Float>, stacks: Int = 8, slices: Int = 12,
                   col: SIMD4<Float>, mat: Float, metallic: Float = 0, roughness: Float = 0.65) {
        for s in 0..<stacks {
            let v0 = Float(s) / Float(stacks) * .pi
            let v1 = Float(s + 1) / Float(stacks) * .pi
            for k in 0..<slices {
                let u0 = Float(k) / Float(slices) * 2 * .pi
                let u1 = Float(k + 1) / Float(slices) * 2 * .pi
                func pt(_ u: Float, _ v: Float) -> (SIMD3<Float>, SIMD3<Float>) {
                    let n = SIMD3<Float>(sin(v) * cos(u), cos(v), sin(v) * sin(u))
                    return (center + n * radii, simd_normalize(n / radii))
                }
                let a = pt(u0, v0), b = pt(u1, v0), c = pt(u1, v1), d = pt(u0, v1)
                tri(a.0, b.0, c.0, n0: a.1, n1: b.1, n2: c.1, col: col, mat: mat, uv0: SIMD2(u0, v0), uv1: SIMD2(u1, v0), uv2: SIMD2(u1, v1), metallic: metallic, roughness: roughness)
                tri(a.0, c.0, d.0, n0: a.1, n1: c.1, n2: d.1, col: col, mat: mat, uv0: SIMD2(u0, v0), uv1: SIMD2(u1, v1), uv2: SIMD2(u0, v1), metallic: metallic, roughness: roughness)
            }
        }
    }

    /// Smooth torus around Z axis (for steering wheel rim, nose intake lip, roll hoop).
    func torusZ(center: SIMD3<Float>, majorR: Float, minorR: Float, majorSegs: Int = 36, minorSegs: Int = 14,
                arcStart: Float = 0, arcEnd: Float = 2 * .pi, scale: SIMD3<Float> = SIMD3(1, 1, 1),
                col: SIMD4<Float>, mat: Float, metallic: Float = 0, roughness: Float = 0.2) {
        for i in 0..<majorSegs {
            let a0 = arcStart + (arcEnd - arcStart) * Float(i) / Float(majorSegs)
            let a1 = arcStart + (arcEnd - arcStart) * Float(i + 1) / Float(majorSegs)
            for j in 0..<minorSegs {
                let b0 = Float(j) / Float(minorSegs) * 2 * .pi
                let b1 = Float(j + 1) / Float(minorSegs) * 2 * .pi
                func pt(_ a: Float, _ b: Float) -> (SIMD3<Float>, SIMD3<Float>) {
                    let r = majorR + minorR * cos(b)
                    let p = SIMD3<Float>(cos(a) * r, sin(a) * r, minorR * sin(b)) * scale + center
                    let n = simd_normalize(SIMD3<Float>(cos(a) * cos(b), sin(a) * cos(b), sin(b)))
                    return (p, n)
                }
                let p0 = pt(a0, b0), p1 = pt(a1, b0), p2 = pt(a1, b1), p3 = pt(a0, b1)
                tri(p0.0, p1.0, p2.0, n0: p0.1, n1: p1.1, n2: p2.1, col: col, mat: mat, uv0: SIMD2(a0, b0), uv1: SIMD2(a1, b0), uv2: SIMD2(a1, b1), metallic: metallic, roughness: roughness)
                tri(p0.0, p2.0, p3.0, n0: p0.1, n1: p2.1, n2: p3.1, col: col, mat: mat, uv0: SIMD2(a0, b0), uv1: SIMD2(a1, b1), uv2: SIMD2(a0, b1), metallic: metallic, roughness: roughness)
            }
        }
    }

    func build(device: MTLDevice) -> GPUMesh? {
        GPUMesh(device: device, vertices: verts)
    }
}

// MARK: - 1965 Lotus 33 3D Mesh Set

/// Per-circuit visual identity: time-of-day lighting, sky mood, road/grass palette, fence style,
/// tree palette/proportions, and period grandstand/pit-garage architecture.
struct CircuitVisualTheme {
    enum FenceStyle { case timberAirfield, greenMSV, whiteEstate, concreteSteel }
    enum StandStyle { case classicBrick, brandsCantilever, oultonEstate, snettertonHangar }
    enum TreeStyle { case balanced, denseWoodland, airyParkland, sparsePlain }

    let sunDir: SIMD3<Float>
    let sunColor: SIMD3<Float>
    let hazeDensity: Float
    let fogColor: SIMD3<Float>
    let skyZenith: SIMD3<Float>
    let skyMid: SIMD3<Float>
    let skyHorizon: SIMD3<Float>
    let cloudLit: SIMD3<Float>
    let cloudShade: SIMD3<Float>
    let cloudCover: Float

    let roadCol: SIMD4<Float>
    let vergeCol: SIMD4<Float>
    let grassCol: SIMD4<Float>
    let bankCol: SIMD4<Float>
    let floorCol: SIMD4<Float>
    let hillTintLow: SIMD4<Float>
    let hillTintHigh: SIMD4<Float>
    let kerbA: SIMD4<Float>
    let kerbB: SIMD4<Float>

    let fenceStyle: FenceStyle
    let standStyle: StandStyle
    let treeStyle: TreeStyle

    static func forTrack(_ id: TrackID) -> CircuitVisualTheme {
        switch id {
        case .silverstone65:
            // High-summer Northamptonshire RAF airfield: crisp bright daylight, weathered grey tarmac, brown timber
            return CircuitVisualTheme(
                sunDir: simd_normalize(SIMD3(0.45, 0.62, -0.64)),
                sunColor: SIMD3(2.25, 2.08, 1.82),
                hazeDensity: 0.0017,
                fogColor: SIMD3(0.73, 0.78, 0.80),
                skyZenith: SIMD3(0.07, 0.25, 0.58),
                skyMid: SIMD3(0.28, 0.56, 0.84),
                skyHorizon: SIMD3(0.84, 0.87, 0.86),
                cloudLit: SIMD3(1.06, 1.04, 1.00),
                cloudShade: SIMD3(0.54, 0.60, 0.68),
                cloudCover: 0.72,
                roadCol: SIMD4(0.25, 0.255, 0.268, 1),
                vergeCol: SIMD4(0.48, 0.43, 0.31, 1),
                grassCol: SIMD4(0.18, 0.36, 0.13, 1),
                bankCol: SIMD4(0.15, 0.30, 0.11, 1),
                floorCol: SIMD4(0.16, 0.32, 0.12, 1),
                hillTintLow: SIMD4(0.15, 0.31, 0.11, 1),
                hillTintHigh: SIMD4(0.20, 0.38, 0.14, 1),
                kerbA: SIMD4(0.76, 0.16, 0.14, 1),
                kerbB: SIMD4(0.92, 0.90, 0.84, 1),
                fenceStyle: .timberAirfield,
                standStyle: .classicBrick,
                treeStyle: .balanced
            )
        case .brandsHatch64:
            // Golden late-afternoon Kentish amphitheatre: low amber sun, rich emerald hills, green MSV barriers
            return CircuitVisualTheme(
                sunDir: simd_normalize(SIMD3(0.74, 0.27, -0.61)),
                sunColor: SIMD3(2.45, 1.72, 1.15),
                hazeDensity: 0.0022,
                fogColor: SIMD3(0.74, 0.68, 0.58),
                skyZenith: SIMD3(0.09, 0.18, 0.42),
                skyMid: SIMD3(0.34, 0.44, 0.64),
                skyHorizon: SIMD3(0.92, 0.74, 0.54),
                cloudLit: SIMD3(1.10, 0.88, 0.66),
                cloudShade: SIMD3(0.42, 0.44, 0.54),
                cloudCover: 0.66,
                roadCol: SIMD4(0.19, 0.195, 0.208, 1),
                vergeCol: SIMD4(0.44, 0.35, 0.22, 1),
                grassCol: SIMD4(0.13, 0.31, 0.09, 1),
                bankCol: SIMD4(0.10, 0.24, 0.075, 1),
                floorCol: SIMD4(0.11, 0.25, 0.08, 1),
                hillTintLow: SIMD4(0.10, 0.24, 0.08, 1),
                hillTintHigh: SIMD4(0.17, 0.35, 0.11, 1),
                kerbA: SIMD4(0.80, 0.18, 0.12, 1),
                kerbB: SIMD4(0.94, 0.90, 0.78, 1),
                fenceStyle: .greenMSV,
                standStyle: .brandsCantilever,
                treeStyle: .denseWoodland
            )
        case .oultonPark63:
            // Fresh crisp Cheshire morning: pale-gold low sun from left, gentle mist, white estate railings, red brick
            return CircuitVisualTheme(
                sunDir: simd_normalize(SIMD3(-0.62, 0.35, -0.70)),
                sunColor: SIMD3(2.05, 1.98, 1.66),
                hazeDensity: 0.0028,
                fogColor: SIMD3(0.76, 0.81, 0.79),
                skyZenith: SIMD3(0.12, 0.27, 0.50),
                skyMid: SIMD3(0.36, 0.56, 0.74),
                skyHorizon: SIMD3(0.86, 0.89, 0.84),
                cloudLit: SIMD3(1.04, 1.01, 0.94),
                cloudShade: SIMD3(0.56, 0.62, 0.66),
                cloudCover: 0.58,
                roadCol: SIMD4(0.18, 0.19, 0.20, 1),
                vergeCol: SIMD4(0.38, 0.36, 0.24, 1),
                grassCol: SIMD4(0.14, 0.38, 0.12, 1),
                bankCol: SIMD4(0.11, 0.31, 0.10, 1),
                floorCol: SIMD4(0.12, 0.33, 0.10, 1),
                hillTintLow: SIMD4(0.11, 0.31, 0.10, 1),
                hillTintHigh: SIMD4(0.19, 0.43, 0.15, 1),
                kerbA: SIMD4(0.72, 0.14, 0.14, 1),
                kerbB: SIMD4(0.95, 0.94, 0.88, 1),
                fenceStyle: .whiteEstate,
                standStyle: .oultonEstate,
                treeStyle: .airyParkland
            )
        case .snetterton63:
            // Brisk Norfolk RAF airfield: cooler silver-blue sky, wider haze, straw-gold verge, concrete & steel
            return CircuitVisualTheme(
                sunDir: simd_normalize(SIMD3(-0.36, 0.45, 0.82)),
                sunColor: SIMD3(1.88, 1.94, 2.02),
                hazeDensity: 0.0024,
                fogColor: SIMD3(0.68, 0.73, 0.77),
                skyZenith: SIMD3(0.14, 0.24, 0.38),
                skyMid: SIMD3(0.36, 0.48, 0.60),
                skyHorizon: SIMD3(0.76, 0.79, 0.81),
                cloudLit: SIMD3(0.92, 0.94, 0.96),
                cloudShade: SIMD3(0.42, 0.47, 0.54),
                cloudCover: 0.86,
                roadCol: SIMD4(0.28, 0.28, 0.285, 1),
                vergeCol: SIMD4(0.56, 0.50, 0.33, 1),
                grassCol: SIMD4(0.20, 0.32, 0.15, 1),
                bankCol: SIMD4(0.17, 0.28, 0.13, 1),
                floorCol: SIMD4(0.18, 0.29, 0.14, 1),
                hillTintLow: SIMD4(0.17, 0.28, 0.13, 1),
                hillTintHigh: SIMD4(0.24, 0.35, 0.17, 1),
                kerbA: SIMD4(0.14, 0.14, 0.15, 1),
                kerbB: SIMD4(0.92, 0.86, 0.28, 1),
                fenceStyle: .concreteSteel,
                standStyle: .snettertonHangar,
                treeStyle: .sparsePlain
            )
        }
    }
}

struct Lotus33Meshes {
    let bodyPaint: GPUMesh      // Tinted per team livery! (matID = 3)
    let bodyDetails: GPUMesh    // Wishbones, chrome roll hoop, V8 cam covers, brass trumpets, exhausts, mirrors, cockpit tub
    let stripe: GPUMesh         // Tinted per team stripe!
    let driver: GPUMesh         // Shown on rival cars & Chase Cam (hidden inside cockpit!)
    let wheelFront: GPUMesh     // Narrow 5.00-15 Dunlop R6 + alloy wobbly-web rim + spinner
    let wheelRear: GPUMesh      // Wider 6.50-15 Dunlop R6 + alloy wobbly-web rim + spinner
    let steeringWheel: GPUMesh  // 3-spoke oxblood leather & alloy Lotus 33 wheel rotated live inside cockpit!
    let windscreen: GPUMesh     // Curved translucent wrap-around 1965 Perspex windscreen
    let mirrorGlassLeft: GPUMesh  // Live rear-view glass disc facing driver (-Z) inside left chrome pod
    let mirrorGlassRight: GPUMesh // Live rear-view glass disc facing driver (-Z) inside right chrome pod
    let contactShadow: GPUMesh    // Soft grounded AO ellipses under chassis & all 4 tyres

    static func build(device: MTLDevice) -> Lotus33Meshes {
        // Coordinate convention: local +Z = forward (nose), +Y = up, +X = right
        let chrome = SIMD4<Float>(0.88, 0.90, 0.93, 1)
        let alloy = SIMD4<Float>(0.76, 0.78, 0.80, 1)
        let exhaust = SIMD4<Float>(0.74, 0.70, 0.64, 1)
        let brass = SIMD4<Float>(0.88, 0.66, 0.22, 1)
        let dark = SIMD4<Float>(0.05, 0.05, 0.06, 1)
        let tyreCol = SIMD4<Float>(0.045, 0.045, 0.048, 1)
        let brg = SIMD4<Float>(0.025, 0.145, 0.060, 1) // authentic deep British Racing Green
        let yellow = SIMD4<Float>(1.00, 0.78, 0.04, 1)  // rich warm period racing yellow (matches AppIcon)
        let white = SIMD4<Float>(0.95, 0.95, 0.91, 1)

        // 1. Monocoque cigar-shaped body shell with sleek low-slung oval radiator mouth
        let paintB = MeshBuilder()
        let sections: [(z: Float, rx: Float, ry: Float, yc: Float)] = [
            (-1.82, 0.14, 0.13, 0.39),
            (-1.58, 0.24, 0.19, 0.39),
            (-1.18, 0.32, 0.24, 0.38),
            (-0.68, 0.37, 0.28, 0.36),
            (-0.18, 0.38, 0.28, 0.35),
            ( 0.42, 0.36, 0.25, 0.33),
            ( 0.90, 0.32, 0.215, 0.315),
            ( 1.32, 0.275, 0.178, 0.295),
            ( 1.68, 0.228, 0.140, 0.278),
            ( 1.92, 0.182, 0.106, 0.268),
            ( 2.00, 0.158, 0.088, 0.264), // crisp rolled outer oval intake lip
            ( 1.98, 0.134, 0.066, 0.262), // lip inner edge curving into radiator mouth
            ( 1.84, 0.128, 0.062, 0.262), // deep recessed intake throat
        ]
        let ringN = 32
        var rings: [[(SIMD3<Float>, SIMD3<Float>)]] = []
        for (idx, s) in sections.enumerated() {
            var r: [(SIMD3<Float>, SIMD3<Float>)] = []
            let isInwardLip = idx >= sections.count - 2
            for k in 0..<ringN {
                let ang = Float(k) / Float(ringN) * 2 * .pi
                let ca = cos(ang), sa = sin(ang)
                let x = ca * s.rx
                var y = sa * s.ry + s.yc
                if sa < -0.45 && idx < 9 { y = s.yc - s.ry * 0.80 + (sa + 0.45) * s.ry * 0.18 }
                // Open cockpit recess behind z = 0.44
                if s.z >= -0.36 && s.z <= 0.46 && sa > 0.56 { y -= 0.10 }
                var n = simd_normalize(SIMD3<Float>(ca / max(s.rx, 0.05), sa / max(s.ry, 0.05), s.z > 1.8 ? 0.40 : (s.z < -1.6 ? -0.30 : 0.0)))
                if isInwardLip { n = -n }
                r.append((SIMD3(x, y, s.z), n))
            }
            rings.append(r)
        }
        for i in 0..<(rings.count - 1) {
            for k in 0..<ringN {
                let kn = (k + 1) % ringN
                let a = rings[i][k], b = rings[i][kn], c = rings[i + 1][kn], d = rings[i + 1][k]
                paintB.tri(a.0, c.0, b.0, n0: a.1, n1: c.1, n2: b.1, col: brg, mat: MatID.carPaint, metallic: 0.18, roughness: 0.18)
                paintB.tri(a.0, d.0, c.0, n0: a.1, n1: d.1, n2: c.1, col: brg, mat: MatID.carPaint, metallic: 0.18, roughness: 0.18)
            }
        }
        // Tail cap (nose is now a real recessed hollow oval intake — NOT a green plug!)
        let tailC = SIMD3<Float>(0, 0.39, -1.84)
        for k in 0..<ringN {
            let kn = (k + 1) % ringN
            paintB.tri(tailC, rings[0][k].0, rings[0][kn].0, n0: SIMD3(0,0,-1), n1: SIMD3(0,0,-1), n2: SIMD3(0,0,-1), col: brg, mat: MatID.carPaint, metallic: 0.18, roughness: 0.18)
        }

        // 1b. Sleek contoured monocoque cockpit side coaming lips & scuttle cowl
        // Follows the cigar fuselage curvature so exterior views stay smooth while cockpit view has real green tub sides!
        for side in [Float(-1), Float(1)] {
            let coamPts: [(z: Float, xin: Float, xmid: Float, xout: Float, ytop: Float, ymid: Float, ybot: Float)] = [
                (-0.40, 0.258, 0.312, 0.356, 0.580, 0.540, 0.440),
                (-0.22, 0.268, 0.326, 0.372, 0.596, 0.556, 0.440),
                ( 0.04, 0.268, 0.328, 0.374, 0.596, 0.552, 0.435),
                ( 0.28, 0.260, 0.320, 0.366, 0.588, 0.542, 0.425),
                ( 0.48, 0.236, 0.298, 0.348, 0.574, 0.526, 0.415),
                ( 0.56, 0.205, 0.272, 0.326, 0.558, 0.506, 0.405),
            ]
            for i in 0..<(coamPts.count - 1) {
                let a = coamPts[i], b = coamPts[i + 1]
                let xi0 = side * a.xin, xm0 = side * a.xmid, xo0 = side * a.xout
                let xi1 = side * b.xin, xm1 = side * b.xmid, xo1 = side * b.xout
                if side > 0 {
                    // Inner rolled top lip
                    paintB.quad(SIMD3(xi0, a.ytop, a.z), SIMD3(xi1, b.ytop, b.z), SIMD3(xm1, b.ymid + 0.025, b.z), SIMD3(xm0, a.ymid + 0.025, a.z), col: brg, mat: MatID.carPaint, metallic: 0.18, roughness: 0.18)
                    // Smooth outer shoulder rounding into fuselage side
                    paintB.quad(SIMD3(xm0, a.ymid + 0.025, a.z), SIMD3(xm1, b.ymid + 0.025, b.z), SIMD3(xo1, b.ybot, b.z), SIMD3(xo0, a.ybot, a.z), col: brg, mat: MatID.carPaint, metallic: 0.18, roughness: 0.18)
                    // Inner BRG coaming upper bevel facing driver
                    paintB.quad(SIMD3(xi0, a.ytop - 0.075, a.z), SIMD3(xi1, b.ytop - 0.075, b.z), SIMD3(xi1, b.ytop, b.z), SIMD3(xi0, a.ytop, a.z), col: brg, mat: MatID.carPaint, metallic: 0.16, roughness: 0.22)
                } else {
                    paintB.quad(SIMD3(xm0, a.ymid + 0.025, a.z), SIMD3(xm1, b.ymid + 0.025, b.z), SIMD3(xi1, b.ytop, b.z), SIMD3(xi0, a.ytop, a.z), col: brg, mat: MatID.carPaint, metallic: 0.18, roughness: 0.18)
                    paintB.quad(SIMD3(xo0, a.ybot, a.z), SIMD3(xo1, b.ybot, b.z), SIMD3(xm1, b.ymid + 0.025, b.z), SIMD3(xm0, a.ymid + 0.025, a.z), col: brg, mat: MatID.carPaint, metallic: 0.18, roughness: 0.18)
                    paintB.quad(SIMD3(xi0, a.ytop, a.z), SIMD3(xi1, b.ytop, b.z), SIMD3(xi1, b.ytop - 0.075, b.z), SIMD3(xi0, a.ytop - 0.075, a.z), col: brg, mat: MatID.carPaint, metallic: 0.16, roughness: 0.22)
                }
            }
        }
        // Watertight sculpted BRG front scuttle deck & inner bulkhead sealing the cockpit cleanly
        // (NO see-through gaps either side of the yellow stripe!)
        let scutSegs = 20
        for i in 0..<scutSegs {
            let t0 = -1.0 + 2.0 * Float(i) / Float(scutSegs)
            let t1 = -1.0 + 2.0 * Float(i + 1) / Float(scutSegs)
            func sp(_ t: Float, _ zOff: Float, _ yDrop: Float) -> SIMD3<Float> {
                let x = sin(t * 1.25) * 0.348
                let z = 0.56 - 0.16 * (t * t) + zOff
                let y = 0.588 - 0.036 * (t * t) - yDrop
                return SIMD3(x, y, z)
            }
            // Top forward deck curving down seamlessly into the nosecone
            paintB.quad(sp(t0, -0.06, 0.008), sp(t0, 0.18, 0.044), sp(t1, 0.18, 0.044), sp(t1, -0.06, 0.008),
                        col: brg, mat: MatID.carPaint, metallic: 0.18, roughness: 0.18)
            // Rear downward cockpit apron wall sealing right behind the dash/scuttle lip
            let rTop0 = sp(t0, -0.06, 0.008), rTop1 = sp(t1, -0.06, 0.008)
            let rBot0 = SIMD3<Float>(rTop0.x * 0.94, 0.36, rTop0.z - 0.02)
            let rBot1 = SIMD3<Float>(rTop1.x * 0.94, 0.36, rTop1.z - 0.02)
            paintB.quad(rBot0, rTop0, rTop1, rBot1, col: brg, mat: MatID.carPaint, metallic: 0.16, roughness: 0.22)
            // Forward skirt dropping seamlessly into the cigar fuselage flanks
            let fTop0 = sp(t0, 0.18, 0.044), fTop1 = sp(t1, 0.18, 0.044)
            let fBot0 = SIMD3<Float>(fTop0.x * 0.98, 0.38, fTop0.z + 0.04)
            let fBot1 = SIMD3<Float>(fTop1.x * 0.98, 0.38, fTop1.z + 0.04)
            paintB.quad(fTop0, fBot0, fBot1, fTop1, col: brg, mat: MatID.carPaint, metallic: 0.18, roughness: 0.18)
        }
        // Solid side cheek closure panels beneath the scuttle shoulders
        for side in [Float(-1), Float(1)] {
            paintB.quad(
                SIMD3(side * 0.320, 0.560, 0.40), SIMD3(side * 0.320, 0.548, 0.74),
                SIMD3(side * 0.345, 0.350, 0.74), SIMD3(side * 0.345, 0.350, 0.40),
                col: brg, mat: MatID.carPaint, metallic: 0.18, roughness: 0.18
            )
        }

        // 2. Authentic flared period racing stripe matching AppIcon.png:
        //    - Rear engine deck stripe
        //    - Parallel-sided centre nose stripe sweeping straight down the top of the nose,
        //      then smoothly bell-flaring in a single continuous curve around a thick rolled oval yellow collar!
        //    - White number roundel stays cleanly flush on the nose behind the flare.
        let stripeB = MeshBuilder()
        func addStripe(_ pts: [(Float, Float, Float)]) {
            for i in 0..<(pts.count - 1) {
                let (z0, hw0, y0) = pts[i], (z1, hw1, y1) = pts[i + 1]
                stripeB.quad(
                    SIMD3(-hw0, y0, z0), SIMD3(-hw1, y1, z1),
                    SIMD3(hw1, y1, z1), SIMD3(hw0, y0, z0),
                    col: yellow, mat: MatID.carPaint, metallic: 0.03, roughness: 0.16
                )
            }
        }
        addStripe([(-1.60, 0.070, 0.592), (-1.18, 0.078, 0.628), (-0.68, 0.080, 0.648), (-0.40, 0.076, 0.640)])

        // Sample the outward-facing nose shell continuously by world z (rings 5..10 only — NEVER the inward lip!).
        func sampleNoseRing(z: Float, angOffset: Float) -> (SIMD3<Float>, SIMD3<Float>) {
            // Find enclosing section pair within 5...10
            var rIdx = 5
            while rIdx < 9 && z > sections[rIdx + 1].z { rIdx += 1 }
            let z0 = sections[rIdx].z, z1 = sections[rIdx + 1].z
            let vt = max(0, min(1, (z - z0) / max(0.0001, z1 - z0)))

            let rawAng = (.pi * 0.5 + angOffset).truncatingRemainder(dividingBy: 2.0 * .pi)
            let normAng = rawAng < 0 ? rawAng + 2.0 * .pi : rawAng
            let fIdx = normAng / (2.0 * .pi) * Float(ringN)
            let k0 = Int(floor(fIdx)) % ringN
            let k1 = (k0 + 1) % ringN
            let t = fIdx - floor(fIdx)

            let pA = rings[rIdx][k0].0 + (rings[rIdx][k1].0 - rings[rIdx][k0].0) * t
            let pB = rings[rIdx + 1][k0].0 + (rings[rIdx + 1][k1].0 - rings[rIdx + 1][k0].0) * t
            let nA = simd_normalize(rings[rIdx][k0].1 + (rings[rIdx][k1].1 - rings[rIdx][k0].1) * t)
            let nB = simd_normalize(rings[rIdx + 1][k0].1 + (rings[rIdx + 1][k1].1 - rings[rIdx + 1][k0].1) * t)
            let pos = pA + (pB - pA) * vt
            let nrm = simd_normalize(nA + (nB - nA) * vt)
            return (pos + nrm * 0.007, nrm)
        }
        func noseRX(z: Float) -> Float {
            var rIdx = 5
            while rIdx < 9 && z > sections[rIdx + 1].z { rIdx += 1 }
            let z0 = sections[rIdx].z, z1 = sections[rIdx + 1].z
            let vt = max(0, min(1, (z - z0) / max(0.0001, z1 - z0)))
            return sections[rIdx].rx + (sections[rIdx + 1].rx - sections[rIdx].rx) * vt
        }
        // Single continuous smooth half-angle function matching AppIcon.png:
        // straight parallel centre band (hw = 0.078 m) from z = 0.90 to z = 1.62,
        // then one smooth concave bell flare (t^2.3) wrapping fully around the front mouth at z = 1.995!
        func noseStripeHalfAngle(z: Float) -> Float {
            let baseHW: Float = 0.078
            let baseHA = asin(min(0.95, baseHW / max(0.10, noseRX(z: z))))
            let flareStart: Float = 1.60
            let flareEnd: Float = 1.985
            if z <= flareStart { return baseHA }
            let u = max(0, min(1, (z - flareStart) / (flareEnd - flareStart)))
            let curve = powf(u, 2.35)
            return baseHA + (.pi - baseHA) * curve
        }
        let zStart: Float = 0.90
        let zEnd: Float = 1.992
        let zSteps = 34
        let uSegs = 44
        for zi in 0..<zSteps {
            let z0 = zStart + (zEnd - zStart) * Float(zi) / Float(zSteps)
            let z1 = zStart + (zEnd - zStart) * Float(zi + 1) / Float(zSteps)
            let ha0 = noseStripeHalfAngle(z: z0)
            let ha1 = noseStripeHalfAngle(z: z1)
            for s in 0..<uSegs {
                let u0 = -1.0 + 2.0 * Float(s) / Float(uSegs)
                let u1 = -1.0 + 2.0 * Float(s + 1) / Float(uSegs)
                let q00 = sampleNoseRing(z: z0, angOffset: u0 * ha0)
                let q01 = sampleNoseRing(z: z0, angOffset: u1 * ha0)
                let q10 = sampleNoseRing(z: z1, angOffset: u0 * ha1)
                let q11 = sampleNoseRing(z: z1, angOffset: u1 * ha1)
                stripeB.tri(q00.0, q11.0, q01.0, n0: q00.1, n1: q11.1, n2: q01.1, col: yellow, mat: MatID.carPaint, metallic: 0.03, roughness: 0.16)
                stripeB.tri(q00.0, q10.0, q11.0, n0: q00.1, n1: q10.1, n2: q11.1, col: yellow, mat: MatID.carPaint, metallic: 0.03, roughness: 0.16)
            }
        }
        // Smooth thick rolled yellow oval intake collar framing the radiator mouth cleanly (pure outward normals, zero seam!)
        let lipMajSegs = 48, lipMinSegs = 14
        let lipRX: Float = 0.149, lipRY: Float = 0.079, lipYC: Float = 0.264, lipZ: Float = 1.988, lipTube: Float = 0.022
        for j in 0..<lipMajSegs {
            let a0 = Float(j) / Float(lipMajSegs) * 2 * .pi
            let a1 = Float(j + 1) / Float(lipMajSegs) * 2 * .pi
            for m in 0..<lipMinSegs {
                let b0 = Float(m) / Float(lipMinSegs) * 2 * .pi
                let b1 = Float(m + 1) / Float(lipMinSegs) * 2 * .pi
                func lipPt(_ a: Float, _ b: Float) -> (SIMD3<Float>, SIMD3<Float>) {
                    let ca = cos(a), sa = sin(a), cb = cos(b), sb = sin(b)
                    let px = ca * (lipRX + lipTube * cb)
                    let py = lipYC + sa * (lipRY + lipTube * cb)
                    let pz = lipZ + lipTube * sb * 1.15
                    let n = simd_normalize(SIMD3<Float>(ca * cb, sa * cb, sb))
                    return (SIMD3(px, py, pz), n)
                }
                let q0 = lipPt(a0, b0), q1 = lipPt(a1, b0), q2 = lipPt(a1, b1), q3 = lipPt(a0, b1)
                stripeB.tri(q0.0, q2.0, q1.0, n0: q0.1, n1: q2.1, n2: q1.1, col: yellow, mat: MatID.carPaint, metallic: 0.03, roughness: 0.16)
                stripeB.tri(q0.0, q3.0, q2.0, n0: q0.1, n1: q3.1, n2: q2.1, col: yellow, mat: MatID.carPaint, metallic: 0.03, roughness: 0.16)
            }
        }
        // Bridge strip across the sealed forward cowl deck right behind z = 0.90 (matches hw = 0.078 seamlessly!)
        addStripe([
            (0.49, 0.076, 0.585),
            (0.72, 0.078, 0.558),
            (0.92, 0.079, 0.533),
        ])

        // 3. Mechanical details (wishbones, exhausts, V8 cam covers, 8 brass trumpets, roll hoop, mirrors, radiator, roundel)
        let detB = MeshBuilder()
        // Recessed dark flat radiator core inside the hollow oval yellow intake collar
        let throatCol = SIMD4<Float>(0.012, 0.014, 0.016, 1)
        detB.ellipsoid(center: SIMD3(0, 0.264, 1.968), radii: SIMD3(0.142, 0.072, 0.018), stacks: 6, slices: 24, col: throatCol, mat: MatID.tyre, roughness: 0.96)
        detB.ellipsoid(center: SIMD3(0, 0.262, 1.90), radii: SIMD3(0.142, 0.068, 0.030), stacks: 6, slices: 16, col: dark, mat: MatID.metal, metallic: 0.25, roughness: 0.85)
        // Dark cockpit interior floor & brushed-alloy inner monocoque side walls
        detB.box(center: SIMD3(0, 0.36, 0.10), half: SIMD3(0.24, 0.08, 0.36), col: dark, mat: MatID.tyre, roughness: 0.9)
        let innerWall = SIMD4<Float>(0.24, 0.25, 0.27, 1)
        for side in [Float(-1), Float(1)] {
            detB.box(center: SIMD3(side * 0.268, 0.48, 0.08), half: SIMD3(0.012, 0.095, 0.40), col: innerWall, mat: MatID.metal, metallic: 0.45, roughness: 0.55)
            // Small chrome rivets along the inner monocoque tub wall
            for rz in stride(from: Float(-0.22), through: Float(0.38), by: 0.15) {
                detB.ellipsoid(center: SIMD3(side * 0.255, 0.558, rz), radii: SIMD3(0.005, 0.005, 0.005), stacks: 4, slices: 6, col: chrome, mat: MatID.metal, metallic: 0.96, roughness: 0.15)
            }
        }
        // Number roundel seated cleanly flush on nose slope (just behind the yellow tip like the #6 / #2 reference cars)
        detB.ellipsoid(center: SIMD3(0, 0.448, 1.50), radii: SIMD3(0.135, 0.015, 0.175), stacks: 6, slices: 20, col: white, mat: MatID.carPaint, roughness: 0.28)
        // Exposed front & rear tubular chrome double wishbones
        for side in [Float(-1), Float(1)] {
            // Front
            detB.tube(from: SIMD3(side*0.24, 0.38, 1.28), to: SIMD3(side*0.65, 0.38, 1.18), r0: 0.015, segs: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.10)
            detB.tube(from: SIMD3(side*0.24, 0.38, 0.98), to: SIMD3(side*0.65, 0.38, 1.18), r0: 0.015, segs: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.10)
            detB.tube(from: SIMD3(side*0.22, 0.20, 1.30), to: SIMD3(side*0.65, 0.19, 1.18), r0: 0.017, segs: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.10)
            detB.tube(from: SIMD3(side*0.22, 0.20, 0.94), to: SIMD3(side*0.65, 0.19, 1.18), r0: 0.017, segs: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.10)
            // Rear
            detB.tube(from: SIMD3(side*0.24, 0.41, -0.94), to: SIMD3(side*0.68, 0.42, -1.13), r0: 0.017, segs: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.10)
            detB.tube(from: SIMD3(side*0.22, 0.41, -1.32), to: SIMD3(side*0.68, 0.42, -1.13), r0: 0.017, segs: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.10)
            detB.tube(from: SIMD3(side*0.20, 0.21, -0.90), to: SIMD3(side*0.68, 0.20, -1.13), r0: 0.018, segs: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.10)
            detB.tube(from: SIMD3(side*0.20, 0.21, -1.36), to: SIMD3(side*0.68, 0.20, -1.13), r0: 0.018, segs: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.10)
            detB.tube(from: SIMD3(side*0.18, 0.31, -1.13), to: SIMD3(side*0.68, 0.315, -1.13), r0: 0.022, segs: 8, col: dark, mat: MatID.metal, metallic: 0.7, roughness: 0.4)

            // V8 cam covers (tucked cleanly beneath the green engine deck) + 4 brass intake trumpets per bank
            detB.box(center: SIMD3(side*0.145, 0.515, -0.82), half: SIMD3(0.058, 0.036, 0.25), col: alloy, mat: MatID.metal, metallic: 0.9, roughness: 0.22)
            for j in 0..<4 {
                let zt = -0.63 - Float(j) * 0.12
                detB.tube(from: SIMD3(side*0.10, 0.58, zt), to: SIMD3(side*0.10, 0.72, zt), r0: 0.018, r1: 0.028, segs: 10, col: brass, mat: MatID.metal, metallic: 0.94, roughness: 0.20)
            }
            // Sweeping bundle-of-snakes exhaust pipes
            detB.tube(from: SIMD3(side*0.19, 0.46, -0.95), to: SIMD3(side*0.22, 0.54, -1.55), r0: 0.028, segs: 10, col: exhaust, mat: MatID.metal, metallic: 0.90, roughness: 0.26)
            detB.tube(from: SIMD3(side*0.22, 0.54, -1.55), to: SIMD3(side*0.19, 0.56, -1.96), r0: 0.032, segs: 10, col: exhaust, mat: MatID.metal, metallic: 0.90, roughness: 0.26)
            detB.tube(from: SIMD3(side*0.17, 0.38, -0.95), to: SIMD3(side*0.19, 0.46, -1.55), r0: 0.025, segs: 10, col: exhaust, mat: MatID.metal, metallic: 0.90, roughness: 0.26)

            // Authentic 1965 spun-chrome Raydyot bullet wing mirrors firmly bolted onto the BRG coamings!
            // Both housing, bezel lip, AND recessed glass disc share one driver-facing toe-in angle!
            let baseP = SIMD3<Float>(side * 0.296, 0.562, 0.495)
            let podP  = SIMD3<Float>(side * 0.356, 0.648, 0.488)
            let toeYaw: Float = -side * 0.24 // angle mirror face gently INWARD toward the driver's eyes!
            let rotM = M4.rotYaw(toeYaw)
            func mp(_ lx: Float, _ ly: Float, _ lz: Float) -> SIMD3<Float> {
                let v = rotM * SIMD4<Float>(lx, ly, lz, 0)
                return podP + SIMD3(v.x, v.y, v.z)
            }
            func mn(_ lx: Float, _ ly: Float, _ lz: Float) -> SIMD3<Float> {
                let v = rotM * SIMD4<Float>(lx, ly, lz, 0)
                return simd_normalize(SIMD3(v.x, v.y, v.z))
            }
            // Bolted alloy mounting flange seated deeply into the green tub shoulder
            detB.tube(from: baseP + SIMD3(0, -0.028, 0), to: baseP + SIMD3(0, 0.012, 0), r0: 0.030, r1: 0.020, segs: 16, col: alloy, mat: MatID.metal, metallic: 0.94, roughness: 0.22)
            for rb in [Float(-0.014), Float(0.014)] {
                detB.ellipsoid(center: baseP + SIMD3(0, 0.013, rb), radii: SIMD3(0.0042, 0.0042, 0.0042), stacks: 4, slices: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.12)
            }
            // Tapered chrome stalk rising cleanly into the underside of the bullet housing
            detB.tube(from: baseP + SIMD3(0, 0.006, 0), to: mp(0, -0.032, 0.032), r0: 0.011, r1: 0.0085, segs: 12, col: chrome, mat: MatID.metal, metallic: 1.0, roughness: 0.08)

            // High-poly spun-chrome streamlined bullet shell (mouth at local z = 0, sleek nose tip at z = +0.106)
            let bProfile: [(z: Float, r: Float)] = [
                (0.000, 0.0430),
                (0.006, 0.0452),
                (0.018, 0.0462),
                (0.036, 0.0445),
                (0.056, 0.0392),
                (0.076, 0.0305),
                (0.092, 0.0195),
                (0.102, 0.0090),
                (0.106, 0.0005),
            ]
            let radSegs = 32
            // Compute smooth per-ring axial slopes so the spun-chrome bullet cone has ZERO banding!
            var ringSlopes = [Float](repeating: 0, count: bProfile.count)
            for k in 0..<bProfile.count {
                let prev = bProfile[max(0, k - 1)]
                let next = bProfile[min(bProfile.count - 1, k + 1)]
                let dz = max(0.001, next.z - prev.z)
                ringSlopes[k] = (prev.r - next.r) / dz
            }
            for k in 0..<(bProfile.count - 1) {
                let p0 = bProfile[k], p1 = bProfile[k + 1]
                let s0z = ringSlopes[k], s1z = ringSlopes[k + 1]
                for j in 0..<radSegs {
                    let a0 = Float(j) / Float(radSegs) * 2 * .pi
                    let a1 = Float(j + 1) / Float(radSegs) * 2 * .pi
                    let c0 = cos(a0), s0 = sin(a0), c1 = cos(a1), s1 = sin(a1)
                    let v00 = mp(c0 * p0.r, s0 * p0.r, p0.z)
                    let v01 = mp(c1 * p0.r, s1 * p0.r, p0.z)
                    let v10 = mp(c0 * p1.r, s0 * p1.r, p1.z)
                    let v11 = mp(c1 * p1.r, s1 * p1.r, p1.z)
                    let n00 = mn(c0, s0, s0z), n01 = mn(c1, s1, s0z)
                    let n10 = mn(c0, s0, s1z), n11 = mn(c1, s1, s1z)
                    detB.tri(v00, v10, v11, n0: n00, n1: n10, n2: n11, col: chrome, mat: MatID.metal, metallic: 1.0, roughness: 0.07)
                    detB.tri(v00, v11, v01, n0: n00, n1: n11, n2: n01, col: chrome, mat: MatID.metal, metallic: 1.0, roughness: 0.07)
                }
            }
            // Crisp rolled chrome front bezel lip framing the recessed glass edge with zero gap!
            let lipR: Float = 0.0418, lipTube: Float = 0.0038
            let minorSegs = 12
            for j in 0..<radSegs {
                let a0 = Float(j) / Float(radSegs) * 2 * .pi
                let a1 = Float(j + 1) / Float(radSegs) * 2 * .pi
                for m in 0..<minorSegs {
                    let b0 = Float(m) / Float(minorSegs) * 2 * .pi
                    let b1 = Float(m + 1) / Float(minorSegs) * 2 * .pi
                    func lp(_ a: Float, _ b: Float) -> (SIMD3<Float>, SIMD3<Float>) {
                        let rr = lipR + lipTube * cos(b)
                        return (mp(cos(a) * rr, sin(a) * rr, lipTube * sin(b) - 0.001),
                                mn(cos(a) * cos(b), sin(a) * cos(b), sin(b)))
                    }
                    let q0 = lp(a0, b0), q1 = lp(a1, b0), q2 = lp(a1, b1), q3 = lp(a0, b1)
                    detB.tri(q0.0, q1.0, q2.0, n0: q0.1, n1: q1.1, n2: q2.1, col: chrome, mat: MatID.metal, metallic: 1.0, roughness: 0.06)
                    detB.tri(q0.0, q2.0, q3.0, n0: q0.1, n1: q2.1, n2: q3.1, col: chrome, mat: MatID.metal, metallic: 1.0, roughness: 0.06)
                }
            }
            // Subtle dark rubber gasket ring recessed tightly inside the chrome bezel lip
            for j in 0..<radSegs {
                let a0 = Float(j) / Float(radSegs) * 2 * .pi
                let a1 = Float(j + 1) / Float(radSegs) * 2 * .pi
                let rIn: Float = 0.0384, rOut: Float = 0.0410
                let zG: Float = 0.0005
                let nG = mn(0, 0, -1)
                let p0 = mp(cos(a0) * rIn, sin(a0) * rIn, zG)
                let p1 = mp(cos(a1) * rIn, sin(a1) * rIn, zG)
                let p2 = mp(cos(a1) * rOut, sin(a1) * rOut, zG)
                let p3 = mp(cos(a0) * rOut, sin(a0) * rOut, zG)
                detB.tri(p0, p2, p1, n0: nG, n1: nG, n2: nG, col: dark, mat: MatID.tyre, roughness: 0.85)
                detB.tri(p0, p3, p2, n0: nG, n1: nG, n2: nG, col: dark, mat: MatID.tyre, roughness: 0.85)
            }
        }
        // Build dedicated left & right flat circular mirror lenses seated FLUSH INSIDE each rotated bezel lip
        func makeMirrorDisc(side: Float) -> GPUMesh {
            let mb = MeshBuilder()
            let podP = SIMD3<Float>(side * 0.356, 0.648, 0.488)
            let toeYaw: Float = -side * 0.24
            let rotM = M4.rotYaw(toeYaw)
            func mp(_ lx: Float, _ ly: Float, _ lz: Float) -> SIMD3<Float> {
                let v = rotM * SIMD4<Float>(lx, ly, lz, 0)
                return podP + SIMD3(v.x, v.y, v.z)
            }
            let r: Float = 0.0389 // fits tightly under dark gasket & chrome bezel lip!
            let zGlass: Float = 0.0012
            let segs = 32
            let nV = rotM * SIMD4<Float>(0, 0, -1, 0)
            let n = simd_normalize(SIMD3<Float>(nV.x, nV.y, nV.z))
            let c = mp(0, 0, zGlass)
            let uvC = SIMD2<Float>(0.5, 0.5)
            for i in 0..<segs {
                let a0 = Float(i) / Float(segs) * 2 * .pi
                let a1 = Float(i + 1) / Float(segs) * 2 * .pi
                let x0 = cos(a0) * r, y0 = sin(a0) * r
                let x1 = cos(a1) * r, y1 = sin(a1) * r
                let p0 = mp(x0, y0, zGlass)
                let p1 = mp(x1, y1, zGlass)
                // Flipped U so driver's right (+X) shows right side of rear-view camera (-camRight -> u=0)
                let uv0 = SIMD2<Float>(0.5 - 0.5 * (x0 / r), 0.5 - 0.5 * (y0 / r))
                let uv1 = SIMD2<Float>(0.5 - 0.5 * (x1 / r), 0.5 - 0.5 * (y1 / r))
                mb.tri(c, p1, p0, n0: n, n1: n, n2: n, col: SIMD4(1, 1, 1, 1), mat: MatID.metal, uv0: uvC, uv1: uv1, uv2: uv0)
            }
            return mb.build(device: device)!
        }
        // ZF gearbox
        detB.tube(from: SIMD3(0, 0.30, -1.24), to: SIMD3(0, 0.30, -1.72), r0: 0.125, r1: 0.105, segs: 14, col: alloy, mat: MatID.metal, metallic: 0.85, roughness: 0.30)
        // Smooth chrome roll hoop (top arc)
        detB.torusZ(center: SIMD3(0, 0.58, -0.34), majorR: 0.21, minorR: 0.019, majorSegs: 20, minorSegs: 10, arcStart: 0, arcEnd: .pi, scale: SIMD3(0.92, 1.22, 1.0), col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.09)
        detB.tube(from: SIMD3(0, 0.835, -0.34), to: SIMD3(0, 0.56, -0.78), r0: 0.015, segs: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.09)

        // 3b. Sleek swept-back wrap-around 1965 Perspex windscreen flush on the sealed cowl
        // (lower rake, smoothly tapers down to the cockpit side coamings beside the mirrors!)
        let glassB = MeshBuilder()
        let wsSegs = 28
        func wsBottom(_ t: Float) -> SIMD3<Float> {
            let x = sin(t * 1.24) * 0.322
            let z = 0.562 - 0.195 * (t * t)
            let y = 0.582 - 0.024 * (t * t)
            return SIMD3(x, y, z)
        }
        func wsTop(_ t: Float) -> SIMD3<Float> {
            let b = wsBottom(t)
            let fade = max(0.0, 1.0 - t * t) // full height at front, sleekly tapers down to coaming sides!
            return SIMD3(b.x * 0.96, b.y + 0.016 + 0.102 * fade, b.z - 0.095 * (0.40 + 0.60 * fade))
        }
        let perspexTint = SIMD4<Float>(0.76, 0.88, 0.94, 0.20)
        for i in 0..<wsSegs {
            let t0 = -1.0 + 2.0 * Float(i) / Float(wsSegs)
            let t1 = -1.0 + 2.0 * Float(i + 1) / Float(wsSegs)
            let u0 = Float(i) / Float(wsSegs), u1 = Float(i + 1) / Float(wsSegs)
            let b0 = wsBottom(t0), b1 = wsBottom(t1)
            let p0 = wsTop(t0), p1 = wsTop(t1)
            // Translucent Perspex pane with UVs so upper-edge refraction sheen renders cleanly
            glassB.quad(b0, p0, p1, b1, col: perspexTint, mat: MatID.perspex,
                        uva: SIMD2(u0, 0), uvb: SIMD2(u0, 1), uvc: SIMD2(u1, 1), uvd: SIMD2(u1, 0),
                        metallic: 0.05, roughness: 0.06)
            // Riveted brushed-alloy base strip seated flush into the BRG scuttle
            detB.tube(from: b0 + SIMD3(0, 0.002, 0), to: b1 + SIMD3(0, 0.002, 0), r0: 0.009, segs: 8, col: alloy, mat: MatID.metal, metallic: 0.92, roughness: 0.24)
            // Very fine polished top edge bead attached seamlessly along the top of the Perspex glass
            detB.tube(from: p0, to: p1, r0: 0.0036, segs: 6, col: SIMD4(0.86, 0.92, 0.96, 1), mat: MatID.metal, metallic: 0.95, roughness: 0.12)
            // Chrome mounting rivets every 3rd segment
            if i % 3 == 1 {
                detB.ellipsoid(center: b0 + SIMD3(0, 0.010, 0.003), radii: SIMD3(0.0045, 0.0045, 0.0045), stacks: 4, slices: 6, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.12)
            }
        }

        // 4. Driver (hidden in player cockpit view!)
        let drvB = MeshBuilder()
        drvB.ellipsoid(center: SIMD3(0, 0.53, -0.04), radii: SIMD3(0.20, 0.13, 0.14), stacks: 8, slices: 12, col: SIMD4(0.14, 0.24, 0.38, 1), mat: MatID.tyre, roughness: 0.85)
        drvB.ellipsoid(center: SIMD3(0, 0.72, -0.07), radii: SIMD3(0.125, 0.135, 0.13), stacks: 10, slices: 14, col: white, mat: MatID.carPaint, roughness: 0.16)
        drvB.torusZ(center: SIMD3(0, 0.74, 0.01), majorR: 0.105, minorR: 0.022, majorSegs: 18, minorSegs: 8, col: dark, mat: MatID.tyre, roughness: 0.45)

        // 5. Wheels (centered at origin so they spin around X & steer around Y cleanly!)
        func makeWheel(radius: Float, width: Float) -> GPUMesh {
            let wb = MeshBuilder()
            let hw = width * 0.5
            // Tyre barrel + chamfered shoulders
            wb.tube(from: SIMD3(-hw, 0, 0), to: SIMD3(hw, 0, 0), r0: radius, r1: radius, segs: 28, col: tyreCol, mat: MatID.tyre, roughness: 0.82)
            // Dished alloy rim faces & knock-off spinners on both sides
            for side in [Float(-1), Float(1)] {
                wb.tube(from: SIMD3(side*(hw - 0.01), 0, 0), to: SIMD3(side*(hw + 0.008), 0, 0), r0: radius * 0.56, r1: radius * 0.54, segs: 22, col: alloy, mat: MatID.metal, metallic: 0.90, roughness: 0.24)
                // 6 dark cooling slots around wheel face for clear spinning motion!
                for k in 0..<6 {
                    let a = Float(k) / 6.0 * 2 * .pi
                    wb.ellipsoid(center: SIMD3(side*(hw + 0.008), sin(a)*radius*0.36, cos(a)*radius*0.36), radii: SIMD3(0.012, radius*0.09, radius*0.09), stacks: 4, slices: 8, col: dark, mat: MatID.metal, metallic: 0.3, roughness: 0.65)
                }
                wb.tube(from: SIMD3(side*(hw + 0.006), 0, 0), to: SIMD3(side*(hw + 0.055), 0, 0), r0: 0.044, r1: 0.018, segs: 8, col: chrome, mat: MatID.metal, metallic: 0.98, roughness: 0.10)
            }
            return wb.build(device: device)!
        }

        // 6. Authentic Lotus 33 3-spoke oxblood leather-wrapped & flat brushed-alloy steering wheel
        let swB = MeshBuilder()
        let oxbloodLeather = SIMD4<Float>(0.42, 0.115, 0.085, 1)
        swB.torusZ(center: .zero, majorR: 0.145, minorR: 0.0108, majorSegs: 44, minorSegs: 14, col: oxbloodLeather, mat: MatID.metal, metallic: 0.06, roughness: 0.42)
        // 3 wide flat brushed-alloy tapered spokes (just like the Lotus 33 R10 & Lotus 25!)
        for ang in [Float(0.08), Float(.pi - 0.08), Float(-.pi * 0.5)] {
            let dir = SIMD3<Float>(cos(ang), sin(ang), 0)
            let perp = SIMD3<Float>(-sin(ang), cos(ang), 0)
            let rIn: Float = 0.026, rOut: Float = 0.141
            let hwIn: Float = 0.022, hwOut: Float = 0.011
            let zf: Float = -0.006, zb: Float = 0.002
            let a0 = dir * rIn + perp * hwIn, a1 = dir * rIn - perp * hwIn
            let b0 = dir * rOut + perp * hwOut, b1 = dir * rOut - perp * hwOut
            swB.quad(a0 + SIMD3(0,0,zf), b0 + SIMD3(0,0,zf), b1 + SIMD3(0,0,zf), a1 + SIMD3(0,0,zf), col: alloy, mat: MatID.metal, metallic: 0.90, roughness: 0.24)
            swB.quad(a1 + SIMD3(0,0,zb), b1 + SIMD3(0,0,zb), b0 + SIMD3(0,0,zb), a0 + SIMD3(0,0,zb), col: alloy, mat: MatID.metal, metallic: 0.90, roughness: 0.24)
            swB.quad(a0 + SIMD3(0,0,zb), b0 + SIMD3(0,0,zb), b0 + SIMD3(0,0,zf), a0 + SIMD3(0,0,zf), col: alloy, mat: MatID.metal, metallic: 0.90, roughness: 0.24)
            swB.quad(a1 + SIMD3(0,0,zf), b1 + SIMD3(0,0,zf), b1 + SIMD3(0,0,zb), a1 + SIMD3(0,0,zb), col: alloy, mat: MatID.metal, metallic: 0.90, roughness: 0.24)
        }
        swB.tube(from: SIMD3(0, 0, -0.016), to: SIMD3(0, 0, 0.022), r0: 0.036, r1: 0.032, segs: 20, col: alloy, mat: MatID.metal, metallic: 0.92, roughness: 0.22)
        // Yellow & green period centre horn boss badge
        swB.tube(from: SIMD3(0, 0, -0.020), to: SIMD3(0, 0, -0.015), r0: 0.023, r1: 0.023, segs: 18, col: yellow, mat: MatID.carPaint, metallic: 0.1, roughness: 0.22)
        swB.tube(from: SIMD3(0, 0, -0.022), to: SIMD3(0, 0, -0.019), r0: 0.011, r1: 0.011, segs: 16, col: brg, mat: MatID.carPaint, metallic: 0.1, roughness: 0.24)

        // Soft grounded AO contact shadow quads sitting flush on tarmac (y = 0.015) beneath body & all 4 tyres
        let aoB = MeshBuilder()
        func addAOQuad(cx: Float, cz: Float, hx: Float, hz: Float, alpha: Float) {
            let y: Float = 0.015
            let c = SIMD4<Float>(0, 0, 0, alpha)
            aoB.quad(SIMD3(cx - hx, y, cz - hz), SIMD3(cx - hx, y, cz + hz),
                     SIMD3(cx + hx, y, cz + hz), SIMD3(cx + hx, y, cz - hz),
                     col: c, mat: 12,
                     uva: SIMD2(0, 0), uvb: SIMD2(0, 1), uvc: SIMD2(1, 1), uvd: SIMD2(1, 0))
        }
        addAOQuad(cx: 0, cz: 0.05, hx: 0.56, hz: 2.15, alpha: 0.56)
        addAOQuad(cx: -0.68, cz:  1.18, hx: 0.22, hz: 0.36, alpha: 0.72)
        addAOQuad(cx:  0.68, cz:  1.18, hx: 0.22, hz: 0.36, alpha: 0.72)
        addAOQuad(cx: -0.70, cz: -1.13, hx: 0.26, hz: 0.40, alpha: 0.74)
        addAOQuad(cx:  0.70, cz: -1.13, hx: 0.26, hz: 0.40, alpha: 0.74)

        return Lotus33Meshes(
            bodyPaint: paintB.build(device: device)!,
            bodyDetails: detB.build(device: device)!,
            stripe: stripeB.build(device: device)!,
            driver: drvB.build(device: device)!,
            wheelFront: makeWheel(radius: 0.29, width: 0.165),
            wheelRear: makeWheel(radius: 0.315, width: 0.215),
            steeringWheel: swB.build(device: device)!,
            windscreen: glassB.build(device: device)!,
            mirrorGlassLeft: makeMirrorDisc(side: -1),
            mirrorGlassRight: makeMirrorDisc(side: 1),
            contactShadow: aoB.build(device: device)!
        )
    }
}

// MARK: - Full 3D Circuit, Scenery & Racing Line Meshes

struct Track3DMeshes {
    let roadAndTerrain: GPUMesh
    let propsAndTrees: GPUMesh
    let gantryFrame: GPUMesh
    let gantryLamps: [SIMD3<Float>] // 5 world lamp centres
    let racingLineConservative: GPUMesh?
    let racingLineOptimised: GPUMesh?

    static func build(device: MTLDevice, track: TrackData, racingLine: RacingLine, theme: CircuitVisualTheme) -> Track3DMeshes {
        let rb = MeshBuilder()
        let n = track.count
        let hw = Float(track.halfWidth)
        let kw = Float(track.kerbWidthMetres)
        let roadCol = theme.roadCol
        let grassCol = theme.grassCol
        let vergeCol = theme.vergeCol
        let curbRed = theme.kerbA
        let curbWhite = theme.kerbB
        // Compact flat trackside apron (just beyond the solid catch fence & tree line) so elevated ridges
        // NEVER cantilever horizontally across lower valleys as floating shelves!
        let apronWidth: Float = hw + Float(TrackData.fenceRunOff) + 3.0

        rb.reserve(n * 42)
        for i in 0..<n {
            let i1 = (i + 1) % n
            let p0 = track.points[i], p1 = track.points[i1]
            let c0 = SIMD3<Float>(Float(p0.x), Float(p0.y), Float(p0.z))
            let c1 = SIMD3<Float>(Float(p1.x), Float(p1.y), Float(p1.z))
            let r0 = SIMD3<Float>(Float(p0.rx), 0, Float(p0.rz))
            let r1 = SIMD3<Float>(Float(p1.rx), 0, Float(p1.rz))
            let s0 = Float(p0.s), s1 = Float(i == n - 1 ? track.lengthMetres : p1.s)
            let isStart = (i == 0 || i == 1)

            // Tarmac quad (or checkered start line!) — winding (c0-r0, c1-r1, c1+r1, c0+r0) ensures UP normal +Y!
            if isStart {
                let tiles = 12
                for t in 0..<tiles {
                    let u0 = -1.0 + 2.0 * Float(t) / Float(tiles)
                    let u1 = -1.0 + 2.0 * Float(t + 1) / Float(tiles)
                    let cc = (t + i) % 2 == 0 ? SIMD4<Float>(0.92, 0.92, 0.90, 1) : SIMD4<Float>(0.08, 0.08, 0.09, 1)
                    rb.quad(c0 + r0 * (hw * u0), c1 + r1 * (hw * u0), c1 + r1 * (hw * u1), c0 + r0 * (hw * u1),
                            col: cc, mat: MatID.bale, roughness: 0.65)
                }
            } else {
                // Subdivide road across width (6 strips) so curved corners never shear UVs diagonally!
                let strips = 6
                for k in 0..<strips {
                    let u0 = -1.0 + 2.0 * Float(k) / Float(strips)
                    let u1 = -1.0 + 2.0 * Float(k + 1) / Float(strips)
                    rb.quad(
                        c0 + r0 * (hw * u0), c1 + r1 * (hw * u0),
                        c1 + r1 * (hw * u1), c0 + r0 * (hw * u1),
                        col: roadCol, mat: MatID.tarmac,
                        uva: SIMD2(u0, s0), uvb: SIMD2(u0, s1), uvc: SIMD2(u1, s1), uvd: SIMD2(u1, s0),
                        roughness: 0.72
                    )
                }
            }

            // Kerbs (red/cream alternating strips raised slightly, +Y normal)
            let curbC = (i / 2) % 2 == 0 ? curbRed : curbWhite
            if p0.kerbLeft {
                rb.quad(c0 - r0 * (hw + 0.05) + SIMD3(0, 0.04, 0), c1 - r1 * (hw + 0.05) + SIMD3(0, 0.04, 0),
                        c1 - r1 * (hw - kw) + SIMD3(0, 0.02, 0), c0 - r0 * (hw - kw) + SIMD3(0, 0.02, 0),
                        col: curbC, mat: MatID.bale, roughness: 0.68)
            }
            if p0.kerbRight {
                rb.quad(c0 + r0 * (hw - kw) + SIMD3(0, 0.02, 0), c1 + r1 * (hw - kw) + SIMD3(0, 0.02, 0),
                        c1 + r1 * (hw + 0.05) + SIMD3(0, 0.04, 0), c0 + r0 * (hw + 0.05) + SIMD3(0, 0.04, 0),
                        col: curbC, mat: MatID.bale, roughness: 0.68)
            }

            // Sandy dirt verge strip (1.6 m either side, +Y normal)
            let vw: Float = 1.6
            rb.quad(c0 - r0 * (hw + vw), c1 - r1 * (hw + vw), c1 - r1 * hw, c0 - r0 * hw, col: vergeCol, mat: MatID.grass, roughness: 0.92)
            rb.quad(c0 + r0 * hw, c1 + r1 * hw, c1 + r1 * (hw + vw), c0 + r0 * (hw + vw), col: vergeCol, mat: MatID.grass, roughness: 0.92)

            // Trackside grass apron out past the solid catch fence, then a grounded sloped turf embankment
            // tucked seamlessly into the continuous rolling hillside heightfield below.
            let outerDrop = SIMD3<Float>(0, -0.25, 0)
            let bankDrop = SIMD3<Float>(0, -6.5, 0)
            let bankOut = apronWidth + 9.0
            let lApron0 = c0 - r0 * apronWidth + outerDrop
            let lApron1 = c1 - r1 * apronWidth + outerDrop
            let rApron0 = c0 + r0 * apronWidth + outerDrop
            let rApron1 = c1 + r1 * apronWidth + outerDrop
            rb.quad(lApron0, lApron1, c1 - r1 * (hw + vw), c0 - r0 * (hw + vw), col: grassCol, mat: MatID.grass, roughness: 0.92)
            rb.quad(c0 + r0 * (hw + vw), c1 + r1 * (hw + vw), rApron1, rApron0, col: grassCol, mat: MatID.grass, roughness: 0.92)
            let bankCol = theme.bankCol
            rb.quad(c0 - r0 * bankOut + bankDrop, c1 - r1 * bankOut + bankDrop, lApron1, lApron0, col: bankCol, mat: MatID.grass, roughness: 0.95)
            rb.quad(rApron0, rApron1, c1 + r1 * bankOut + bankDrop, c0 + r0 * bankOut + bankDrop, col: bankCol, mat: MatID.grass, roughness: 0.95)
        }

        // Continuous rolling countryside heightfield spanning the whole circuit valley & hills.
        // Smooth inverse-distance blend of track elevations guarantees NO floating ridges on Brands Hatch /
        // Oulton Park while clamping strictly below nearby tarmac so roads are NEVER buried!
        let minTX = Float(track.minX), maxTX = Float(track.maxX)
        let minTZ = Float(track.minZ), maxTZ = Float(track.maxZ)
        var minTY = Float.greatestFiniteMagnitude
        var maxTY = -Float.greatestFiniteMagnitude
        let sampleStride = max(1, n / 160)
        var refPts: [(x: Float, y: Float, z: Float)] = []
        refPts.reserveCapacity(n / sampleStride + 1)
        for i in stride(from: 0, to: n, by: sampleStride) {
            let p = track.points[i]
            let px = Float(p.x), py = Float(p.y), pz = Float(p.z)
            refPts.append((px, py, pz))
            if py < minTY { minTY = py }
            if py > maxTY { maxTY = py }
        }
        let elevRange = max(1.0, maxTY - minTY)
        let pad: Float = 420.0
        let gx0 = minTX - pad, gx1 = maxTX + pad
        let gz0 = minTZ - pad, gz1 = maxTZ + pad
        let gridN = 84
        var heights = [Float](repeating: minTY - 0.5, count: (gridN + 1) * (gridN + 1))
        let softSq: Float = 52.0 * 52.0
        let clearDistSq: Float = (apronWidth + 4.0) * (apronWidth + 4.0)
        for iz in 0...gridN {
            let wz = gz0 + (gz1 - gz0) * Float(iz) / Float(gridN)
            for ix in 0...gridN {
                let wx = gx0 + (gx1 - gx0) * Float(ix) / Float(gridN)
                var wSum: Float = 0.0001
                var ySum: Float = (minTY - 0.5) * 0.0001
                var nearMinY = Float.greatestFiniteMagnitude
                for rp in refPts {
                    let dx = wx - rp.x
                    let dz = wz - rp.z
                    let d2 = dx * dx + dz * dz
                    let w = 1.0 / (d2 + softSq)
                    wSum += w
                    ySum += w * rp.y
                    if d2 < clearDistSq && rp.y < nearMinY {
                        nearMinY = rp.y
                    }
                }
                var h = ySum / wSum - 0.35
                // Keep terrain strictly below nearby road surface even where hills drop rapidly beside a track
                if nearMinY < Float.greatestFiniteMagnitude {
                    h = min(h, nearMinY - 0.42)
                }
                heights[iz * (gridN + 1) + ix] = h
            }
        }
        // Build heightfield triangles with smooth per-vertex normals (+Y up) & subtle hillside colour variation
        func hAt(_ ix: Int, _ iz: Int) -> Float {
            let cx = max(0, min(gridN, ix))
            let cz = max(0, min(gridN, iz))
            return heights[cz * (gridN + 1) + cx]
        }
        let stepX = (gx1 - gx0) / Float(gridN)
        let stepZ = (gz1 - gz0) / Float(gridN)
        func sampleTerrainY(_ wx: Float, _ wz: Float) -> Float {
            let fx = max(0, min(Float(gridN) - 0.001, (wx - gx0) / stepX))
            let fz = max(0, min(Float(gridN) - 0.001, (wz - gz0) / stepZ))
            let ix = Int(fx), iz = Int(fz)
            let tx = fx - Float(ix), tz = fz - Float(iz)
            let h00 = hAt(ix, iz), h10 = hAt(ix + 1, iz)
            let h01 = hAt(ix, iz + 1), h11 = hAt(ix + 1, iz + 1)
            let hx0 = h00 + (h10 - h00) * tx
            let hx1 = h01 + (h11 - h01) * tx
            return hx0 + (hx1 - hx0) * tz
        }
        rb.reserve(gridN * gridN * 6)
        for iz in 0..<gridN {
            let z0 = gz0 + stepZ * Float(iz)
            let z1 = z0 + stepZ
            for ix in 0..<gridN {
                let x0 = gx0 + stepX * Float(ix)
                let x1 = x0 + stepX
                let h00 = hAt(ix, iz), h10 = hAt(ix + 1, iz)
                let h01 = hAt(ix, iz + 1), h11 = hAt(ix + 1, iz + 1)
                func vNorm(_ ixx: Int, _ izz: Int) -> SIMD3<Float> {
                    let dhdx = (hAt(ixx + 1, izz) - hAt(ixx - 1, izz)) / (2.0 * stepX)
                    let dhdz = (hAt(ixx, izz + 1) - hAt(ixx, izz - 1)) / (2.0 * stepZ)
                    return simd_normalize(SIMD3<Float>(-dhdx, 1.0, -dhdz))
                }
                let p00 = SIMD3<Float>(x0, h00, z0)
                let p10 = SIMD3<Float>(x1, h10, z0)
                let p01 = SIMD3<Float>(x0, h01, z1)
                let p11 = SIMD3<Float>(x1, h11, z1)
                let n00 = vNorm(ix, iz), n10 = vNorm(ix + 1, iz)
                let n01 = vNorm(ix, iz + 1), n11 = vNorm(ix + 1, iz + 1)
                let hAvg = (h00 + h10 + h01 + h11) * 0.25
                let hFrac = max(0.0, min(1.0, (hAvg - minTY) / elevRange))
                let fieldCol = theme.hillTintLow * (1.0 - hFrac) + theme.hillTintHigh * hFrac
                rb.tri(p00, p01, p11, n0: n00, n1: n01, n2: n11, col: fieldCol, mat: MatID.grass, roughness: 0.94)
                rb.tri(p00, p11, p10, n0: n00, n1: n11, n2: n10, col: fieldCol, mat: MatID.grass, roughness: 0.94)
            }
        }
        // Vast flat distant meadow horizon plane slightly below minimum track elevation (+Y normal!)
        let gSize: Float = 2000
        let baseFloorY = minTY - 2.2
        rb.quad(SIMD3(-gSize, baseFloorY, -gSize), SIMD3(-gSize, baseFloorY, gSize), SIMD3(gSize, baseFloorY, gSize), SIMD3(gSize, baseFloorY, -gSize),
                col: theme.floorCol, mat: MatID.grass, roughness: 0.95)

        // Props, circuit-distinct fence posts, hay bales, period hoardings, trees, grandstands
        let pb = MeshBuilder()
        let postCol: SIMD4<Float>
        let railCol: SIMD4<Float>
        let postMat: Float
        switch theme.fenceStyle {
        case .timberAirfield:
            postCol = SIMD4(0.38, 0.28, 0.18, 1); railCol = postCol; postMat = MatID.building
        case .greenMSV:
            postCol = SIMD4(0.09, 0.26, 0.14, 1); railCol = SIMD4(0.12, 0.32, 0.17, 1); postMat = MatID.building
        case .whiteEstate:
            postCol = SIMD4(0.90, 0.89, 0.85, 1); railCol = SIMD4(0.92, 0.91, 0.87, 1); postMat = MatID.bale
        case .concreteSteel:
            postCol = SIMD4(0.56, 0.56, 0.54, 1); railCol = SIMD4(0.36, 0.38, 0.40, 1); postMat = MatID.metal
        }
        let barkDark: SIMD4<Float> = theme.treeStyle == .airyParkland ? SIMD4(0.34, 0.28, 0.22, 1) : SIMD4(0.24, 0.17, 0.11, 1)
        let pineBark = SIMD4<Float>(0.32, 0.19, 0.13, 1)
        let baleCol = SIMD4<Float>(0.76, 0.64, 0.32, 1)
        let postDist = hw + Float(TrackData.fenceRunOff)

        for i in stride(from: 0, to: n, by: 4) {
            let p0 = track.points[i]
            let p1 = track.points[(i + 4) % n]
            let c0 = SIMD3<Float>(Float(p0.x), Float(p0.y), Float(p0.z))
            let c1 = SIMD3<Float>(Float(p1.x), Float(p1.y), Float(p1.z))
            let r0 = SIMD3<Float>(Float(p0.rx), 0, Float(p0.rz))
            let r1 = SIMD3<Float>(Float(p1.rx), 0, Float(p1.rz))
            for side in [Float(-1), Float(1)] {
                let base0 = c0 + r0 * (side * postDist)
                let base1 = c1 + r1 * (side * postDist)
                switch theme.fenceStyle {
                case .timberAirfield:
                    pb.box(center: base0 + SIMD3(0, 0.72, 0), half: SIMD3(0.11, 0.72, 0.11), col: postCol, mat: postMat, roughness: 0.9)
                    pb.tube(from: base0 + SIMD3(0, 1.24, 0), to: base1 + SIMD3(0, 1.24, 0), r0: 0.062, segs: 5, col: railCol, mat: postMat, roughness: 0.9, caps: false)
                    pb.tube(from: base0 + SIMD3(0, 0.80, 0), to: base1 + SIMD3(0, 0.80, 0), r0: 0.060, segs: 5, col: railCol, mat: postMat, roughness: 0.9, caps: false)
                    pb.tube(from: base0 + SIMD3(0, 0.36, 0), to: base1 + SIMD3(0, 0.36, 0), r0: 0.060, segs: 5, col: railCol, mat: postMat, roughness: 0.9, caps: false)
                case .greenMSV:
                    // Taller forest-green amphitheatre posts with double rail + top safety bar
                    pb.box(center: base0 + SIMD3(0, 0.85, 0), half: SIMD3(0.10, 0.85, 0.10), col: postCol, mat: postMat, roughness: 0.78)
                    pb.tube(from: base0 + SIMD3(0, 1.48, 0), to: base1 + SIMD3(0, 1.48, 0), r0: 0.055, segs: 6, col: SIMD4(0.84, 0.85, 0.82, 1), mat: MatID.metal, metallic: 0.55, roughness: 0.45, caps: false)
                    pb.tube(from: base0 + SIMD3(0, 0.96, 0), to: base1 + SIMD3(0, 0.96, 0), r0: 0.085, segs: 4, col: railCol, mat: postMat, roughness: 0.78, caps: false)
                    pb.tube(from: base0 + SIMD3(0, 0.46, 0), to: base1 + SIMD3(0, 0.46, 0), r0: 0.085, segs: 4, col: railCol, mat: postMat, roughness: 0.78, caps: false)
                case .whiteEstate:
                    // Classic crisp white-painted Cheshire estate post-and-rail fence
                    pb.box(center: base0 + SIMD3(0, 0.74, 0), half: SIMD3(0.10, 0.74, 0.10), col: postCol, mat: postMat, roughness: 0.72)
                    pb.box(center: base0 + SIMD3(0, 1.49, 0), half: SIMD3(0.13, 0.05, 0.13), col: postCol, mat: postMat, roughness: 0.72)
                    pb.tube(from: base0 + SIMD3(0, 1.20, 0), to: base1 + SIMD3(0, 1.20, 0), r0: 0.068, segs: 4, col: railCol, mat: postMat, roughness: 0.72, caps: false)
                    pb.tube(from: base0 + SIMD3(0, 0.72, 0), to: base1 + SIMD3(0, 0.72, 0), r0: 0.065, segs: 4, col: railCol, mat: postMat, roughness: 0.72, caps: false)
                    pb.tube(from: base0 + SIMD3(0, 0.30, 0), to: base1 + SIMD3(0, 0.30, 0), r0: 0.058, segs: 4, col: railCol, mat: postMat, roughness: 0.72, caps: false)
                case .concreteSteel:
                    // Airfield concrete posts + twin steel perimeter guard rails
                    pb.box(center: base0 + SIMD3(0, 0.78, 0), half: SIMD3(0.12, 0.78, 0.12), col: postCol, mat: MatID.building, roughness: 0.88)
                    pb.tube(from: base0 + SIMD3(0, 1.15, 0), to: base1 + SIMD3(0, 1.15, 0), r0: 0.075, segs: 6, col: railCol, mat: postMat, metallic: 0.65, roughness: 0.45, caps: false)
                    pb.tube(from: base0 + SIMD3(0, 0.56, 0), to: base1 + SIMD3(0, 0.56, 0), r0: 0.095, segs: 4, col: SIMD4(0.68, 0.70, 0.72, 1), mat: postMat, metallic: 0.65, roughness: 0.42, caps: false)
                }
            }
            // Iconic 1965 hay bales outside corners!
            if abs(p0.curvature) > 0.008 && (i % 8 == 0) {
                let outSide: Float = p0.curvature > 0 ? -1 : 1
                let bPos = c0 + r0 * (outSide * (hw + 6.5))
                pb.box(center: bPos + SIMD3(0, 0.42, 0), half: SIMD3(0.75, 0.42, 0.55), yaw: atan2(Float(p0.tx), Float(p0.tz)), col: baleCol, mat: MatID.bale, roughness: 0.95)
            }
            // Vintage period hoardings along main straight & bends
            if i % 24 == 0 && abs(p0.curvature) < 0.005 {
                let boardYaw = atan2(Float(p0.tx), Float(p0.tz)) + .pi * 0.5
                let bCol: SIMD4<Float> = (i / 24) % 3 == 0 ? SIMD4(0.06, 0.28, 0.14, 1) : ((i / 24) % 3 == 1 ? SIMD4(0.78, 0.18, 0.14, 1) : SIMD4(0.90, 0.74, 0.16, 1))
                let bp = c0 - r0 * (hw + 11.5)
                pb.box(center: bp + SIMD3(0, 0.65, 0), half: SIMD3(2.8, 0.55, 0.12), yaw: boardYaw, col: bCol, mat: MatID.bale, roughness: 0.65)
            }
        }

        // Realistic multi-species 3D British countryside trees (EVERY tree in `track.trees` is rendered & solid!)
        // Ground every tree strictly to the apron / sloped bank / rolling hillside heightfield so no tree EVER hovers!
        for (idx, t) in track.trees.enumerated() {
            let treeHeightScale: Float
            switch theme.treeStyle {
            case .balanced: treeHeightScale = 1.15
            case .denseWoodland: treeHeightScale = 1.32
            case .airyParkland: treeHeightScale = 1.24
            case .sparsePlain: treeHeightScale = 0.88
            }
            let h = Float(max(5.5, min(19.5, t.height * Double(treeHeightScale))))
            let txF = Float(t.x), tzF = Float(t.z)
            let terrY = sampleTerrainY(txF, tzF)
            let proj = track.project(x: t.x, z: t.z, hintIndex: nil)
            let dist = Float(abs(proj.latOffset))
            let roadY = Float(proj.y)
            let groundY: Float
            if dist <= apronWidth - 0.5 {
                groundY = roadY - 0.22
            } else if dist <= apronWidth + 9.0 {
                let u = (dist - (apronWidth - 0.5)) / 9.5
                let bankY = (roadY - 0.25) + (-6.25) * u
                groundY = max(terrY, bankY) - 0.25
            } else {
                groundY = terrY - 0.28
            }
            let base = SIMD3<Float>(txF, groundY, tzF)
            let tr = Float(t.trunkRadius)
            let yaw = Float((idx * 137) % 360) * (.pi / 180.0)
            let cy = cos(yaw), sy = sin(yaw)
            func rot(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
                base + SIMD3(x * cy - z * sy, y, x * sy + z * cy)
            }

            let isConifer: Bool
            switch theme.treeStyle {
            case .balanced: isConifer = (t.kind % 4 == 2)
            case .denseWoodland: isConifer = (t.kind % 3 == 2)
            case .airyParkland: isConifer = (t.kind % 7 == 6) // mostly stately broadleaves & birches!
            case .sparsePlain: isConifer = (t.kind % 2 == 0)   // windswept RAF airfield Scots pines
            }
            if isConifer {
                let nScale: Float = theme.treeStyle == .denseWoodland ? 1.0 : 0.92
                pb.tube(from: base, to: base + SIMD3(0, h * 0.22, 0), r0: tr * 1.25, r1: tr * 0.85, segs: 7, col: pineBark, mat: MatID.building, roughness: 0.94, caps: false)
                pb.tube(from: base + SIMD3(0, h * 0.22, 0), to: base + SIMD3(0, h * 0.86, 0), r0: tr * 0.85, r1: tr * 0.20, segs: 7, col: pineBark, mat: MatID.building, roughness: 0.94, caps: false)
                let needleDark: SIMD4<Float> = theme.treeStyle == .sparsePlain ? SIMD4(0.11, 0.21, 0.12, 1) : SIMD4(0.07, 0.19, 0.08, 1)
                let needleMid  = needleDark * SIMD4(1.22, 1.24, 1.15, 1)
                let needleLit  = needleDark * SIMD4(1.55, 1.50, 1.25, 1)
                let tiers: [(y0: Float, y1: Float, r0: Float, r1: Float, col: SIMD4<Float>)] = [
                    (0.28, 0.50, h * 0.23 * nScale, h * 0.08 * nScale, needleDark),
                    (0.42, 0.64, h * 0.19 * nScale, h * 0.06 * nScale, needleMid),
                    (0.56, 0.78, h * 0.15 * nScale, h * 0.04 * nScale, needleMid),
                    (0.70, 0.93, h * 0.11 * nScale, h * 0.01 * nScale, needleLit),
                ]
                for (y0, y1, r0, r1, col) in tiers {
                    pb.tube(from: base + SIMD3(0, h * y0, 0), to: base + SIMD3(0, h * y1, 0), r0: r0, r1: r1, segs: 9, col: col, mat: MatID.foliage, roughness: 0.86, caps: true)
                }
            } else {
                // English Oak / Beech / Birch / Elm: species palette tailored per circuit!
                let isBirch = (theme.treeStyle == .airyParkland && t.kind % 3 == 1)
                let trunkC = isBirch ? SIMD4<Float>(0.76, 0.74, 0.68, 1) : barkDark
                let fork = rot(h * 0.025, h * 0.34, h * 0.015)
                pb.tube(from: base, to: base + SIMD3(0, h * 0.10, 0), r0: tr * 1.45, r1: tr * 1.00, segs: 8, col: trunkC, mat: MatID.building, roughness: 0.95, caps: false)
                pb.tube(from: base + SIMD3(0, h * 0.10, 0), to: fork, r0: tr * 1.00, r1: tr * 0.68, segs: 7, col: trunkC, mat: MatID.building, roughness: 0.94, caps: false)
                let b1 = rot(h * 0.17, h * 0.56, h * 0.09)
                let b2 = rot(-h * 0.15, h * 0.54, h * 0.12)
                let b3 = rot(h * 0.02, h * 0.60, -h * 0.16)
                pb.tube(from: fork, to: b1, r0: tr * 0.48, r1: tr * 0.18, segs: 5, col: trunkC, mat: MatID.building, roughness: 0.94, caps: false)
                pb.tube(from: fork, to: b2, r0: tr * 0.46, r1: tr * 0.18, segs: 5, col: trunkC, mat: MatID.building, roughness: 0.94, caps: false)
                pb.tube(from: fork, to: b3, r0: tr * 0.44, r1: tr * 0.16, segs: 5, col: trunkC, mat: MatID.building, roughness: 0.94, caps: false)

                let leafBase: SIMD4<Float>
                switch theme.treeStyle {
                case .balanced:
                    leafBase = t.kind % 2 == 0 ? SIMD4(0.13, 0.29, 0.10, 1) : SIMD4(0.18, 0.31, 0.10, 1)
                case .denseWoodland:
                    leafBase = t.kind % 3 == 0 ? SIMD4(0.10, 0.24, 0.08, 1) : (t.kind % 3 == 1 ? SIMD4(0.20, 0.26, 0.08, 1) : SIMD4(0.14, 0.27, 0.09, 1))
                case .airyParkland:
                    leafBase = isBirch ? SIMD4(0.26, 0.42, 0.13, 1) : SIMD4(0.16, 0.36, 0.11, 1)
                case .sparsePlain:
                    leafBase = SIMD4(0.19, 0.27, 0.11, 1)
                }
                let shade = leafBase * SIMD4(0.76, 0.80, 0.84, 1)
                let sunlit = SIMD4(min(1, leafBase.x * 1.32), min(1, leafBase.y * 1.28), min(1, leafBase.z * 0.96), 1)
                let rm = h * 0.24
                // Shaded lower outer boughs
                pb.ellipsoid(center: rot(h * 0.16, h * 0.53, h * 0.08), radii: SIMD3(rm * 0.92, rm * 0.58, rm * 0.86), stacks: 5, slices: 8, col: shade, mat: MatID.foliage, roughness: 0.87)
                pb.ellipsoid(center: rot(-h * 0.16, h * 0.51, h * 0.10), radii: SIMD3(rm * 0.88, rm * 0.56, rm * 0.82), stacks: 5, slices: 8, col: shade, mat: MatID.foliage, roughness: 0.87)
                pb.ellipsoid(center: rot(h * 0.01, h * 0.55, -h * 0.15), radii: SIMD3(rm * 0.85, rm * 0.60, rm * 0.88), stacks: 5, slices: 8, col: leafBase, mat: MatID.foliage, roughness: 0.86)
                // Broad mid crown + warm sunlit upper lobes
                pb.ellipsoid(center: rot(0.0, h * 0.66, 0.0), radii: SIMD3(rm * 1.05, rm * 0.72, rm * 0.96), stacks: 5, slices: 9, col: leafBase, mat: MatID.foliage, roughness: 0.85)
                pb.ellipsoid(center: rot(h * 0.12, h * 0.74, -h * 0.06), radii: SIMD3(rm * 0.74, rm * 0.56, rm * 0.70), stacks: 4, slices: 7, col: sunlit, mat: MatID.foliage, roughness: 0.83)
                pb.ellipsoid(center: rot(-h * 0.10, h * 0.77, h * 0.08), radii: SIMD3(rm * 0.68, rm * 0.52, rm * 0.66), stacks: 4, slices: 7, col: sunlit, mat: MatID.foliage, roughness: 0.83)
            }
        }

        // Detailed circuit-authentic 3D period grandstands (kind == 0) & pit garages (kind == 1)
        let brick: SIMD4<Float>
        let concrete: SIMD4<Float>
        let roof: SIMD4<Float>
        let trim: SIMD4<Float>
        let pillarCol: SIMD4<Float>
        switch theme.standStyle {
        case .classicBrick:
            brick = SIMD4(0.50, 0.44, 0.38, 1); concrete = SIMD4(0.68, 0.66, 0.60, 1)
            roof = SIMD4(0.18, 0.24, 0.20, 1);  trim = SIMD4(0.88, 0.84, 0.66, 1)
            pillarCol = SIMD4(0.24, 0.26, 0.28, 1)
        case .brandsCantilever:
            brick = SIMD4(0.36, 0.38, 0.40, 1); concrete = SIMD4(0.62, 0.62, 0.60, 1)
            roof = SIMD4(0.16, 0.24, 0.32, 1);  trim = SIMD4(0.92, 0.78, 0.26, 1)
            pillarCol = SIMD4(0.14, 0.28, 0.16, 1)
        case .oultonEstate:
            brick = SIMD4(0.58, 0.26, 0.20, 1); concrete = SIMD4(0.76, 0.73, 0.66, 1)
            roof = SIMD4(0.11, 0.26, 0.14, 1);  trim = SIMD4(0.95, 0.94, 0.88, 1)
            pillarCol = SIMD4(0.92, 0.91, 0.87, 1)
        case .snettertonHangar:
            brick = SIMD4(0.42, 0.44, 0.46, 1); concrete = SIMD4(0.56, 0.56, 0.55, 1)
            roof = SIMD4(0.26, 0.28, 0.30, 1);  trim = SIMD4(0.82, 0.24, 0.16, 1)
            pillarCol = SIMD4(0.22, 0.24, 0.26, 1)
        }
        let pitDark = SIMD4<Float>(0.10, 0.11, 0.12, 1)
        for st in track.stands {
            let base = SIMD3<Float>(Float(st.x), Float(st.y), Float(st.z))
            let yaw = Float(st.along)
            // Grounded foundation plinth so stands/garages on sloped hillsides never float at a corner
            let foundHalf = st.kind == 1 ? SIMD3<Float>(11.0, 2.5, 3.3) : SIMD3<Float>(12.5, 2.5, 4.6)
            pb.box(center: base + SIMD3(0, -2.5, 0), half: foundHalf, yaw: yaw, col: concrete * 0.72, mat: MatID.building, roughness: 0.90)
            if st.kind == 1 {
                // Authentic 1965 low brick-and-concrete pit garages + open bays + flat spectator balcony
                let rot = M4.rotYaw(yaw)
                func loc(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
                    let o = rot * SIMD4(x, y, z, 0)
                    return base + SIMD3(o.x, o.y, o.z)
                }
                // Rear brick block + dark open garage bay recess facing -Z (track)
                pb.box(center: loc(0, 1.85, 1.2), half: SIMD3(11.0, 1.85, 2.2), yaw: yaw, col: brick, mat: MatID.building, roughness: 0.85)
                pb.box(center: loc(0, 1.45, -1.1), half: SIMD3(10.6, 1.45, 0.8), yaw: yaw, col: pitDark, mat: MatID.building, roughness: 0.92)
                // 4 brick bay dividers supporting the concrete slab roof
                for px in [Float(-10.8), Float(-3.6), Float(3.6), Float(10.8)] {
                    pb.box(center: loc(px, 1.85, -1.6), half: SIMD3(0.32, 1.85, 1.9), yaw: yaw, col: concrete, mat: MatID.building, roughness: 0.80)
                }
                // Flat balcony slab + low safety parapet wall + cream racing fascia
                pb.box(center: loc(0, 3.85, 0.0), half: SIMD3(11.4, 0.28, 3.8), yaw: yaw, col: concrete, mat: MatID.building, roughness: 0.78)
                pb.box(center: loc(0, 4.35, -3.55), half: SIMD3(11.4, 0.35, 0.16), yaw: yaw, col: trim, mat: MatID.bale, roughness: 0.65)
                // Pit wall facing the track
                pb.box(center: loc(0, 0.52, -5.1), half: SIMD3(11.2, 0.52, 0.22), yaw: yaw, col: concrete, mat: MatID.building, roughness: 0.82)
            } else {
                pb.box(center: base + SIMD3(0, 2.2, 0), half: SIMD3(12.5, 2.2, 4.6), yaw: yaw, col: brick, mat: MatID.building, roughness: 0.82)
                // Tiered seating blocks
                for tier in 0..<3 {
                    let fy = 3.2 + Float(tier) * 1.15
                    let fz = Float(tier) * 0.9 - 0.8
                    let off = M4.rotYaw(yaw) * SIMD4(0, fy, fz, 0)
                    pb.box(center: base + SIMD3(off.x, off.y, off.z), half: SIMD3(12.2, 0.45, 1.8), yaw: yaw, col: SIMD4(0.32, 0.30, 0.28, 1), mat: MatID.building, roughness: 0.85)
                }
                // Grounded steel support pillars so the roof never floats!
                for px in [Float(-11.8), Float(-4.0), Float(4.0), Float(11.8)] {
                    let pOff = M4.rotYaw(yaw) * SIMD4(px, 0, -4.4, 0)
                    let pOffF = M4.rotYaw(yaw) * SIMD4(px, 0, 4.4, 0)
                    pb.box(center: base + SIMD3(pOff.x, 4.1, pOff.z), half: SIMD3(0.18, 4.1, 0.18), yaw: yaw, col: pillarCol, mat: MatID.metal, metallic: 0.6, roughness: 0.45)
                    pb.box(center: base + SIMD3(pOffF.x, 4.1, pOffF.z), half: SIMD3(0.14, 4.1, 0.14), yaw: yaw, col: pillarCol, mat: MatID.metal, metallic: 0.6, roughness: 0.45)
                }
                // Pitched overhanging roof + cream fascia trim
                pb.box(center: base + SIMD3(0, 8.2, 0), half: SIMD3(13.2, 0.38, 5.4), yaw: yaw, col: roof, mat: MatID.building, roughness: 0.65)
                pb.box(center: base + SIMD3(0, 7.82, 0), half: SIMD3(13.25, 0.22, 5.45), yaw: yaw, col: trim, mat: MatID.bale, roughness: 0.60)
            }
        }

        // Start/finish 5-lamp gantry
        let gb = MeshBuilder()
        let p0 = track.points[0]
        let c0 = SIMD3<Float>(Float(p0.x), Float(p0.y), Float(p0.z))
        let r0 = SIMD3<Float>(Float(p0.rx), 0, Float(p0.rz))
        let gL = c0 - r0 * (hw + 1.4), gR = c0 + r0 * (hw + 1.4)
        let darkSteel = SIMD4<Float>(0.16, 0.17, 0.19, 1)
        gb.tube(from: gL, to: gL + SIMD3(0, 6.2, 0), r0: 0.22, segs: 10, col: darkSteel, mat: MatID.metal, metallic: 0.75, roughness: 0.42)
        gb.tube(from: gR, to: gR + SIMD3(0, 6.2, 0), r0: 0.22, segs: 10, col: darkSteel, mat: MatID.metal, metallic: 0.75, roughness: 0.42)
        gb.tube(from: gL + SIMD3(0, 5.9, 0), to: gR + SIMD3(0, 5.9, 0), r0: 0.32, segs: 8, col: darkSteel, mat: MatID.metal, metallic: 0.75, roughness: 0.42)
        var lamps: [SIMD3<Float>] = []
        for k in 0..<5 {
            let u = 0.28 + 0.44 * Float(k) / 4.0
            let lp = gL + (gR - gL) * u + SIMD3(0, 5.5, 0)
            lamps.append(lp)
        }

        func makeLineMesh(_ pts: [RacingLinePoint]) -> GPUMesh? {
            let lb = MeshBuilder()
            for i in 0..<pts.count {
                let p0 = pts[i], p1 = pts[(i + 1) % pts.count]
                let a = SIMD3<Float>(Float(p0.x), Float(p0.y) + 0.06, Float(p0.z))
                let b = SIMD3<Float>(Float(p1.x), Float(p1.y) + 0.06, Float(p1.z))
                let d = b - a
                let len = simd_length(SIMD2<Float>(d.x, d.z))
                if len < 0.05 || len > 30.0 { continue }
                let rn = SIMD3<Float>(d.z / len, 0, -d.x / len)
                let col: SIMD4<Float>
                switch p0.zone {
                case .throttle: col = SIMD4(0.18, 0.90, 0.36, 0.62)
                case .lift:     col = SIMD4(0.96, 0.74, 0.14, 0.68)
                case .brake:    col = SIMD4(0.95, 0.18, 0.16, 0.78)
                }
                let hwLine: Float = 0.46
                // Winding ensures +Y normal facing sky
                lb.quad(a - rn * hwLine, b - rn * hwLine, b + rn * hwLine, a + rn * hwLine, col: col, mat: MatID.racingLine)
                if p0.brakeMarker {
                    lb.quad(a - rn * 1.45, a - rn * 1.45 + SIMD3(d.x, 0, d.z) * 0.18, a + rn * 1.45 + SIMD3(d.x, 0, d.z) * 0.18, a + rn * 1.45, col: SIMD4(1, 0.95, 0.80, 0.90), mat: MatID.racingLine)
                }
            }
            return lb.build(device: device)
        }

        return Track3DMeshes(
            roadAndTerrain: rb.build(device: device)!,
            propsAndTrees: pb.build(device: device)!,
            gantryFrame: gb.build(device: device)!,
            gantryLamps: lamps,
            racingLineConservative: makeLineMesh(racingLine.conservative),
            racingLineOptimised: makeLineMesh(racingLine.optimised)
        )
    }
}
