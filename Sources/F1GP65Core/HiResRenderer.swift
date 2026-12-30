import Foundation
import CoreGraphics
import CoreText

/// Full-resolution Hi-Res software renderer for F1 GP 65.
/// Outputs straight RGBA8 pixels (`width x height x 4`) ready for `BBCFrame` / AppKit.
public final class HiResRenderer {
    public let width: Int
    public let height: Int
    public var rgba: [UInt8]
    private var assets: ArtAssets { ArtAssets.shared }

    // Camera / projection constants
    private let fovY: Double = 0.72 // radians (~41 deg vertical, dramatic low F1 nose sightline)
    private var focal: Double { (Double(height) * 0.5) / tan(fovY * 0.5) }
    private let eyeHeight: Double = 0.84 // low reclined Lotus 33 seating position (m)

    public init(width: Int = 960, height: Int = 720) {
        self.width = width
        self.height = height
        self.rgba = [UInt8](repeating: 255, count: width * height * 4)
    }

    public func render(sim: GameSim, joystickMode: Bool = false) {
        switch sim.screen {
        case .racing:
            renderDriving(sim: sim)
        case .title:
            renderTitle(sim: sim)
        case .tracks:
            renderTrackSelect(sim: sim)
        case .session:
            renderSessionMenu(sim: sim)
        case .driverName:
            renderDriverName(sim: sim)
        case .pits:
            renderPitsSetup(sim: sim)
        case .grid:
            renderGrid(sim: sim)
        case .results:
            renderResults(sim: sim)
        }
    }

    // MARK: - Driving View

    private func renderDriving(sim: GameSim) {
        let p = sim.player
        let trk = sim.track

        // Subtle camera shake on fence impact or high-speed kerb/grass bump
        var shakeY = 0.0, shakeX = 0.0
        if p.fenceCrashTimer > 0 {
            shakeX = sin(p.fenceCrashTimer * 47.0) * 14.0
            shakeY = cos(p.fenceCrashTimer * 59.0) * 10.0
        } else if p.bumpIntensity > 0.05 {
            shakeY = sin(sim.sessionTime * 68.0) * p.bumpIntensity * 5.0
        }

        // Horizon row moves vertically with car pitch & track slope
        let horizonY = max(60, min(height - 140, Int(Double(height) * 0.44 + p.pitch * focal * 0.85 + shakeY)))

        drawSkyAndHills(horizonY: horizonY, yaw: p.yaw)
        drawGroundBase(horizonY: horizonY)

        // Camera position slightly ahead of car CG to match cockpit sightline
        let cosY = cos(p.yaw), sinY = sin(p.yaw)
        let fwdX = sinY, fwdZ = cosY
        let rightX = cosY, rightZ = -sinY
        let camX = p.x
        let camY = p.y + eyeHeight
        let camZ = p.z
        let f = focal
        let cx = Double(width) * 0.5 + shakeX

        @inline(__always)
        func project(wx: Double, wy: Double, wz: Double) -> (sx: Double, sy: Double, depth: Double)? {
            let dx = wx - camX, dy = wy - camY, dz = wz - camZ
            let depth = dx * fwdX + dz * fwdZ
            if depth < 1.2 || depth > 420.0 { return nil }
            let rx = dx * rightX + dz * rightZ
            let sx = cx + (rx / depth) * f
            let sy = Double(horizonY) - (dy / depth) * f
            return (sx, sy, depth)
        }

        // Draw road segments far-to-near (up to ~340 m ahead)
        let drawSegs = 76
        struct SegProj {
            let i: Int
            let lX: Double, rX: Double, y: Double, depth: Double
            let klX: Double, krX: Double
            let curbL: Bool, curbR: Bool
            let isStart: Bool
        }
        var projected: [SegProj] = []
        projected.reserveCapacity(drawSegs)
        let startIdx = p.segmentIndex
        let hw = trk.halfWidth
        let kw = trk.kerbWidthMetres

        for step in (0..<drawSegs).reversed() {
            let idx = trk.wrapIndex(startIdx + step)
            let pt = trk.points[idx]
            guard let lp = project(wx: pt.x - pt.rx * hw, wy: pt.y, wz: pt.z - pt.rz * hw),
                  let rp = project(wx: pt.x + pt.rx * hw, wy: pt.y, wz: pt.z + pt.rz * hw)
            else { continue }
            let kl = project(wx: pt.x - pt.rx * (hw - kw), wy: pt.y, wz: pt.z - pt.rz * (hw - kw))
            let kr = project(wx: pt.x + pt.rx * (hw - kw), wy: pt.y, wz: pt.z + pt.rz * (hw - kw))
            projected.append(SegProj(
                i: idx, lX: lp.sx, rX: rp.sx, y: 0.5 * (lp.sy + rp.sy), depth: 0.5 * (lp.depth + rp.depth),
                klX: kl?.sx ?? lp.sx, krX: kr?.sx ?? rp.sx,
                curbL: pt.kerbLeft, curbR: pt.kerbRight,
                isStart: idx == 0 || idx == 1
            ))
        }

        if projected.count >= 2 {
            for k in 0..<(projected.count - 1) {
                let far = projected[k]
                let near = projected[k + 1]
                if near.depth >= far.depth { continue }
                let band = (far.i / 2) % 2 == 0
                // Grass band
                let gCol: (UInt8, UInt8, UInt8) = band ? (48, 102, 42) : (40, 88, 36)
                fillStrip(yTop: far.y, yBot: near.y, color: gCol)
                // Subtle sandy verge edge
                fillQuad(x0L: far.lX - 8.0 * f / far.depth * 0.015, x0R: far.rX + 8.0 * f / far.depth * 0.015, y0: far.y,
                         x1L: near.lX - 8.0 * f / near.depth * 0.015, x1R: near.rX + 8.0 * f / near.depth * 0.015, y1: near.y,
                         color: band ? (132, 122, 92) : (120, 110, 82))
                // Tarmac
                let roadCol: (UInt8, UInt8, UInt8) = band ? (66, 68, 72) : (58, 60, 64)
                fillQuad(x0L: far.lX, x0R: far.rX, y0: far.y,
                         x1L: near.lX, x1R: near.rX, y1: near.y, color: roadCol)
                // Kerbs (red & cream)
                let kerbCol: (UInt8, UInt8, UInt8) = band ? (196, 44, 38) : (232, 228, 214)
                if far.curbL {
                    fillQuad(x0L: far.lX, x0R: far.klX, y0: far.y,
                             x1L: near.lX, x1R: near.klX, y1: near.y, color: kerbCol)
                }
                if far.curbR {
                    fillQuad(x0L: far.krX, x0R: far.rX, y0: far.y,
                             x1L: near.krX, x1R: near.rX, y1: near.y, color: kerbCol)
                }
                // Dashed centreline
                if (far.i % 4) < 2 {
                    let fm = 0.5 * (far.lX + far.rX), nm = 0.5 * (near.lX + near.rX)
                    let fw = max(0.8, (far.rX - far.lX) * 0.012)
                    let nw = max(1.0, (near.rX - near.lX) * 0.012)
                    fillQuad(x0L: fm - fw, x0R: fm + fw, y0: far.y,
                             x1L: nm - nw, x1R: nm + nw, y1: near.y, color: (208, 206, 194))
                }
                // Start/Finish chequered strip
                if far.isStart {
                    let tiles = 12
                    for t in 0..<tiles {
                        let u0 = Double(t) / Double(tiles), u1 = Double(t + 1) / Double(tiles)
                        let c: (UInt8, UInt8, UInt8) = (t + far.i) % 2 == 0 ? (240, 240, 236) : (24, 24, 26)
                        fillQuad(x0L: far.lX + (far.rX - far.lX) * u0, x0R: far.lX + (far.rX - far.lX) * u1, y0: far.y,
                                 x1L: near.lX + (near.rX - near.lX) * u0, x1R: near.lX + (near.rX - near.lX) * u1, y1: near.y, color: c)
                    }
                }
                // Trackside fence posts every 4 segments
                if far.i % 4 == 0 && far.depth < 180 {
                    let postH = 1.1 * f / far.depth
                    let pw = max(1.5, 0.14 * f / far.depth)
                    let pt = trk.points[far.i]
                    if let lp = project(wx: pt.x - pt.rx * (hw + 2.2), wy: pt.y, wz: pt.z - pt.rz * (hw + 2.2)) {
                        fillRect(x: Int(lp.sx - pw * 0.5), y: Int(lp.sy - postH), w: Int(pw), h: Int(postH), color: (118, 92, 62))
                    }
                    if let rp = project(wx: pt.x + pt.rx * (hw + 2.2), wy: pt.y, wz: pt.z + pt.rz * (hw + 2.2)) {
                        fillRect(x: Int(rp.sx - pw * 0.5), y: Int(rp.sy - postH), w: Int(pw), h: Int(postH), color: (118, 92, 62))
                    }
                }
            }
        }

        // Practice-only Optimal Racing Line ribbon
        if sim.phase == .practice && sim.lineMode != .off {
            let line = sim.lineMode == .conservative ? sim.racingLine.conservative : sim.racingLine.optimised
            var prevL: (Double, Double, Double, LineZone, Bool)? = nil
            for step in (0..<60).reversed() {
                let idx = trk.wrapIndex(startIdx + step)
                let lp = line[idx]
                guard let pr = project(wx: lp.x, wy: lp.y + 0.05, wz: lp.z) else { prevL = nil; continue }
                if let prev = prevL, pr.depth < prev.2 {
                    let w0 = max(1.5, 0.58 * f / prev.2)
                    let w1 = max(2.0, 0.58 * f / pr.depth)
                    let col: (UInt8, UInt8, UInt8)
                    switch prev.3 {
                    case .throttle: col = (52, 212, 92)
                    case .lift:     col = (242, 184, 42)
                    case .brake:    col = (228, 52, 46)
                    }
                    fillQuadAlpha(x0L: prev.0 - w0, x0R: prev.0 + w0, y0: prev.1,
                                  x1L: pr.sx - w1, x1R: pr.sx + w1, y1: pr.sy, color: col, alpha: 145)
                    if prev.4 {
                        fillRectAlpha(x: Int(prev.0 - w0 * 2.2), y: Int(prev.1 - 2), w: Int(w0 * 4.4), h: 4, color: (255, 240, 210), alpha: 210)
                    }
                }
                prevL = (pr.sx, pr.sy, pr.depth, lp.zone, lp.brakeMarker)
            }
        }

        // Collect depth-sorted scenery (trees, grandstands) + starting gantry + rival cars
        enum DrawItem {
            case tree(sx: Double, sy: Double, h: Double, kind: Int, depth: Double)
            case stand(sx: Double, sy: Double, w: Double, h: Double, depth: Double)
            case car(sx: Double, sy: Double, scale: Double, livery: TeamLivery, facingFront: Bool, depth: Double)
            case gantry(lx: Double, rx: Double, baseY: Double, topY: Double, depth: Double)
        }
        var items: [DrawItem] = []
        items.reserveCapacity(160)

        for t in trk.trees {
            guard let pr = project(wx: t.x, wy: t.y, wz: t.z) else { continue }
            if pr.depth > 280 || pr.sx < -160 || pr.sx > Double(width) + 160 { continue }
            let h = max(4.0, t.height * 1.15 * f / pr.depth)
            items.append(.tree(sx: pr.sx, sy: pr.sy, h: h, kind: t.kind, depth: pr.depth))
        }
        for st in trk.stands {
            guard let pr = project(wx: st.x, wy: st.y, wz: st.z) else { continue }
            if pr.depth > 300 || pr.sx < -320 || pr.sx > Double(width) + 320 { continue }
            let h = max(8.0, 9.5 * f / pr.depth)
            let w = h * 2.6
            items.append(.stand(sx: pr.sx, sy: pr.sy, w: w, h: h, depth: pr.depth))
        }
        // Starting lights gantry right over the start/finish line
        if case .startingLights = sim.phase {
            let p0 = trk.points[0]
            if let pl = project(wx: p0.x - p0.rx * (hw + 0.8), wy: p0.y, wz: p0.z - p0.rz * (hw + 0.8)),
               let pr = project(wx: p0.x + p0.rx * (hw + 0.8), wy: p0.y, wz: p0.z + p0.rz * (hw + 0.8)) {
                let topY = pl.sy - 6.2 * f / max(2.0, pl.depth)
                items.append(.gantry(lx: pl.sx, rx: pr.sx, baseY: 0.5 * (pl.sy + pr.sy), topY: topY, depth: 0.5 * (pl.depth + pr.depth)))
            }
        }
        // Rival cars
        for r in sim.rivals where !r.retired {
            guard let pr = project(wx: r.x, wy: r.y, wz: r.z) else { continue }
            if pr.depth > 260 || pr.sx < -220 || pr.sx > Double(width) + 220 { continue }
            // Check if rival is coming toward us or moving away
            let dot = sin(r.yaw) * fwdX + cos(r.yaw) * fwdZ
            let scale = (2.85 * f / pr.depth) / 256.0
            items.append(.car(sx: pr.sx, sy: pr.sy, scale: scale, livery: r.profile.livery, facingFront: dot < 0, depth: pr.depth))
        }

        items.sort {
            func d(_ it: DrawItem) -> Double {
                switch it {
                case .tree(_, _, _, _, let v), .stand(_, _, _, _, let v), .car(_, _, _, _, _, let v), .gantry(_, _, _, _, let v): return v
                }
            }
            return d($0) > d($1)
        }

        for it in items {
            switch it {
            case .tree(let sx, let sy, let h, let kind, _):
                drawTree(cx: sx, baseY: sy, h: h, kind: kind)
            case .stand(let sx, let sy, let w, let h, _):
                drawStand(cx: sx, baseY: sy, w: w, h: h)
            case .gantry(let lx, let rx, let baseY, let topY, _):
                drawStartingGantry(lx: lx, rx: rx, baseY: baseY, topY: topY, phase: sim.phase)
            case .car(let sx, let sy, let scale, let livery, let front, _):
                drawRivalCar(cx: sx, baseY: sy, scale: scale, livery: livery, front: front)
            }
        }

        // Catch-fence crash dust & wire overlay
        if p.fenceCrashTimer > 0 {
            let a = UInt8(min(180, p.fenceCrashTimer * 105))
            fillRectAlpha(x: 0, y: 0, w: width, h: height, color: (110, 96, 72), alpha: a / 2)
            for y in stride(from: 20, to: height, by: 28) {
                fillRectAlpha(x: 0, y: y, w: width, h: 2, color: (205, 205, 210), alpha: a)
            }
            for x in stride(from: 10, to: width, by: 34) {
                fillRectAlpha(x: x + Int(shakeX), y: 0, w: 2, h: height, color: (190, 192, 196), alpha: a)
            }
        }

        // Cockpit overlay (nosecone, mirrors, walnut steering wheel, Smiths gauges!)
        drawCockpit(sim: sim, shakeX: shakeX, shakeY: shakeY)

        // HUD pills & track map (hidden when Clean View F12 is ON)
        if !sim.cleanHUD {
            drawHUD(sim: sim)
            if sim.showMap { drawMiniMap(sim: sim) }
        }
        if sim.paused {
            drawBanner(text: "PAUSED — PRESS F1 OR P", y: height / 2 - 40, bg: (12, 22, 16), fg: (242, 212, 92))
        }
    }

    private func drawSkyAndHills(horizonY: Int, yaw: Double) {
        let topR = 54.0, topG = 98.0, topB = 162.0
        let botR = 178.0, botG = 204.0, botB = 228.0
        for y in 0..<max(1, horizonY) {
            let t = pow(Double(y) / Double(max(1, horizonY)), 1.35)
            let r = UInt8(topR + (botR - topR) * t)
            let g = UInt8(topG + (botG - topG) * t)
            let b = UInt8(topB + (botB - topB) * t)
            let rowStart = y * width * 4
            for x in 0..<width {
                let i = rowStart + x * 4
                rgba[i] = r; rgba[i + 1] = g; rgba[i + 2] = b; rgba[i + 3] = 255
            }
        }
        // Subtle distant rolling British hills synced to heading
        let shift = yaw * Double(width) * 0.65
        for x in 0..<width {
            let xf = Double(x) + shift
            let hh = max(0, Int(16 + 11 * sin(xf * 0.0055) + 7 * sin(xf * 0.013 + 1.2) + 4 * cos(xf * 0.027)))
            let y0 = max(0, min(horizonY, horizonY - hh))
            if y0 >= horizonY { continue }
            for y in y0..<horizonY {
                let i = (y * width + x) * 4
                rgba[i] = 74; rgba[i + 1] = 104; rgba[i + 2] = 78; rgba[i + 3] = 255
            }
        }
    }

    private func drawGroundBase(horizonY: Int) {
        let r: UInt8 = 44, g: UInt8 = 94, b: UInt8 = 38
        for y in max(0, horizonY)..<height {
            let rowStart = y * width * 4
            for x in 0..<width {
                let i = rowStart + x * 4
                rgba[i] = r; rgba[i + 1] = g; rgba[i + 2] = b; rgba[i + 3] = 255
            }
        }
    }

    private func drawTree(cx: Double, baseY: Double, h: Double, kind: Int) {
        let trunkW = max(2, Int(h * 0.11))
        let trunkH = max(3, Int(h * 0.28))
        fillRect(x: Int(cx) - trunkW / 2, y: Int(baseY) - trunkH, w: trunkW, h: trunkH, color: (74, 52, 34))
        let col: (UInt8, UInt8, UInt8)
        let hi: (UInt8, UInt8, UInt8)
        switch kind % 3 {
        case 0: col = (36, 86, 38); hi = (58, 120, 52)
        case 1: col = (42, 74, 34); hi = (68, 108, 48)
        default: col = (28, 72, 34); hi = (48, 98, 46)
        }
        let radX = max(3.0, h * 0.36)
        let radY = max(4.0, h * 0.42)
        fillEllipse(cx: cx, cy: baseY - h * 0.60, rx: radX, ry: radY, color: col)
        fillEllipse(cx: cx - radX * 0.22, cy: baseY - h * 0.68, rx: radX * 0.58, ry: radY * 0.56, color: hi)
    }

    private func drawStand(cx: Double, baseY: Double, w: Double, h: Double) {
        let x0 = Int(cx - w * 0.5), y0 = Int(baseY - h), iw = Int(w), ih = Int(h)
        // Concrete/timber base & spectator tiers
        fillRect(x: x0, y: y0 + ih / 4, w: iw, h: ih * 3 / 4, color: (116, 112, 102))
        for tier in 0..<4 {
            let ty = y0 + ih * 2 / 5 + tier * max(2, ih / 7)
            fillRect(x: x0 + 2, y: ty, w: max(0, iw - 4), h: max(1, ih / 12), color: tier % 2 == 0 ? (72, 68, 62) : (168, 152, 128))
        }
        // Classic pitched roof
        fillRect(x: x0 - 4, y: y0, w: iw + 8, h: max(3, ih / 4), color: (48, 64, 54))
        fillRect(x: x0 - 4, y: y0 + max(2, ih / 4) - 2, w: iw + 8, h: 3, color: (224, 212, 168))
    }

    private func drawStartingGantry(lx: Double, rx: Double, baseY: Double, topY: Double, phase: RacePhase) {
        let pw = max(4, Int((rx - lx) * 0.035))
        fillRect(x: Int(lx) - pw / 2, y: Int(topY), w: pw, h: Int(baseY - topY), color: (48, 52, 56))
        fillRect(x: Int(rx) - pw / 2, y: Int(topY), w: pw, h: Int(baseY - topY), color: (48, 52, 56))
        let barH = max(14, Int((baseY - topY) * 0.22))
        fillRect(x: Int(lx), y: Int(topY), w: Int(rx - lx), h: barH, color: (24, 26, 28))
        var elapsed = 0.0
        if case .startingLights(let e) = phase { elapsed = e }
        for i in 0..<5 {
            let cx = lx + (rx - lx) * (0.20 + 0.15 * Double(i))
            let cy = topY + Double(barH) * 0.5
            let rad = max(4.0, Double(barH) * 0.30)
            var col: (UInt8, UInt8, UInt8) = (56, 40, 40)
            if elapsed > 4.2 { col = (242, 194, 42) }
            else if elapsed > 1.8 + Double(i) * 0.45 { col = (232, 42, 34) }
            fillEllipse(cx: cx, cy: cy, rx: rad, ry: rad, color: col)
        }
    }

    private func drawRivalCar(cx: Double, baseY: Double, scale: Double, livery: TeamLivery, front: Bool) {
        let list = front ? assets.carFront : assets.carRear
        if let sp = list[livery.rawValue], scale > 0.04 {
            blitSprite(sp, cx: cx, bottomY: baseY + Double(sp.height) * scale * 0.08, scale: scale)
            return
        }
        // Fallback crisp silhouette if Blender asset not yet rendered
        let w = max(6.0, 175.0 * scale)
        let h = max(4.0, 95.0 * scale)
        let tw = max(2.0, w * 0.20)
        fillRect(x: Int(cx - w * 0.5), y: Int(baseY - h * 0.72), w: Int(tw), h: Int(h * 0.72), color: (24, 24, 26))
        fillRect(x: Int(cx + w * 0.5 - tw), y: Int(baseY - h * 0.72), w: Int(tw), h: Int(h * 0.72), color: (24, 24, 26))
        fillEllipse(cx: cx, cy: baseY - h * 0.48, rx: w * 0.28, ry: h * 0.36, color: livery.bodyRGB)
        fillEllipse(cx: cx, cy: baseY - h * 0.85, rx: w * 0.10, ry: h * 0.17, color: (238, 238, 230))
        fillRect(x: Int(cx - w * 0.06), y: Int(baseY - h * 0.78), w: max(1, Int(w * 0.12)), h: Int(h * 0.42), color: livery.stripeRGB)
    }

    private func drawCockpit(sim: GameSim, shakeX: Double, shakeY: Double) {
        let p = sim.player
        let ox = Int(shakeX * 0.35), oy = Int(shakeY * 0.35)

        // Blender-rendered Lotus 33 nose, exposed front tyres & wishbones
        if let base = assets.cockpitBase {
            let sx = Double(width) / Double(base.width)
            blitSprite(base, cx: Double(width) * 0.5 + Double(ox), bottomY: Double(height + oy), scale: sx)
        } else {
            // Crisp painted fallback Lotus 33 nosecone
            let yTop = Int(Double(height) * 0.62) + oy
            fillQuad(x0L: Double(width) * 0.40 + Double(ox), x0R: Double(width) * 0.60 + Double(ox), y0: Double(yTop),
                     x1L: Double(width) * 0.28 + Double(ox), x1R: Double(width) * 0.72 + Double(ox), y1: Double(height),
                     color: (20, 86, 46))
            fillQuad(x0L: Double(width) * 0.48 + Double(ox), x0R: Double(width) * 0.52 + Double(ox), y0: Double(yTop),
                     x1L: Double(width) * 0.45 + Double(ox), x1R: Double(width) * 0.55 + Double(ox), y1: Double(height),
                     color: (238, 198, 48))
        }

        // Brushed aluminium vintage dashboard strip across the lower edge
        let dashY = Int(Double(height) * 0.75) + oy
        let dashX = Int(Double(width) * 0.24) + ox
        let dashW = Int(Double(width) * 0.52)
        fillRectAlpha(x: dashX, y: dashY, w: dashW, h: height - dashY + 20, color: (28, 32, 34), alpha: 238)
        fillRect(x: dashX, y: dashY, w: dashW, h: 3, color: (186, 190, 194))

        // Wing mirrors (showing simplified cars behind!)
        if !sim.cleanHUD {
            drawMirror(cx: Int(Double(width) * 0.145) + ox, cy: Int(Double(height) * 0.635) + oy, r: 30, side: -1, sim: sim)
            drawMirror(cx: Int(Double(width) * 0.855) + ox, cy: Int(Double(height) * 0.635) + oy, r: 30, side: 1, sim: sim)
        }

        // Rotating 3-spoke walnut wood-rim steering wheel
        let wheelAngle = p.visualSteerRatio * 1.45 // ~83 deg visual turn
        let wCX = Double(width) * 0.5 + Double(ox)
        let wCY = Double(height) * 0.91 + Double(oy)
        if let wh = assets.cockpitWheel {
            blitRotated(wh, cx: wCX, cy: wCY, size: Double(height) * 0.31, angle: wheelAngle)
        } else {
            drawFallbackWheel(cx: wCX, cy: wCY, r: Double(height) * 0.14, angle: wheelAngle)
        }

        // Smiths-style vintage dials: Speedometer (left) & Tachometer (right)
        drawSmithsGauge(
            cx: Double(width) * 0.33 + Double(ox), cy: Double(height) * 0.875 + Double(oy), r: 52,
            value: p.speedMPH, maxValue: 180, redStart: 155,
            label: "MPH", readout: String(format: "%3.0f", p.speedMPH)
        )
        drawSmithsGauge(
            cx: Double(width) * 0.67 + Double(ox), cy: Double(height) * 0.875 + Double(oy), r: 52,
            value: p.rpm, maxValue: 11000, redStart: 10200,
            label: "RPM x1000", readout: p.engineRunning ? String(format: "%.1f", p.rpm / 1000.0) : "OFF"
        )

        // Brass/ivory gear knob indicator cleanly between wheel and tachometer
        let gx = Int(Double(width) * 0.50) + ox, gy = Int(Double(height) * 0.785) + oy
        fillEllipse(cx: Double(gx), cy: Double(gy), rx: 19, ry: 19, color: (236, 228, 202))
        fillEllipseOutline(cx: Double(gx), cy: Double(gy), r: 19, color: (58, 54, 46))
        drawText(p.gearDisplay, x: gx - 6, y: gy - 11, size: 20, bold: true, color: (22, 24, 26))
    }

    private func drawMirror(cx: Int, cy: Int, r: Int, side: Int, sim: GameSim) {
        let rx = Double(r), ry = Double(r) * 0.74
        fillEllipse(cx: Double(cx), cy: Double(cy), rx: rx + 4, ry: ry + 4, color: (196, 200, 206))
        // Upper sky half & lower tarmac half clipped cleanly inside the oval mirror bezel
        let x0 = max(0, Int(Double(cx) - rx)), x1 = min(width - 1, Int(Double(cx) + rx))
        let y0 = max(0, Int(Double(cy) - ry)), y1 = min(height - 1, Int(Double(cy) + ry))
        let irx2 = 1.0 / (rx * rx), iry2 = 1.0 / (ry * ry)
        for y in y0...y1 {
            let dy = Double(y - cy)
            let ddy = dy * dy * iry2
            if ddy > 1.0 { continue }
            let col: (UInt8, UInt8, UInt8) = y < cy ? (94, 136, 174) : (64, 72, 62)
            let row = y * width * 4
            for x in x0...x1 {
                let dx = Double(x - cx)
                if dx * dx * irx2 + ddy <= 1.0 {
                    let i = row + x * 4
                    rgba[i] = col.0; rgba[i + 1] = col.1; rgba[i + 2] = col.2; rgba[i + 3] = 255
                }
            }
        }
        // Dots for rival cars close behind
        let p = sim.player
        let len = sim.track.lengthMetres
        for riv in sim.rivals where !riv.retired {
            var ds = p.trackS - riv.trackS
            if ds < -len * 0.5 { ds += len }
            if ds > 1.0 && ds < 65.0 {
                let sz = max(2, Int(12.0 * (1.0 - ds / 65.0)))
                let ox = Int((riv.latOffset - p.latOffset) * 2.5)
                fillRect(x: max(cx - r + 8, min(cx + r - 8, cx + ox)) - sz / 2, y: cy + 3, w: sz, h: max(2, sz * 2 / 3), color: riv.profile.livery.bodyRGB)
            }
        }
    }

    private func drawSmithsGauge(cx: Double, cy: Double, r: Double, value: Double, maxValue: Double, redStart: Double, label: String, readout: String) {
        fillEllipse(cx: cx, cy: cy, rx: r + 5, ry: r + 5, color: (196, 200, 204))
        fillEllipse(cx: cx, cy: cy, rx: r, ry: r, color: (20, 22, 24))
        // Redline arc
        let startA = -2.35
        let sweep = 4.70
        let redU = redStart / maxValue
        for s in 0..<24 {
            let u = Double(s) / 24.0
            let a = startA + sweep * u
            let col: (UInt8, UInt8, UInt8) = u >= redU ? (220, 52, 42) : (232, 228, 214)
            let len = (s % 4 == 0) ? 9.0 : 4.5
            drawLine(x0: cx + sin(a) * (r - 4), y0: cy - cos(a) * (r - 4),
                     x1: cx + sin(a) * (r - 4 - len), y1: cy - cos(a) * (r - 4 - len), color: col, thick: s % 4 == 0 ? 2 : 1)
        }
        drawText(label, x: Int(cx - Double(label.count) * 3.1), y: Int(cy + 14), size: 9, bold: true, color: (206, 202, 186))
        drawText(readout, x: Int(cx - Double(readout.count) * 3.8), y: Int(cy + 26), size: 12, bold: true, color: (242, 208, 92))
        // Orange Smiths needle
        let uVal = max(0, min(1, value / maxValue))
        let ang = startA + sweep * uVal
        drawLine(x0: cx, y0: cy, x1: cx + sin(ang) * (r - 10), y1: cy - cos(ang) * (r - 10), color: (238, 108, 36), thick: 3)
        fillEllipse(cx: cx, cy: cy, rx: 6, ry: 6, color: (188, 190, 194))
    }

    private func drawFallbackWheel(cx: Double, cy: Double, r: Double, angle: Double) {
        // 3 spokes + walnut rim
        for a in [angle - 0.1, angle + .pi + 0.1, angle + .pi * 0.5] {
            drawLine(x0: cx, y0: cy, x1: cx + cos(a) * r, y1: cy + sin(a) * r, color: (192, 196, 202), thick: 8)
        }
        fillEllipseOutline(cx: cx, cy: cy, r: r, color: (108, 52, 22), thick: 10)
        fillEllipse(cx: cx, cy: cy, r: 22, color: (22, 92, 50))
    }

    private func drawHUD(sim: GameSim) {
        // Top translucent glass pills (matching Revs v3.8 polish)
        let pillY = 16
        let leftTxt = "LAP \(sim.lapNumber)" + (sim.phase == .race ? "/\(sim.raceLaps)" : "")
        drawPill(x: 20, y: pillY, w: 132, h: 42, title: leftTxt, sub: sim.track.id.shortName)

        switch sim.phase {
        case .practice:
            drawPill(x: width / 2 - 90, y: pillY, w: 180, h: 42, title: "PRACTICE", sub: sim.demoActive ? "DEMO LAP" : sim.formatTime(sim.sessionTime - sim.lapStartTime))
        case .qualifying:
            let rem = sim.qualifyingRemaining
            let col: (UInt8, UInt8, UInt8) = rem < 15 ? (240, 74, 62) : (rem < 60 ? (242, 192, 56) : (242, 240, 232))
            drawPill(x: width / 2 - 102, y: pillY, w: 204, h: 42, title: "QUALY \(sim.formatCountdown(rem))", sub: sim.bestLapTime != nil ? "F9 TO RACE" : "SET A LAP", titleColor: col)
        case .startingLights:
            drawPill(x: width / 2 - 92, y: pillY, w: 184, h: 42, title: "RACE START", sub: sim.player.engineRunning ? "ENG READY" : "HOLD T / Y")
        case .race, .finished:
            drawPill(x: width / 2 - 86, y: pillY, w: 172, h: 42, title: "POS \(sim.playerPosition)/20", sub: sim.formatTime(sim.sessionTime - sim.lapStartTime))
        }

        let bestStr = sim.bestLapTime.map { sim.formatTime($0) } ?? "--:--.-"
        drawPill(x: width - 172, y: pillY, w: 152, h: 42, title: "BEST", sub: bestStr)

        if let banner = sim.alertBanner {
            drawBanner(text: banner, y: 74, bg: (16, 42, 26), fg: (242, 212, 92))
        }
        // Subtle corner hint in Practice
        if sim.phase == .practice, let c = sim.track.cornerName(at: sim.player.trackS) {
            drawPill(x: 20, y: 68, w: 260, h: 36, title: c.name.uppercased(), sub: "G\(c.gearHint) · \(c.note)")
        }
    }

    private func drawMiniMap(sim: GameSim) {
        let mw = 160, mh = 136
        let mx = width - mw - 20, my = 72
        fillRectAlpha(x: mx, y: my, w: mw, h: mh, color: (12, 18, 16), alpha: 175)
        let trk = sim.track
        let spanX = max(1, trk.maxX - trk.minX)
        let spanZ = max(1, trk.maxZ - trk.minZ)
        let sc = min(Double(mw - 24) / spanX, Double(mh - 24) / spanZ)
        let ox = Double(mx) + Double(mw) * 0.5 - (trk.minX + trk.maxX) * 0.5 * sc
        let oy = Double(my) + Double(mh) * 0.5 + (trk.minZ + trk.maxZ) * 0.5 * sc
        func mapPt(_ x: Double, _ z: Double) -> (Double, Double) { (ox + x * sc, oy - z * sc) }
        for i in stride(from: 0, to: trk.count, by: 3) {
            let p0 = trk.points[i], p1 = trk.points[trk.wrapIndex(i + 3)]
            let a = mapPt(p0.x, p0.z), b = mapPt(p1.x, p1.z)
            drawLine(x0: a.0, y0: a.1, x1: b.0, y1: b.1, color: (196, 200, 194), thick: 2)
        }
        // Start line
        let s0 = mapPt(trk.points[0].x, trk.points[0].z)
        fillEllipse(cx: s0.0, cy: s0.1, rx: 3, ry: 3, color: (242, 208, 62))
        // Rivals
        for r in sim.rivals where !r.retired {
            let rp = mapPt(r.x, r.z)
            fillEllipse(cx: rp.0, cy: rp.1, rx: 2.2, ry: 2.2, color: r.profile.livery.bodyRGB)
        }
        // Player
        let pp = mapPt(sim.player.x, sim.player.z)
        fillEllipse(cx: pp.0, cy: pp.1, rx: 4.0, ry: 4.0, color: (248, 224, 68))
    }

    // MARK: - Hi-Res Menus

    private func renderTitle(sim: GameSim) {
        if let hero = assets.titleHero {
            blitCover(hero)
            fillRectAlpha(x: 0, y: 0, w: width, h: height, color: (8, 18, 12), alpha: 118)
        } else {
            drawGradientBG(top: (14, 42, 26), bot: (6, 16, 12))
        }
        drawText("F1 GP 65", x: width / 2 - 190, y: 120, size: 74, bold: true, color: (242, 212, 92))
        drawText("1.5-LITRE FORMULA ONE · 1965 LOTUS 33 CLIMAX V8", x: width / 2 - 220, y: 205, size: 17, bold: true, color: (234, 234, 224))
        fillRect(x: width / 2 - 180, y: 236, w: 360, h: 3, color: (242, 212, 92))
        drawMenuCard(cx: width / 2, y: 470, w: 460, h: 110,
                     lines: ["FOUR PERIOD BRITISH CIRCUITS", "NO WINGS · DUNLOP BIAS-PLY · 212 BHP V8"],
                     accent: "PRESS SPACE / RETURN OR F1 TO START")
    }

    private func renderTrackSelect(sim: GameSim) {
        drawGradientBG(top: (16, 46, 28), bot: (8, 20, 14))
        drawText("SELECT CIRCUIT", x: width / 2 - 165, y: 44, size: 38, bold: true, color: (242, 212, 92))
        drawText("PERIOD-ACCURATE 1962–1965 VENUES", x: width / 2 - 150, y: 92, size: 14, bold: true, color: (204, 214, 200))

        let ids = TrackID.allCases
        let cardW = 410, cardH = 225, gap = 28
        let startX = (width - (cardW * 2 + gap)) / 2
        let startY = 140

        for (i, id) in ids.enumerated() {
            let td = TrackData.load(id)
            let col = i % 2, row = i / 2
            let x = startX + col * (cardW + gap)
            let y = startY + row * (cardH + gap)
            let sel = (i == sim.menuCursor)
            fillRectAlpha(x: x, y: y, w: cardW, h: cardH, color: sel ? (26, 74, 44) : (16, 30, 22), alpha: 232)
            drawBorder(x: x, y: y, w: cardW, h: cardH, color: sel ? (242, 212, 92) : (78, 102, 86), thick: sel ? 3 : 1)
            // Track outline preview
            drawOutline(td, x: x + cardW - 165, y: y + 18, w: 145, h: 120, color: sel ? (242, 212, 92) : (176, 192, 180))
            drawText("\(i + 1). \(td.name.uppercased())", x: x + 20, y: y + 24, size: 22, bold: true, color: sel ? (242, 212, 92) : (236, 236, 228))
            drawText(td.event, x: x + 20, y: y + 60, size: 14, bold: true, color: (176, 218, 186))
            drawText(String(format: "%.2f km · Est %d:%04.1f", td.lengthMetres / 1000.0, Int(td.estimatedLapSeconds) / 60, td.estimatedLapSeconds.truncatingRemainder(dividingBy: 60)),
                     x: x + 20, y: y + 88, size: 13, bold: false, color: (218, 220, 212))
            drawText(td.eraNote, x: x + 20, y: y + 168, size: 12, bold: false, color: (204, 212, 202))
        }
        drawText("1–4 / ARROWS TO CHOOSE · SPACE TO ENTER · F7 DEMO LAP", x: width / 2 - 220, y: height - 48, size: 14, bold: true, color: (224, 224, 214))
    }

    private func renderSessionMenu(sim: GameSim) {
        drawGradientBG(top: (16, 46, 28), bot: (8, 20, 14))
        drawText(sim.track.name.uppercased(), x: width / 2 - 160, y: 58, size: 40, bold: true, color: (242, 212, 92))
        drawText(sim.track.event, x: width / 2 - 110, y: 108, size: 16, bold: true, color: (192, 216, 196))

        let opts = [
            "PRACTICE SESSION (FREE LAPS + RACING LINE)",
            "COMPETITION — \(sim.raceLaps) LAPS · \(sim.raceClass.displayName)",
            "RACE LENGTH: \(sim.raceLaps) LAPS (←/→)",
            "OPPONENT CLASS: \(sim.raceClass.displayName) (←/→)",
            "DRIVER: \(sim.playerName)",
        ]
        for (i, label) in opts.enumerated() {
            let y = 185 + i * 74
            let sel = (i == sim.menuCursor)
            fillRectAlpha(x: width / 2 - 290, y: y, w: 580, h: 56, color: sel ? (28, 82, 48) : (16, 30, 22), alpha: 235)
            drawBorder(x: width / 2 - 290, y: y, w: 580, h: 56, color: sel ? (242, 212, 92) : (74, 98, 80), thick: sel ? 3 : 1)
            drawText(label, x: width / 2 - 266, y: y + 18, size: 17, bold: true, color: sel ? (242, 212, 92) : (234, 234, 226))
        }
        drawText("↑/↓ CHOOSE · ←/→ ADJUST · SPACE TO PITS · ESC TRACKS", x: width / 2 - 230, y: height - 52, size: 14, bold: true, color: (224, 224, 214))
    }

    private func renderDriverName(sim: GameSim) {
        drawGradientBG(top: (16, 46, 28), bot: (8, 20, 14))
        drawText("ENTER DRIVER NAME", x: width / 2 - 190, y: 180, size: 36, bold: true, color: (242, 212, 92))
        fillRectAlpha(x: width / 2 - 220, y: 260, w: 440, h: 72, color: (18, 36, 24), alpha: 240)
        drawBorder(x: width / 2 - 220, y: 260, w: 440, h: 72, color: (242, 212, 92), thick: 3)
        drawText(sim.playerName + "_", x: width / 2 - 180, y: 280, size: 30, bold: true, color: (244, 244, 236))
        drawText("TYPE NAME · ⌫ DELETE · RETURN TO SAVE", x: width / 2 - 165, y: 370, size: 15, bold: true, color: (204, 214, 200))
    }

    private func renderPitsSetup(sim: GameSim) {
        if let hero = assets.pitsHero {
            blitCover(hero)
            fillRectAlpha(x: 0, y: 0, w: width, h: height, color: (8, 16, 12), alpha: 108)
        } else {
            drawGradientBG(top: (16, 40, 26), bot: (8, 18, 12))
        }
        drawText("THE PITS — \(sim.track.name.uppercased())", x: 56, y: 40, size: 34, bold: true, color: (242, 212, 92))
        drawText("LOTUS 33 MECHANICAL SETUP (NO WINGS — SAVED PER TRACK)", x: 56, y: 84, size: 14, bold: true, color: (212, 222, 210))

        let s = sim.setup
        let sliders: [(String, Int, String, String)] = [
            ("FINAL DRIVE", s.finalDrive, "\(s.finalDriveLabel) · ~\(s.estimatedTopSpeedMPH) MPH", "LEFT: quicker out of bends   |   RIGHT: higher straight-line speed"),
            ("BRAKE BIAS", s.brakeBias, "\(s.frontBrakePercent)% FRONT / \(100 - s.frontBrakePercent)% REAR", "LEFT: sharper turn-in brake  |   RIGHT: more stable straight braking"),
            ("ANTI-ROLL BALANCE", s.antiRoll, s.antiRollLabel, "LEFT: agile, looser drift    |   RIGHT: planted rear, mild understeer"),
        ]
        for (i, sl) in sliders.enumerated() {
            let y = 158 + i * 132
            let sel = (i == sim.pitSliderIndex)
            fillRectAlpha(x: 56, y: y, w: width - 112, h: 112, color: sel ? (24, 68, 40) : (14, 24, 18), alpha: 224)
            drawBorder(x: 56, y: y, w: width - 112, h: 112, color: sel ? (242, 212, 92) : (78, 98, 84), thick: sel ? 3 : 1)
            drawText("\(i + 1). \(sl.0)", x: 80, y: y + 16, size: 20, bold: true, color: sel ? (242, 212, 92) : (234, 234, 226))
            drawText("\(sl.1) / 40  (\(sl.2))", x: width - 380, y: y + 18, size: 16, bold: true, color: (244, 232, 168))
            // Slider bar
            let bx = 80, by = y + 54, bw = width - 160, bh = 18
            fillRect(x: bx, y: by, w: bw, h: bh, color: (34, 44, 38))
            let fillW = Int(Double(bw) * Double(sl.1 - 1) / 39.0)
            fillRect(x: bx, y: by, w: fillW, h: bh, color: sel ? (242, 202, 72) : (98, 164, 112))
            fillRect(x: bx + fillW - 4, y: by - 4, w: 8, h: bh + 8, color: (248, 246, 236))
            drawText(sl.3, x: 80, y: y + 82, size: 12, bold: false, color: (206, 216, 206))
        }

        drawText("↑/↓ SLIDER · ←/→ ADJUST · R RECOMMENDED · SPACE TO GO TO TRACK", x: 56, y: height - 52, size: 15, bold: true, color: (242, 212, 92))
    }

    private func renderGrid(sim: GameSim) {
        drawGradientBG(top: (16, 42, 26), bot: (8, 18, 12))
        drawText("STARTING GRID — \(sim.track.name.uppercased())", x: 64, y: 40, size: 32, bold: true, color: (242, 212, 92))
        for row in 0..<10 {
            for col in 0..<2 {
                let pos = row * 2 + col
                guard pos < sim.gridOrder.count else { continue }
                let did = sim.gridOrder[pos]
                let prof = sim.profiles[did]
                let x = 64 + col * 430, y = 104 + row * 50
                fillRectAlpha(x: x, y: y, w: 402, h: 40, color: prof.isPlayer ? (34, 88, 52) : (18, 28, 22), alpha: 230)
                drawText("P\(pos + 1)", x: x + 12, y: y + 11, size: 16, bold: true, color: (242, 212, 92))
                fillRect(x: x + 56, y: y + 12, w: 16, h: 16, color: prof.livery.bodyRGB)
                drawText("#\(prof.carNumber) \(prof.name)", x: x + 84, y: y + 11, size: 15, bold: prof.isPlayer, color: (238, 238, 230))
                let t = prof.isPlayer ? sim.bestLapTime : sim.rivals.first(where: { $0.profile.id == did })?.bestLap
                drawText(t.map { sim.formatTime($0) } ?? "--:--.-", x: x + 314, y: y + 11, size: 15, bold: false, color: (206, 214, 204))
            }
        }
        drawText("PRESS SPACE / RETURN FOR RACE START", x: width / 2 - 170, y: height - 48, size: 16, bold: true, color: (242, 212, 92))
    }

    private func renderResults(sim: GameSim) {
        drawGradientBG(top: (16, 42, 26), bot: (8, 18, 12))
        drawText("RACE CLASSIFICATION — \(sim.track.name.uppercased())", x: 64, y: 40, size: 30, bold: true, color: (242, 212, 92))
        drawText("FINISHED P\(sim.lastFinishPlace) · BEST LAP \(sim.bestLapTime.map { sim.formatTime($0) } ?? "--:--.-")", x: 64, y: 82, size: 18, bold: true, color: (224, 232, 220))
        for i in 0..<min(12, sim.standings.count) {
            let did = sim.standings[i]
            let prof = sim.profiles[did]
            let y = 132 + i * 42
            fillRectAlpha(x: 64, y: y, w: width - 128, h: 36, color: prof.isPlayer ? (34, 88, 52) : (18, 28, 22), alpha: 230)
            drawText("P\(i + 1)", x: 82, y: y + 9, size: 16, bold: true, color: (242, 212, 92))
            fillRect(x: 132, y: y + 10, w: 16, h: 16, color: prof.livery.bodyRGB)
            drawText("#\(prof.carNumber) \(prof.name) — \(prof.livery.teamName)", x: 162, y: y + 9, size: 15, bold: prof.isPlayer, color: (238, 238, 230))
        }
        drawText("SPACE: BACK TO MENU · F11: TRACK SELECT", x: width / 2 - 180, y: height - 48, size: 15, bold: true, color: (242, 212, 92))
    }

    // MARK: - Low-level Drawing Helpers

    private func drawPill(x: Int, y: Int, w: Int, h: Int, title: String, sub: String, titleColor: (UInt8, UInt8, UInt8) = (244, 244, 236)) {
        fillRectAlpha(x: x, y: y, w: w, h: h, color: (12, 20, 16), alpha: 192)
        drawBorder(x: x, y: y, w: w, h: h, color: (108, 128, 112), thick: 1)
        drawText(title, x: x + 12, y: y + 4, size: 14, bold: true, color: titleColor)
        drawText(sub, x: x + 12, y: y + 22, size: 11, bold: false, color: (212, 220, 208))
    }

    private func drawBanner(text: String, y: Int, bg: (UInt8, UInt8, UInt8), fg: (UInt8, UInt8, UInt8)) {
        let bw = max(240, text.count * 13 + 48)
        let bx = (width - bw) / 2
        fillRectAlpha(x: bx, y: y, w: bw, h: 38, color: bg, alpha: 222)
        drawBorder(x: bx, y: y, w: bw, h: 38, color: fg, thick: 2)
        drawText(text, x: bx + 24, y: y + 9, size: 17, bold: true, color: fg)
    }

    private func drawMenuCard(cx: Int, y: Int, w: Int, h: Int, lines: [String], accent: String) {
        let x = cx - w / 2
        fillRectAlpha(x: x, y: y, w: w, h: h, color: (10, 20, 14), alpha: 205)
        drawBorder(x: x, y: y, w: w, h: h, color: (242, 212, 92), thick: 2)
        for (i, l) in lines.enumerated() {
            drawText(l, x: x + 28, y: y + 18 + i * 24, size: 14, bold: false, color: (224, 228, 220))
        }
        drawText(accent, x: x + 28, y: y + h - 34, size: 16, bold: true, color: (242, 212, 92))
    }

    private func drawOutline(_ trk: TrackData, x: Int, y: Int, w: Int, h: Int, color: (UInt8, UInt8, UInt8)) {
        let sx = max(1, trk.maxX - trk.minX), sz = max(1, trk.maxZ - trk.minZ)
        let sc = min(Double(w) / sx, Double(h) / sz)
        let ox = Double(x) + Double(w) * 0.5 - (trk.minX + trk.maxX) * 0.5 * sc
        let oy = Double(y) + Double(h) * 0.5 + (trk.minZ + trk.maxZ) * 0.5 * sc
        for i in stride(from: 0, to: trk.count, by: 4) {
            let p0 = trk.points[i], p1 = trk.points[trk.wrapIndex(i + 4)]
            drawLine(x0: ox + p0.x * sc, y0: oy - p0.z * sc, x1: ox + p1.x * sc, y1: oy - p1.z * sc, color: color, thick: 2)
        }
    }

    private func drawGradientBG(top: (Double, Double, Double), bot: (Double, Double, Double)) {
        for y in 0..<height {
            let t = Double(y) / Double(max(1, height))
            let r = UInt8(top.0 + (bot.0 - top.0) * t)
            let g = UInt8(top.1 + (bot.1 - top.1) * t)
            let b = UInt8(top.2 + (bot.2 - top.2) * t)
            let row = y * width * 4
            for x in 0..<width {
                let i = row + x * 4
                rgba[i] = r; rgba[i + 1] = g; rgba[i + 2] = b; rgba[i + 3] = 255
            }
        }
    }

    @inline(__always)
    private func fillStrip(yTop: Double, yBot: Double, color: (UInt8, UInt8, UInt8)) {
        let y0 = max(0, Int(yTop)), y1 = min(height - 1, Int(yBot))
        if y1 < y0 { return }
        for y in y0...y1 {
            let row = y * width * 4
            for x in 0..<width {
                let i = row + x * 4
                rgba[i] = color.0; rgba[i + 1] = color.1; rgba[i + 2] = color.2; rgba[i + 3] = 255
            }
        }
    }

    private func fillQuad(x0L: Double, x0R: Double, y0: Double, x1L: Double, x1R: Double, y1: Double, color: (UInt8, UInt8, UInt8)) {
        let iy0 = max(0, Int(y0)), iy1 = min(height - 1, Int(y1))
        if iy1 < iy0 { return }
        let spanY = max(1.0, y1 - y0)
        for y in iy0...iy1 {
            let u = max(0.0, min(1.0, (Double(y) - y0) / spanY))
            let lx = max(0, Int(x0L + (x1L - x0L) * u))
            let rx = min(width - 1, Int(x0R + (x1R - x0R) * u))
            if rx < lx { continue }
            let row = y * width * 4
            for x in lx...rx {
                let i = row + x * 4
                rgba[i] = color.0; rgba[i + 1] = color.1; rgba[i + 2] = color.2; rgba[i + 3] = 255
            }
        }
    }

    private func fillQuadAlpha(x0L: Double, x0R: Double, y0: Double, x1L: Double, x1R: Double, y1: Double, color: (UInt8, UInt8, UInt8), alpha: UInt8) {
        let iy0 = max(0, Int(y0)), iy1 = min(height - 1, Int(y1))
        if iy1 < iy0 { return }
        let spanY = max(1.0, y1 - y0)
        let a = Int(alpha), ia = 255 - a
        for y in iy0...iy1 {
            let u = max(0.0, min(1.0, (Double(y) - y0) / spanY))
            let lx = max(0, Int(x0L + (x1L - x0L) * u))
            let rx = min(width - 1, Int(x0R + (x1R - x0R) * u))
            if rx < lx { continue }
            let row = y * width * 4
            for x in lx...rx {
                let i = row + x * 4
                rgba[i]     = UInt8((Int(rgba[i]) * ia + Int(color.0) * a) / 255)
                rgba[i + 1] = UInt8((Int(rgba[i + 1]) * ia + Int(color.1) * a) / 255)
                rgba[i + 2] = UInt8((Int(rgba[i + 2]) * ia + Int(color.2) * a) / 255)
            }
        }
    }

    private func fillRect(x: Int, y: Int, w: Int, h: Int, color: (UInt8, UInt8, UInt8)) {
        let x0 = max(0, x), y0 = max(0, y), x1 = min(width, x + w), y1 = min(height, y + h)
        if x1 <= x0 || y1 <= y0 { return }
        for py in y0..<y1 {
            let row = py * width * 4
            for px in x0..<x1 {
                let i = row + px * 4
                rgba[i] = color.0; rgba[i + 1] = color.1; rgba[i + 2] = color.2; rgba[i + 3] = 255
            }
        }
    }

    private func fillRectAlpha(x: Int, y: Int, w: Int, h: Int, color: (UInt8, UInt8, UInt8), alpha: UInt8) {
        let x0 = max(0, x), y0 = max(0, y), x1 = min(width, x + w), y1 = min(height, y + h)
        if x1 <= x0 || y1 <= y0 { return }
        let a = Int(alpha), ia = 255 - a
        for py in y0..<y1 {
            let row = py * width * 4
            for px in x0..<x1 {
                let i = row + px * 4
                rgba[i]     = UInt8((Int(rgba[i]) * ia + Int(color.0) * a) / 255)
                rgba[i + 1] = UInt8((Int(rgba[i + 1]) * ia + Int(color.1) * a) / 255)
                rgba[i + 2] = UInt8((Int(rgba[i + 2]) * ia + Int(color.2) * a) / 255)
            }
        }
    }

    private func drawBorder(x: Int, y: Int, w: Int, h: Int, color: (UInt8, UInt8, UInt8), thick: Int) {
        fillRect(x: x, y: y, w: w, h: thick, color: color)
        fillRect(x: x, y: y + h - thick, w: w, h: thick, color: color)
        fillRect(x: x, y: y, w: thick, h: h, color: color)
        fillRect(x: x + w - thick, y: y, w: thick, h: h, color: color)
    }

    private func fillEllipse(cx: Double, cy: Double, r: Double, color: (UInt8, UInt8, UInt8)) {
        fillEllipse(cx: cx, cy: cy, rx: r, ry: r, color: color)
    }

    private func fillEllipse(cx: Double, cy: Double, rx: Double, ry: Double, color: (UInt8, UInt8, UInt8)) {
        let x0 = max(0, Int(cx - rx)), x1 = min(width - 1, Int(cx + rx))
        let y0 = max(0, Int(cy - ry)), y1 = min(height - 1, Int(cy + ry))
        if x1 < x0 || y1 < y0 || rx < 0.5 || ry < 0.5 { return }
        let irx2 = 1.0 / (rx * rx), iry2 = 1.0 / (ry * ry)
        for y in y0...y1 {
            let dy = Double(y) - cy
            let ddy = dy * dy * iry2
            if ddy > 1.0 { continue }
            let row = y * width * 4
            for x in x0...x1 {
                let dx = Double(x) - cx
                if dx * dx * irx2 + ddy <= 1.0 {
                    let i = row + x * 4
                    rgba[i] = color.0; rgba[i + 1] = color.1; rgba[i + 2] = color.2; rgba[i + 3] = 255
                }
            }
        }
    }

    private func fillEllipseOutline(cx: Double, cy: Double, r: Double, color: (UInt8, UInt8, UInt8), thick: Double = 2) {
        let x0 = max(0, Int(cx - r - thick)), x1 = min(width - 1, Int(cx + r + thick))
        let y0 = max(0, Int(cy - r - thick)), y1 = min(height - 1, Int(cy + r + thick))
        let rIn2 = (r - thick * 0.5) * (r - thick * 0.5)
        let rOut2 = (r + thick * 0.5) * (r + thick * 0.5)
        for y in y0...y1 {
            let dy = Double(y) - cy
            let row = y * width * 4
            for x in x0...x1 {
                let dx = Double(x) - cx
                let d2 = dx * dx + dy * dy
                if d2 >= rIn2 && d2 <= rOut2 {
                    let i = row + x * 4
                    rgba[i] = color.0; rgba[i + 1] = color.1; rgba[i + 2] = color.2; rgba[i + 3] = 255
                }
            }
        }
    }

    private func drawLine(x0: Double, y0: Double, x1: Double, y1: Double, color: (UInt8, UInt8, UInt8), thick: Int = 1) {
        let dx = x1 - x0, dy = y1 - y0
        let steps = max(1, Int(max(abs(dx), abs(dy))))
        let hw = thick / 2
        for s in 0...steps {
            let u = Double(s) / Double(steps)
            let px = Int(x0 + dx * u), py = Int(y0 + dy * u)
            if thick <= 1 {
                if px >= 0 && px < width && py >= 0 && py < height {
                    let i = (py * width + px) * 4
                    rgba[i] = color.0; rgba[i + 1] = color.1; rgba[i + 2] = color.2; rgba[i + 3] = 255
                }
            } else {
                fillRect(x: px - hw, y: py - hw, w: thick, h: thick, color: color)
            }
        }
    }

    private func blitSprite(_ sp: SpriteImage, cx: Double, bottomY: Double, scale: Double) {
        let dw = Int(Double(sp.width) * scale)
        let dh = Int(Double(sp.height) * scale)
        if dw <= 1 || dh <= 1 { return }
        let x0 = Int(cx - Double(dw) * 0.5)
        let y0 = Int(bottomY - Double(dh))
        let rx0 = max(0, x0), ry0 = max(0, y0)
        let rx1 = min(width, x0 + dw), ry1 = min(height, y0 + dh)
        if rx1 <= rx0 || ry1 <= ry0 { return }
        let invScale = 1.0 / scale
        for dy in ry0..<ry1 {
            let sy = min(sp.height - 1, Int(Double(dy - y0) * invScale))
            let sRow = sy * sp.width * 4
            let dRow = dy * width * 4
            for dx in rx0..<rx1 {
                let sx = min(sp.width - 1, Int(Double(dx - x0) * invScale))
                let si = sRow + sx * 4
                let a = Int(sp.pixels[si + 3])
                if a == 0 { continue }
                let di = dRow + dx * 4
                if a >= 254 {
                    rgba[di] = sp.pixels[si]; rgba[di + 1] = sp.pixels[si + 1]; rgba[di + 2] = sp.pixels[si + 2]; rgba[di + 3] = 255
                } else {
                    let ia = 255 - a
                    rgba[di]     = UInt8((Int(rgba[di]) * ia + Int(sp.pixels[si]) * a) / 255)
                    rgba[di + 1] = UInt8((Int(rgba[di + 1]) * ia + Int(sp.pixels[si + 1]) * a) / 255)
                    rgba[di + 2] = UInt8((Int(rgba[di + 2]) * ia + Int(sp.pixels[si + 2]) * a) / 255)
                }
            }
        }
    }

    private func blitCover(_ sp: SpriteImage) {
        let sc = max(Double(width) / Double(sp.width), Double(height) / Double(sp.height))
        let dw = Double(sp.width) * sc, dh = Double(sp.height) * sc
        let ox = (Double(width) - dw) * 0.5, oy = (Double(height) - dh) * 0.5
        for y in 0..<height {
            let sy = max(0, min(sp.height - 1, Int((Double(y) - oy) / sc)))
            let sRow = sy * sp.width * 4
            let dRow = y * width * 4
            for x in 0..<width {
                let sx = max(0, min(sp.width - 1, Int((Double(x) - ox) / sc)))
                let si = sRow + sx * 4
                let di = dRow + x * 4
                rgba[di] = sp.pixels[si]; rgba[di + 1] = sp.pixels[si + 1]; rgba[di + 2] = sp.pixels[si + 2]; rgba[di + 3] = 255
            }
        }
    }

    private func blitRotated(_ sp: SpriteImage, cx: Double, cy: Double, size: Double, angle: Double) {
        let half = size * 0.5
        let x0 = max(0, Int(cx - half)), x1 = min(width - 1, Int(cx + half))
        let y0 = max(0, Int(cy - half)), y1 = min(height - 1, Int(cy + half))
        let c = cos(-angle), s = sin(-angle)
        let inv = Double(sp.width) / size
        let scx = Double(sp.width) * 0.5, scy = Double(sp.height) * 0.5
        for y in y0...y1 {
            let dy = Double(y) - cy
            let dRow = y * width * 4
            for x in x0...x1 {
                let dx = Double(x) - cx
                let sx = Int((dx * c - dy * s) * inv + scx)
                let sy = Int((dx * s + dy * c) * inv + scy)
                if sx < 0 || sx >= sp.width || sy < 0 || sy >= sp.height { continue }
                let si = (sy * sp.width + sx) * 4
                let a = Int(sp.pixels[si + 3])
                if a == 0 { continue }
                let di = dRow + x * 4
                let ia = 255 - a
                rgba[di]     = UInt8((Int(rgba[di]) * ia + Int(sp.pixels[si]) * a) / 255)
                rgba[di + 1] = UInt8((Int(rgba[di + 1]) * ia + Int(sp.pixels[si + 1]) * a) / 255)
                rgba[di + 2] = UInt8((Int(rgba[di + 2]) * ia + Int(sp.pixels[si + 2]) * a) / 255)
            }
        }
    }

    /// Crisp CoreText rendering directly into the RGBA buffer (bottom-up CGContext flip handled cleanly).
    private func drawText(_ text: String, x: Int, y: Int, size: CGFloat, bold: Bool, color: (UInt8, UInt8, UInt8)) {
        guard !text.isEmpty else { return }
        let cs = CGColorSpaceCreateDeviceRGB()
        let lineH = Int(ceil(size * 1.45))
        let maxW = max(16, min(width - x, Int(Double(text.count) * Double(size) * 0.9 + 24)))
        guard x < width, y < height, x + maxW > 0, y + lineH > 0 else { return }
        let clampedY = max(0, y)
        let drawH = min(height - clampedY, lineH)
        let drawX = max(0, x)
        let drawW = min(width - drawX, maxW)
        guard drawW > 0, drawH > 0 else { return }

        rgba.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            let ptr = base.advanced(by: clampedY * width * 4 + drawX * 4)
            guard let ctx = CGContext(
                data: ptr, width: drawW, height: drawH, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return }
            let font = CTFontCreateWithName((bold ? "HelveticaNeue-CondensedBold" : "HelveticaNeue-Medium") as CFString, size, nil)
            let cgCol = CGColor(red: CGFloat(color.0) / 255.0, green: CGFloat(color.1) / 255.0, blue: CGFloat(color.2) / 255.0, alpha: 1.0)
            let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: cgCol]
            let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            ctx.textPosition = CGPoint(x: 0, y: CGFloat(drawH) - size * 1.08)
            CTLineDraw(ctLine, ctx)
        }
    }
}
