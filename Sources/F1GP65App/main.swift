import AppKit
import AVFoundation
import BBCAppShell
import BBCController
import BBCFrame
import CoreHaptics
import F1GP65Core
import GameController
import ImageIO
import Metal
import MetalKit
import UniformTypeIdentifiers

// MARK: - CLI Snapshot Helper

private func savePNG(_ rgba: [UInt8], width: Int, height: Int, to url: URL) throws {
    let cs = CGColorSpaceCreateDeviceRGB()
    var copy = rgba
    guard let ctx = CGContext(
        data: &copy, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ), let img = ctx.makeImage(),
       let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { return }
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}

if let idx = CommandLine.arguments.firstIndex(of: "--snapshot"), idx + 1 < CommandLine.arguments.count {
    let outDir = URL(fileURLWithPath: CommandLine.arguments[idx + 1])
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let sim = GameSim()
    guard let metal = MetalRenderer() else {
        fputs("Failed to initialize MetalRenderer\n", stderr)
        exit(1)
    }

    func snap(_ name: String, _ mode: CameraMode = .cockpit, _ t: Double = 4.0) {
        metal.cameraMode = mode
        if let rgba = metal.renderOffscreen(sim: sim, width: 1024, height: 768, now: t) {
            try? savePNG(rgba, width: 1024, height: 768, to: outDir.appendingPathComponent("\(name).png"))
            print("Saved \(name).png (Metal 3D)")
        }
    }

    // Close-up front 3/4 view of the rebuilt nose, hollow oval intake, sealed cowl & swept screen
    sim.screen = .title; snap("01_title")
    if let rgba = metal.renderOffscreen(sim: sim, width: 1280, height: 720, now: 4.0) {
        try? savePNG(rgba, width: 1280, height: 720, to: outDir.appendingPathComponent("01_title_wide.png"))
        print("Saved 01_title_wide.png (1280x720)")
    }
    sim.screen = .pits; sim.pitSliderIndex = 0
    if let rgba = metal.renderOffscreen(sim: sim, width: 1440, height: 810, now: 4.0) {
        try? savePNG(rgba, width: 1440, height: 810, to: outDir.appendingPathComponent("02_pits_wide.png"))
        print("Saved 02_pits_wide.png (1440x810)")
    }
    // Render standalone BRG & Brass shortcut bar PNGs (menu and racing states)
    for (name, onTrack) in [("10_shortcut_bar_menu.png", false), ("11_shortcut_bar_racing.png", true)] {
        if onTrack { sim.loadTrack(.silverstone65); sim.startPractice(demo: false) }
        else { sim.screen = .title }
        let bar = StripBarView(frame: NSRect(x: 0, y: 0, width: 1280, height: 50))
        let bw = 1280, bh = 50
        let cs = CGColorSpaceCreateDeviceRGB()
        var buf = [UInt8](repeating: 0, count: bw * bh * 4)
        if let cg = CGContext(data: &buf, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw * 4,
                              space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) {
            cg.translateBy(x: 0, y: CGFloat(bh)); cg.scaleBy(x: 1, y: -1)
            bar.drawItems(AppStrip.items(sim: sim, hasController: true, joystick: true, fullScreen: false), in: cg, bounds: CGRect(x: 0, y: 0, width: bw, height: bh))
            try? savePNG(buf, width: bw, height: bh, to: outDir.appendingPathComponent(name))
            print("Saved \(name)")
        }
    }
    sim.loadTrack(.silverstone65)
    sim.startPractice(demo: true)
    for _ in 0..<260 { sim.tick(frameDT: 1.0 / 60.0, rawInput: DriverInput()) }
    snap("03_silverstone_cockpit", .cockpit)
    if let rgba = metal.renderOffscreen(sim: sim, width: 1600, height: 900, now: 4.0) {
        try? savePNG(rgba, width: 1600, height: 900, to: outDir.appendingPathComponent("03_silverstone_cockpit_wide.png"))
        print("Saved 03_silverstone_cockpit_wide.png (1600x900)")
    }
    sim.screen = .tracks; sim.menuCursor = 2
    if let rgba = metal.renderOffscreen(sim: sim, width: 1280, height: 768, now: 4.0) {
        try? savePNG(rgba, width: 1280, height: 768, to: outDir.appendingPathComponent("04_tracks_menu.png"))
        print("Saved 04_tracks_menu.png (1280x768)")
    }
    if let rgba = metal.renderOffscreen(sim: sim, width: 1600, height: 900, now: 4.0) {
        try? savePNG(rgba, width: 1600, height: 900, to: outDir.appendingPathComponent("04_tracks_menu_wide.png"))
        print("Saved 04_tracks_menu_wide.png (1600x900)")
    }
    // Snap all 4 clean-room circuits with distinct period lighting, fences, stands & trees
    sim.loadTrack(.silverstone65)
    sim.startPractice(demo: false)
    Lotus33Physics.place(&sim.player, on: sim.track, index: 0, latOffset: 0.0)
    sim.player.engineRunning = true; sim.player.gear = 4; sim.player.vz = 42; sim.player.rpm = 7800
    metal.cameraMode = .cockpit
    if let rgba = metal.renderOffscreen(sim: sim, width: 1440, height: 810, now: 4.0) {
        try? savePNG(rgba, width: 1440, height: 810, to: outDir.appendingPathComponent("05_silverstone65.png"))
        print("Saved 05_silverstone65.png (1440x810)")
    }
    metal.cameraMode = .chase
    if let rgba = metal.renderOffscreen(sim: sim, width: 1440, height: 810, now: 4.0) {
        try? savePNG(rgba, width: 1440, height: 810, to: outDir.appendingPathComponent("06_silverstone65_chase.png"))
        print("Saved 06_silverstone65_chase.png (1440x810)")
    }
    // Brands Hatch 64 — Surtees looking across Kentish valley + mirror check with 2 rivals right behind!
    sim.loadTrack(.brandsHatch64)
    sim.startQualifying()
    let surteesIdx = Int(Double(sim.track.count) * 0.365)
    Lotus33Physics.place(&sim.player, on: sim.track, index: surteesIdx, latOffset: -1.2)
    sim.player.engineRunning = true; sim.player.gear = 3; sim.player.vz = 28; sim.player.rpm = 7000
    let behindIdx = sim.track.wrapIndex(surteesIdx - 4)
    let bp = sim.track.sample(index: behindIdx, t: 0)
    sim.rivals[0].x = bp.x + bp.rx * 1.4; sim.rivals[0].y = bp.y; sim.rivals[0].z = bp.z + bp.rz * 1.4
    sim.rivals[0].yaw = atan2(bp.tx, bp.tz); sim.rivals[0].retired = false
    let bp2 = sim.track.sample(index: sim.track.wrapIndex(surteesIdx - 6), t: 0)
    sim.rivals[1].x = bp2.x - bp2.rx * 2.2; sim.rivals[1].y = bp2.y; sim.rivals[1].z = bp2.z - bp2.rz * 2.2
    sim.rivals[1].yaw = atan2(bp2.tx, bp2.tz); sim.rivals[1].retired = false
    metal.cameraMode = .cockpit
    if let rgba = metal.renderOffscreen(sim: sim, width: 1440, height: 810, now: 4.0) {
        try? savePNG(rgba, width: 1440, height: 810, to: outDir.appendingPathComponent("07_brands64_surtees_mirrors.png"))
        print("Saved 07_brands64_surtees_mirrors.png (1440x810)")
    }
    // Oulton Park 63 — white Cheshire estate railings, morning light, red-brick gabled stands
    sim.loadTrack(.oultonPark63)
    sim.startPractice(demo: false)
    Lotus33Physics.place(&sim.player, on: sim.track, index: 0, latOffset: 0.0)
    sim.player.engineRunning = true; sim.player.gear = 3; sim.player.vz = 32; sim.player.rpm = 7200
    if let rgba = metal.renderOffscreen(sim: sim, width: 1440, height: 810, now: 4.0) {
        try? savePNG(rgba, width: 1440, height: 810, to: outDir.appendingPathComponent("08_oulton63.png"))
        print("Saved 08_oulton63.png (1440x810)")
    }
    // Snetterton 63 — cool East Anglian overcast/silver sun, concrete airfield posts, steel hangar pits
    sim.loadTrack(.snetterton63)
    sim.startPractice(demo: false)
    Lotus33Physics.place(&sim.player, on: sim.track, index: 0, latOffset: 0.0)
    sim.player.engineRunning = true; sim.player.gear = 4; sim.player.vz = 40; sim.player.rpm = 7500
    if let rgba = metal.renderOffscreen(sim: sim, width: 1440, height: 810, now: 4.0) {
        try? savePNG(rgba, width: 1440, height: 810, to: outDir.appendingPathComponent("09_snetterton63.png"))
        print("Saved 09_snetterton63.png (1440x810)")
    }
    // Ultrawide cockpit snapshot verifying larger dashboard fills steering wheel arch cleanly
    if let rgba = metal.renderOffscreen(sim: sim, width: 2100, height: 700, now: 4.0) {
        try? savePNG(rgba, width: 2100, height: 700, to: outDir.appendingPathComponent("12_ultrawide_dash.png"))
        print("Saved 12_ultrawide_dash.png (2100x700)")
    }
    // Full-height staggered Starting Grid snapshot with real qualifying times
    sim.loadTrack(.silverstone65)
    sim.startQualifying()
    for _ in 0..<(60 * 25) { sim.tick(frameDT: 1.0 / 60.0, rawInput: DriverInput()) }
    sim.finishQualifyingAndShowGrid()
    if let rgba = metal.renderOffscreen(sim: sim, width: 1440, height: 900, now: 4.0) {
        try? savePNG(rgba, width: 1440, height: 900, to: outDir.appendingPathComponent("13_starting_grid.png"))
        print("Saved 13_starting_grid.png (1440x900)")
    }
    exit(0)
}

// MARK: - Audio Engine

final class AudioOutput {
    private let engine = AVAudioEngine()
    private let playerVoice = V8PulseEngine(pitchScale: 1.0)
    private let rivalMix = RivalV8Mix()
    private let lock = NSLock()
    private var sourceNode: AVAudioSourceNode?
    private var enabled = true

    func start() {
        let fmt = engine.outputNode.inputFormat(forBus: 0)
        let sr = fmt.sampleRate > 0 ? fmt.sampleRate : 44100.0
        guard let outFmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2) else { return }

        let node = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            guard abl.count >= 2,
                  let lPtr = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let rPtr = abl[1].mData?.assumingMemoryBound(to: Float.self)
            else { return noErr }

            self.lock.lock()
            let on = self.enabled
            for i in 0..<frames {
                if on {
                    let me = self.playerVoice.nextSample(sr)
                    let (rl, rr) = self.rivalMix.nextStereo(sr)
                    lPtr[i] = max(-1, min(1, me * 0.72 + rl))
                    rPtr[i] = max(-1, min(1, me * 0.72 + rr))
                } else {
                    lPtr[i] = 0; rPtr[i] = 0
                }
            }
            self.lock.unlock()
            return noErr
        }
        sourceNode = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: outFmt)
        try? engine.start()
    }

    func update(sim: GameSim) {
        lock.lock()
        enabled = sim.soundOn
        let active = sim.soundOn && sim.screen == .racing && !sim.paused
        playerVoice.active = active
        playerVoice.starterOn = active && sim.player.starterCranking
        playerVoice.targetRPM = sim.player.engineRunning ? sim.player.rpm : 0
        playerVoice.targetThrottle = sim.player.throttleApplied

        if active && (sim.phase == .qualifying || sim.phase == .race) {
            let p = sim.player
            let cosY = cos(p.yaw), sinY = sin(p.yaw)
            let rx = cosY, rz = -sinY
            let fx = sinY, fz = cosY
            let list = sim.rivals.compactMap { r -> (dist: Double, pan: Double, rpm: Double, throttle: Double, pitch: Double, relSpeed: Double)? in
                guard !r.retired else { return nil }
                let dx = r.x - p.x, dz = r.z - p.z
                let dist = hypot(dx, dz)
                guard dist < 140.0 else { return nil }
                let pan = max(-1, min(1, (dx * rx + dz * rz) / max(4.0, dist)))
                let relFwd = ((r.speed * sin(r.yaw) - p.vz * fx) * dx + (r.speed * cos(r.yaw) - p.vz * fz) * dz) / max(1.0, dist)
                return (dist, pan, r.estRPM, 0.85, r.profile.livery.engineCharacter, relFwd)
            }
            rivalMix.update(cars: list, active: true)
        } else {
            rivalMix.update(cars: [], active: false)
        }
        lock.unlock()
    }
}

// MARK: - Rumble Helper

private let sharedControllerMonitor = BBCControllerMonitor()

final class PadRumble {
    private var lastKnockTime: Double = 0
    private var lastHumTime: Double = 0

    func play(_ out: RumbleOutput, now: Double = CACurrentMediaTime()) {
        guard sharedControllerMonitor.hasController else { return }

        // Pure one-shot CoreHaptics pattern players via BBCControllerMonitor.playRumble —
        // proven reliable on real PS5 DualSense over macOS (never uses looping CHHapticAdvancedPatternPlayer,
        // which can silently stall the DualSense haptic engine).
        if out.knock > 0.14 && (now - lastKnockTime) > 0.085 {
            lastKnockTime = now
            lastHumTime = now
            let k = min(1.0, out.knock)
            sharedControllerMonitor.playRumble(
                impactIntensity: k,
                impactSharpness: max(0.55, min(0.95, out.sharp > 0 ? out.sharp : 0.78)),
                continuousIntensity: min(1.0, max(out.continuous, k * 0.78)),
                continuousSharpness: max(0.18, min(0.75, out.sharp)),
                duration: 0.12,
                decayTail: true
            )
            return
        }

        let hum = max(0, min(1, out.continuous))
        if hum >= 0.06 && (now - lastHumTime) > 0.095 {
            lastHumTime = now
            let sharp = max(0.16, min(0.78, out.sharp))
            sharedControllerMonitor.playRumble(
                impactIntensity: min(0.55, hum * (sharp > 0.40 ? 0.45 : 0.25)),
                impactSharpness: sharp,
                continuousIntensity: hum,
                continuousSharpness: min(0.55, sharp),
                duration: 0.125,
                decayTail: false
            )
        }
    }
}

// MARK: - British Racing Green & Brass Shortcut Bar

final class StripBarView: NSView {
    weak var app: AppDelegate?
    override var isFlipped: Bool { true }
    private var hoverIndex: Int? = nil

    private func itemRects(_ items: [ShortcutItem], in bounds: CGRect) -> [CGRect] {
        guard !items.isEmpty else { return [] }
        let padX: CGFloat = 10
        let gap: CGFloat = 6
        let usableW = max(1, bounds.width - padX * 2 - gap * CGFloat(items.count - 1))
        let itemW = usableW / CGFloat(items.count)
        let h = max(1, bounds.height - 10)
        return (0..<items.count).map { i in
            CGRect(x: padX + CGFloat(i) * (itemW + gap), y: 5, width: itemW, height: h)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let app, let ctx = NSGraphicsContext.current?.cgContext else { return }
        drawItems(app.currentShortcutItems(), in: ctx, bounds: bounds)
    }

    func drawItems(_ items: [ShortcutItem], in ctx: CGContext, bounds: CGRect) {
        let rects = itemRects(items, in: bounds)

        // Deep British Racing Green gradient bar with thin brushed-brass lower trim
        let barCol = CGColor(red: 0.032, green: 0.095, blue: 0.056, alpha: 1)
        ctx.setFillColor(barCol)
        ctx.fill(bounds)
        ctx.setFillColor(CGColor(red: 0.78, green: 0.66, blue: 0.28, alpha: 0.72))
        ctx.fill(CGRect(x: 0, y: bounds.height - 1.5, width: bounds.width, height: 1.5))

        for (i, item) in items.enumerated() {
            let r = rects[i]
            let isHover = (hoverIndex == i && item.enabled)
            let fill: CGColor
            let stroke: CGColor
            if !item.enabled {
                fill = CGColor(red: 0.05, green: 0.08, blue: 0.06, alpha: 0.55)
                stroke = CGColor(red: 0.22, green: 0.30, blue: 0.24, alpha: 0.38)
            } else if item.active {
                fill = CGColor(red: 0.11, green: 0.32, blue: 0.17, alpha: 0.96)
                stroke = CGColor(red: 0.94, green: 0.80, blue: 0.34, alpha: 0.95)
            } else if isHover {
                fill = CGColor(red: 0.09, green: 0.22, blue: 0.13, alpha: 0.96)
                stroke = CGColor(red: 0.84, green: 0.74, blue: 0.38, alpha: 0.75)
            } else {
                fill = CGColor(red: 0.055, green: 0.135, blue: 0.082, alpha: 0.92)
                stroke = CGColor(red: 0.42, green: 0.50, blue: 0.38, alpha: 0.52)
            }
            let p = CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.setFillColor(fill); ctx.addPath(p); ctx.fillPath()
            ctx.setStrokeColor(stroke); ctx.setLineWidth(item.active ? 1.5 : 1.0); ctx.addPath(p); ctx.strokePath()

            let alpha: CGFloat = item.enabled ? 1.0 : 0.38
            let badgeCol = item.active
                ? NSColor(red: 0.98, green: 0.84, blue: 0.32, alpha: alpha)
                : NSColor(red: 0.90, green: 0.88, blue: 0.80, alpha: alpha)
            let titleCol = item.active
                ? NSColor(red: 1.0, green: 0.97, blue: 0.86, alpha: alpha)
                : NSColor(red: 0.78, green: 0.86, blue: 0.79, alpha: alpha)
            let statCol = NSColor(red: 0.95, green: 0.82, blue: 0.34, alpha: alpha)

            // Keycap pill at top of button
            let badgeFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 9.5, nil)
            let bAttr = CFAttributedStringCreate(nil, item.keyBadge as CFString, [kCTFontAttributeName: badgeFont, kCTForegroundColorAttributeName: badgeCol.cgColor] as CFDictionary)!
            let bLine = CTLineCreateWithAttributedString(bAttr)
            let bW = CGFloat(CTLineGetTypographicBounds(bLine, nil, nil, nil))
            let kw = min(r.width - 8, max(24, bW + 10))
            let kRect = CGRect(x: r.midX - kw * 0.5, y: r.minY + 3.5, width: kw, height: 14)
            let kp = CGPath(roundedRect: kRect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
            ctx.setFillColor(CGColor(red: 0.02, green: 0.05, blue: 0.03, alpha: item.enabled ? 0.75 : 0.35))
            ctx.addPath(kp); ctx.fillPath()
            ctx.setStrokeColor(badgeCol.withAlphaComponent(item.active ? 0.75 : 0.32).cgColor)
            ctx.setLineWidth(0.75); ctx.addPath(kp); ctx.strokePath()

            func drawCtr(_ line: CTLine, cx: CGFloat, baseY: CGFloat) {
                let lw = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                ctx.saveGState()
                ctx.translateBy(x: cx - lw * 0.5, y: baseY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.textPosition = .zero
                CTLineDraw(line, ctx)
                ctx.restoreGState()
            }
            drawCtr(bLine, cx: r.midX, baseY: kRect.minY + 10.5)

            let mainText = item.status.isEmpty ? item.title : "\(item.title)"
            let tFont = CTFontCreateWithName("HelveticaNeue-CondensedBold" as CFString, 10.0, nil)
            let tAttr = CFAttributedStringCreate(nil, mainText as CFString, [kCTFontAttributeName: tFont, kCTForegroundColorAttributeName: titleCol.cgColor] as CFDictionary)!
            let tLine = CTLineCreateWithAttributedString(tAttr)
            if item.status.isEmpty {
                drawCtr(tLine, cx: r.midX, baseY: r.minY + 31.5)
            } else {
                drawCtr(tLine, cx: r.midX, baseY: r.minY + 27.5)
                let sFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 8.2, nil)
                let sAttr = CFAttributedStringCreate(nil, item.status as CFString, [kCTFontAttributeName: sFont, kCTForegroundColorAttributeName: statCol.cgColor] as CFDictionary)!
                let sLine = CTLineCreateWithAttributedString(sAttr)
                drawCtr(sLine, cx: r.midX, baseY: r.minY + 37.5)
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        guard let app else { return }
        let p = convert(event.locationInWindow, from: nil)
        let rects = itemRects(app.currentShortcutItems(), in: bounds)
        let next = rects.firstIndex { $0.contains(p) }
        if next != hoverIndex { hoverIndex = next; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverIndex != nil { hoverIndex = nil; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        guard let app else { return }
        let p = convert(event.locationInWindow, from: nil)
        let items = app.currentShortcutItems()
        let rects = itemRects(items, in: bounds)
        if let idx = rects.firstIndex(where: { $0.contains(p) }), items[idx].enabled {
            app.performShortcut(items[idx].action)
        }
    }
}

final class RootContainerView: NSView {
    var mtkView: NSView?
    var stripView: NSView?

    override func layout() {
        super.layout()
        guard let mtkView, let stripView else { return }
        let stripH: CGFloat = 50.0
        stripView.frame = NSRect(x: 0, y: 0, width: bounds.width, height: stripH)
        mtkView.frame = NSRect(x: 0, y: stripH, width: bounds.width, height: max(1, bounds.height - stripH))
    }
}

final class MetalGameView: MTKView {
    weak var app: AppDelegate?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { super.keyDown(with: event); return }
        app?.handleKeyDown(event)
    }

    override func keyUp(with event: NSEvent) {
        app?.handleKeyUp(event.keyCode)
    }
}

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate, MTKViewDelegate {
    private var window: NSWindow!
    private var mtkView: MetalGameView!
    private var stripView: StripBarView!
    private var metalRenderer: MetalRenderer!
    private var depthTex: MTLTexture?
    private let sim = GameSim()
    private let audio = AudioOutput()
    private let rumble = PadRumble()
    private var lastTime = CACurrentMediaTime()

    private var heldKeys = Set<UInt16>()
    private var pendingShiftUp = false
    private var pendingShiftDown = false
    private var pendingStarterPulse: Double = 0
    private var joystickMode = false
    private var userChoseInputMode = false

    // Controller edge tracking (so buttons fire once per press, not 60x/sec)
    private var padPrevGearUp = false
    private var padPrevGearDown = false
    private var padPrevConfirm = false
    private var padPrevBack = false
    private var padPrevPause = false
    private var padPrevCam = false
    private var padPrevUp = false
    private var padPrevDown = false
    private var padPrevLeft = false
    private var padPrevRight = false
    private var padRepeatTimer = 0.0
    private var padHadController = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenus()
        guard let mr = MetalRenderer() else {
            let alert = NSAlert()
            alert.messageText = "Metal 3D unavailable on this Mac."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        metalRenderer = mr

        // Sensible widescreen 16:9 default window (free to resize to any aspect ratio!)
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var w = min(1280.0, screenFrame.width * 0.78)
        var h = w * (9.0 / 16.0)
        if h > screenFrame.height * 0.82 {
            h = screenFrame.height * 0.82
            w = h * (16.0 / 9.0)
        }
        let rect = NSRect(x: screenFrame.midX - w * 0.5, y: screenFrame.midY - h * 0.5, width: w, height: h)

        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "F1 GP 65 — Historic Grand Prix Simulator"
        window.minSize = NSSize(width: 800, height: 480)

        let container = RootContainerView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        container.autoresizingMask = [.width, .height]
        let stripH = round(min(68.0, h * (64.0 / 832.0)))

        mtkView = MetalGameView(frame: NSRect(x: 0, y: stripH, width: w, height: h - stripH), device: mr.device)
        mtkView.app = self
        mtkView.delegate = self
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.preferredFramesPerSecond = 60
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false

        stripView = StripBarView(frame: NSRect(x: 0, y: 0, width: w, height: stripH))
        stripView.app = self

        container.mtkView = mtkView
        container.stripView = stripView
        container.addSubview(mtkView)
        container.addSubview(stripView)
        container.layout()
        window.contentView = container
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(mtkView)

        sharedControllerMonitor.refreshController()
        audio.start()
        lastTime = CACurrentMediaTime()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func setupMenus() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About F1 GP 65", action: #selector(menuAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit F1 GP 65", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let gameItem = NSMenuItem()
        let gameMenu = NSMenu(title: "Game")
        gameMenu.addItem(withTitle: "Toggle Camera (Cockpit / Chase)", action: #selector(menuCamera), keyEquivalent: "v")
        gameMenu.addItem(withTitle: "Change Track", action: #selector(menuTracks), keyEquivalent: "t")
        gameMenu.addItem(withTitle: "Toggle Full Screen", action: #selector(menuFullScreen), keyEquivalent: "f")
        gameItem.submenu = gameMenu
        main.addItem(gameItem)
        NSApp.mainMenu = main
    }

    @objc private func menuAbout() {
        let text = NSMutableAttributedString(
            string: "Standalone mid-1960s Formula 1 simulator (Apple Metal 3D PBR).\n\n"
                + "Source code licensed under the MIT License.\n"
                + "Circuit geometries & building positions derived from OpenStreetMap data\n"
                + "(© OpenStreetMap contributors, ODbL).\n",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor]
        )
        let link = NSAttributedString(
            string: "https://www.openstreetmap.org/copyright",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .link: URL(string: "https://www.openstreetmap.org/copyright")!,
            ]
        )
        text.append(link)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: text])
    }

    @objc private func menuCamera() { metalRenderer.cameraMode = metalRenderer.cameraMode == .cockpit ? .chase : .cockpit }
    @objc private func menuTracks() { pressFunctionKey(11) }
    @objc private func menuFullScreen() { window.toggleFullScreen(nil) }

    private var hasController: Bool { !GCController.controllers().isEmpty }

    func currentShortcutItems() -> [ShortcutItem] {
        AppStrip.items(sim: sim, hasController: hasController, joystick: joystickMode, fullScreen: window.styleMask.contains(.fullScreen))
    }

    func performShortcut(_ action: ShortcutAction) {
        switch action {
        case .playOrResume: pressFunctionKey(1)
        case .pause: pressFunctionKey(2)
        case .sound: pressFunctionKey(3)
        case .pits: pressFunctionKey(4)
        case .racingLine: pressFunctionKey(5)
        case .trackMap: pressFunctionKey(6)
        case .demo: pressFunctionKey(7)
        case .controlMode: pressFunctionKey(8)
        case .endOrRetire: pressFunctionKey(9)
        case .fullScreen: pressFunctionKey(10)
        case .tracks: pressFunctionKey(11)
        case .cleanHUD: pressFunctionKey(12)
        case .camera: menuCamera()
        case .starter: pendingStarterPulse = 0.85
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        let w = max(1, Int(size.width)), h = max(1, Int(size.height))
        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
        dd.usage = [.renderTarget]
        dd.storageMode = .private
        depthTex = metalRenderer.device.makeTexture(descriptor: dd)
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0.0, now - lastTime))
        lastTime = now

        sharedControllerMonitor.refreshController()
        let connected = hasController
        if connected && !padHadController && !userChoseInputMode {
            joystickMode = true
        } else if !connected && joystickMode {
            joystickMode = false
            if sim.screen == .racing && !sim.paused && !sim.demoActive {
                sim.paused = true
            }
        }
        padHadController = connected

        pollControllerButtons(dt: dt)

        var input = gatherInput()
        input.shiftUp = pendingShiftUp; pendingShiftUp = false
        input.shiftDown = pendingShiftDown; pendingShiftDown = false
        if pendingStarterPulse > 0 {
            input.starter = true
            pendingStarterPulse = max(0, pendingStarterPulse - dt)
        }

        sim.tick(frameDT: dt, rawInput: input)
        audio.update(sim: sim)
        if joystickMode && sim.screen == .racing && !sim.paused && !sim.demoActive {
            rumble.play(sim.playerRumble, now: now)
        } else {
            rumble.play(RumbleOutput(), now: now)
        }

        guard let drawable = view.currentDrawable,
              let cmd = metalRenderer.commandQueue.makeCommandBuffer()
        else { return }
        let tex = drawable.texture
        if depthTex == nil || depthTex!.width != tex.width || depthTex!.height != tex.height {
            mtkView(view, drawableSizeWillChange: CGSize(width: tex.width, height: tex.height))
        }
        if let dTex = depthTex {
            metalRenderer.encodeFrame(sim: sim, target: tex, depthTex: dTex, width: tex.width, height: tex.height, now: now, cmd: cmd)
        }
        cmd.present(drawable)
        cmd.commit()
        stripView.needsDisplay = true
    }

    private func pollControllerButtons(dt: Double) {
        guard let pad = GCController.controllers().first?.extendedGamepad else {
            padPrevGearUp = false; padPrevGearDown = false
            padPrevConfirm = false; padPrevBack = false; padPrevPause = false
            padPrevUp = false; padPrevDown = false; padPrevLeft = false; padPrevRight = false
            padRepeatTimer = 0
            return
        }

        // Gear shifts (R1/RB or Circle/B = up, L1/LB or Square/X = down)
        let gUp = pad.rightShoulder.isPressed || pad.buttonB.isPressed
        let gDown = pad.leftShoulder.isPressed || pad.buttonX.isPressed
        let confirm = pad.buttonA.isPressed
        let back = pad.buttonB.isPressed
        let pauseBtn = pad.buttonMenu.isPressed

        // Menu/setup navigation via D-pad or left stick
        let stickX = pad.leftThumbstick.xAxis.value
        let stickY = pad.leftThumbstick.yAxis.value
        let up = pad.dpad.up.isPressed || stickY > 0.65
        let down = pad.dpad.down.isPressed || stickY < -0.65
        let left = pad.dpad.left.isPressed || stickX < -0.65
        let right = pad.dpad.right.isPressed || stickX > 0.65

        if sim.screen == .racing {
            if gUp && !padPrevGearUp { pendingShiftUp = true }
            if gDown && !padPrevGearDown { pendingShiftDown = true }
            if pauseBtn && !padPrevPause && !sim.demoActive { sim.paused.toggle() }
            if sim.paused && confirm && !padPrevConfirm { sim.paused = false }
            if up && !padPrevUp && sim.phase == .practice { sim.lineMode.cycle() }
            if down && !padPrevDown { sim.showMap.toggle() }
        } else {
            // Smooth repeat for holding left/right on pit setup sliders
            var fireLeft = left && !padPrevLeft
            var fireRight = right && !padPrevRight
            if sim.screen == .pits && (left || right) {
                padRepeatTimer += dt
                if padRepeatTimer > 0.30 {
                    padRepeatTimer -= 0.08
                    fireLeft = fireLeft || left
                    fireRight = fireRight || right
                }
            } else {
                padRepeatTimer = 0
            }

            if up && !padPrevUp { sendMenuNav(keyCode: 126) }
            if down && !padPrevDown { sendMenuNav(keyCode: 125) }
            if fireLeft { sendMenuNav(keyCode: 123) }
            if fireRight { sendMenuNav(keyCode: 124) }
            if (confirm && !padPrevConfirm) || (pauseBtn && !padPrevPause) {
                sendMenuNav(keyCode: 49) // Space / Confirm
            }
            if back && !padPrevBack && sim.screen != .title {
                sendMenuNav(keyCode: 53) // Esc / Back
            }
            if pad.buttonY.isPressed && sim.screen == .pits {
                sendMenuNav(keyCode: 15) // R = Recommended setup
            }
        }

        padPrevGearUp = gUp
        padPrevGearDown = gDown
        padPrevConfirm = confirm
        padPrevBack = back
        padPrevPause = pauseBtn
        padPrevUp = up
        padPrevDown = down
        padPrevLeft = left
        padPrevRight = right
    }

    private func sendMenuNav(keyCode: UInt16) {
        if let ev = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: keyCode
        ) {
            handleMenuKey(ev)
        }
    }

    private func gatherInput() -> DriverInput {
        var inp = DriverInput()
        inp.casEnabled = !joystickMode && sim.casEnabled
        if joystickMode, let pad = GCController.controllers().first?.extendedGamepad {
            inp.steer = Double(pad.leftThumbstick.xAxis.value)
            inp.throttle = Double(pad.rightTrigger.value)
            inp.brake = Double(pad.leftTrigger.value)
            inp.starter = pad.buttonY.isPressed
            return inp
        }
        // Keyboard (BBC Revs + Arrow keys)
        inp.digitalSteer = true
        inp.fastSteer = heldKeys.contains(49) // Space speeds up steering
        let left = heldKeys.contains(123) || heldKeys.contains(37)   // Left or L
        let right = heldKeys.contains(124) || heldKeys.contains(41)  // Right or ;
        if left && !right { inp.steer = -1.0 }
        else if right && !left { inp.steer = 1.0 }
        if heldKeys.contains(126) || heldKeys.contains(1) { inp.throttle = 1.0 } // Up or S
        if heldKeys.contains(125) || heldKeys.contains(0) { inp.brake = 1.0 }    // Down or A
        if heldKeys.contains(17) { inp.starter = true }                          // T
        return inp
    }

    func handleKeyUp(_ code: UInt16) {
        heldKeys.remove(code)
    }

    func handleKeyDown(_ event: NSEvent) {
        let code = event.keyCode
        heldKeys.insert(code)

        // Function keys F1..F12
        let fnMap: [UInt16: Int] = [122: 1, 120: 2, 99: 3, 118: 4, 96: 5, 97: 6, 98: 7, 100: 8, 101: 9, 109: 10, 103: 11, 111: 12]
        if let n = fnMap[code] {
            if !event.isARepeat { pressFunctionKey(n) }
            return
        }

        if sim.screen == .racing {
            if !event.isARepeat {
                if code == 12 { pendingShiftUp = true }      // Q
                else if code == 48 { pendingShiftDown = true } // Tab
                else if code == 9 { menuCamera() }           // V = Cockpit / Chase Cam
                else if code == 35 { sim.paused.toggle() }   // P
                else if code == 46 { sim.showMap.toggle() }  // M
                else if code == 15 || code == 8 { sim.lineMode.cycle() } // R or C
                else if code == 53 { sim.screen = .pits }    // Esc
            }
            return
        }

        if event.isARepeat && sim.screen != .pits { return }
        handleMenuKey(event)
    }

    private func handleMenuKey(_ event: NSEvent) {
        let code = event.keyCode
        let confirm = (code == 49 || code == 36) // Space or Return

        switch sim.screen {
        case .title:
            if confirm { sim.screen = .tracks; sim.menuCursor = 0 }
        case .tracks:
            let count = TrackID.allCases.count
            let numKeys: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
            if let k = numKeys.firstIndex(of: code), k < count { sim.menuCursor = k }
            else if code == 125 || code == 124 { sim.menuCursor = (sim.menuCursor + 1) % count }
            else if code == 126 || code == 123 { sim.menuCursor = (sim.menuCursor + count - 1) % count }
            else if confirm {
                sim.loadTrack(TrackID.allCases[sim.menuCursor])
                sim.menuCursor = 0
                sim.screen = .session
            }
        case .session:
            if code == 125 { sim.menuCursor = (sim.menuCursor + 1) % 5 }
            else if code == 126 { sim.menuCursor = (sim.menuCursor + 4) % 5 }
            else if code == 123 || code == 124 {
                let dir = code == 124 ? 1 : -1
                if sim.menuCursor == 2 {
                    let opts = [5, 10, 20]
                    let i = ((opts.firstIndex(of: sim.raceLaps) ?? 0) + dir + opts.count) % opts.count
                    sim.raceLaps = opts[i]
                } else if sim.menuCursor == 3 {
                    let i = (sim.raceClass.rawValue + dir + 3) % 3
                    sim.raceClass = RaceClass(rawValue: i) ?? .amateur
                }
            } else if code == 53 {
                sim.screen = .tracks; sim.menuCursor = TrackID.allCases.firstIndex(of: sim.trackID) ?? 0
            } else if confirm {
                if sim.menuCursor == 0 { sim.sessionMode = .practice; sim.screen = .pits }
                else if sim.menuCursor == 1 { sim.sessionMode = .competition; sim.screen = .pits }
                else if sim.menuCursor == 4 { sim.screen = .driverName }
            }
        case .driverName:
            if code == 36 { sim.rebuildProfiles(); sim.screen = .session }
            else if code == 51 { if !sim.playerName.isEmpty { sim.playerName.removeLast() } }
            else if let ch = event.characters?.uppercased(), ch.count == 1, sim.playerName.count < 14, ch.first!.isASCII {
                sim.playerName.append(ch)
            }
        case .pits:
            if code == 125 { sim.pitSliderIndex = (sim.pitSliderIndex + 1) % 3 }
            else if code == 126 { sim.pitSliderIndex = (sim.pitSliderIndex + 2) % 3 }
            else if code == 123 || code == 124 {
                let delta = (code == 124 ? 1 : -1) * (event.modifierFlags.contains(.shift) ? 5 : 1)
                let cur = sim.setup.value(index: sim.pitSliderIndex)
                sim.setup.set(index: sim.pitSliderIndex, value: cur + delta)
                sim.setup.save(for: sim.trackID)
            } else if code == 15 { // R = recommended setup
                sim.setup = sim.track.recommendedSetup
                sim.setup.save(for: sim.trackID)
            } else if code == 53 { sim.screen = .session }
            else if confirm {
                if sim.sessionMode == .practice { sim.startPractice() }
                else { sim.startQualifying() }
            }
        case .grid:
            if confirm { sim.startRaceFromGrid() }
        case .results:
            if confirm { sim.screen = .session; sim.menuCursor = 0 }
        case .racing: break
        }
    }

    func pressFunctionKey(_ n: Int) {
        switch n {
        case 1:
            if sim.screen == .title { sim.screen = .tracks; sim.menuCursor = 0 }
            else if sim.screen == .racing && sim.paused { sim.paused = false }
            else if sim.screen == .pits {
                if sim.sessionMode == .practice { sim.startPractice() }
                else { sim.startQualifying() }
            }
        case 2:
            if sim.screen == .racing && !sim.demoActive { sim.paused.toggle() }
        case 3:
            sim.soundOn.toggle()
        case 4:
            if sim.screen == .racing { sim.screen = .pits }
        case 5:
            if sim.screen == .racing && sim.phase == .practice { sim.lineMode.cycle() }
        case 6:
            if sim.screen == .racing { sim.showMap.toggle() }
        case 7:
            if sim.screen == .racing && sim.demoActive {
                sim.demoActive = false; sim.screen = .session
            } else if sim.screen == .tracks {
                sim.loadTrack(TrackID.allCases[sim.menuCursor]); sim.startPractice(demo: true)
            } else {
                sim.startPractice(demo: true)
            }
        case 8:
            if hasController {
                joystickMode.toggle()
                userChoseInputMode = true
            }
        case 9:
            if sim.screen == .racing {
                if sim.phase == .qualifying { sim.finishQualifyingAndShowGrid() }
                else { sim.screen = .results; sim.lastFinishPlace = sim.playerPosition }
            }
        case 10:
            window.toggleFullScreen(nil)
        case 11:
            sim.screen = .tracks; sim.menuCursor = TrackID.allCases.firstIndex(of: sim.trackID) ?? 0
        case 12:
            if sim.screen == .racing { sim.cleanHUD.toggle() }
        default: break
        }
    }
}

// MARK: - Launch

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)
app.run()
