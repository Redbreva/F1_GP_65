import AppKit
import CoreGraphics
import CoreText
import F1GP65Core
import Metal
import MetalKit
import simd

struct FrameUniforms {
    var viewProj: simd_float4x4
    var lightViewProj: simd_float4x4
    var camPos: SIMD4<Float>
    var sunDir: SIMD4<Float>
    var sunColor: SIMD4<Float>
    var fogColor: SIMD4<Float>
    var lightState: SIMD4<Float>
    var camFwd: SIMD4<Float>
    var camRight: SIMD4<Float>
    var camUp: SIMD4<Float>
    var skyZenith: SIMD4<Float>
    var skyMid: SIMD4<Float>
    var skyHorizon: SIMD4<Float>
    var cloudLit: SIMD4<Float>
    var cloudShade: SIMD4<Float>
}

struct DrawUniforms {
    var model: simd_float4x4
    var tint: SIMD4<Float>
    var params: SIMD4<Float>
    var stripeColor: SIMD4<Float> = .zero
}

enum CameraMode: Int, CaseIterable {
    case cockpit = 0
    case chase = 1
}

/// Real-time Apple Metal 3D PBR renderer for F1 GP 65.
/// Supports both live MTKView rendering and offscreen snapshot PNG output.
final class MetalRenderer {
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    private let skyPipe: MTLRenderPipelineState
    private let shadowPipe: MTLRenderPipelineState
    private let pbrPipe: MTLRenderPipelineState
    private let pbrAlphaPipe: MTLRenderPipelineState
    private let mirrorPipe: MTLRenderPipelineState
    private let hudPipe: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let depthReadOnly: MTLDepthStencilState
    private let shadowTex: MTLTexture
    private let mirrorLeftTex: MTLTexture
    private let mirrorRightTex: MTLTexture
    private let mirrorDepthTex: MTLTexture
    private var hudTex: MTLTexture?
    private var lampSphere: GPUMesh

    private let carMeshes: Lotus33Meshes
    private var trackCache: [TrackID: Track3DMeshes] = [:]
    private var wheelSpin: Float = 0
    private var lastRenderTime: Double = 0
    private var showroomOrbit: Float = 0.65

    var cameraMode: CameraMode = .cockpit

    init?() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let cq = dev.makeCommandQueue()
        else { return nil }
        self.device = dev
        self.commandQueue = cq

        let lib: MTLLibrary
        do {
            lib = try dev.makeLibrary(source: MetalShaders.source, options: nil)
        } catch {
            print("Metal shader compile error:\n\(error)")
            return nil
        }

        // Vertex layout matching `Vtx` (64 bytes)
        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .float4; vd.attributes[0].offset = 0;  vd.attributes[0].bufferIndex = 0
        vd.attributes[1].format = .float4; vd.attributes[1].offset = 16; vd.attributes[1].bufferIndex = 0
        vd.attributes[2].format = .float4; vd.attributes[2].offset = 32; vd.attributes[2].bufferIndex = 0
        vd.attributes[3].format = .float4; vd.attributes[3].offset = 48; vd.attributes[3].bufferIndex = 0
        vd.layouts[0].stride = MemoryLayout<Vtx>.stride

        func makePipe(vert: String, frag: String?, pixelFmt: MTLPixelFormat = .bgra8Unorm, depthFmt: MTLPixelFormat = .depth32Float, blend: Bool = false, vertexDesc: MTLVertexDescriptor? = nil) -> MTLRenderPipelineState {
            let pd = MTLRenderPipelineDescriptor()
            pd.vertexFunction = lib.makeFunction(name: vert)
            pd.fragmentFunction = frag.flatMap { lib.makeFunction(name: $0) }
            pd.vertexDescriptor = vertexDesc
            if pixelFmt != .invalid {
                pd.colorAttachments[0].pixelFormat = pixelFmt
                if blend {
                    pd.colorAttachments[0].isBlendingEnabled = true
                    pd.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                    pd.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                    pd.colorAttachments[0].sourceAlphaBlendFactor = .one
                    pd.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
            }
            pd.depthAttachmentPixelFormat = depthFmt
            return try! dev.makeRenderPipelineState(descriptor: pd)
        }

        skyPipe = makePipe(vert: "sky_vert", frag: "sky_frag")
        shadowPipe = makePipe(vert: "shadow_vert", frag: nil, pixelFmt: .invalid, depthFmt: .depth32Float, vertexDesc: vd)
        pbrPipe = makePipe(vert: "pbr_vert", frag: "pbr_frag", vertexDesc: vd)
        pbrAlphaPipe = makePipe(vert: "pbr_vert", frag: "pbr_frag", blend: true, vertexDesc: vd)
        mirrorPipe = makePipe(vert: "mirror_vert", frag: "mirror_frag", vertexDesc: vd)
        hudPipe = makePipe(vert: "hud_vert", frag: "hud_frag", blend: true)

        let dd = MTLDepthStencilDescriptor()
        dd.depthCompareFunction = .lessEqual
        dd.isDepthWriteEnabled = true
        depthState = dev.makeDepthStencilState(descriptor: dd)!

        let dr = MTLDepthStencilDescriptor()
        dr.depthCompareFunction = .lessEqual
        dr.isDepthWriteEnabled = false
        depthReadOnly = dev.makeDepthStencilState(descriptor: dr)!

        let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: 2048, height: 2048, mipmapped: false)
        sd.usage = [.renderTarget, .shaderRead]
        sd.storageMode = .private
        shadowTex = dev.makeTexture(descriptor: sd)!

        // Live rear-view bullet mirror render targets (384x384 each — crisp & fast!)
        let md = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 384, height: 384, mipmapped: false)
        md.usage = [.renderTarget, .shaderRead]
        md.storageMode = .private
        mirrorLeftTex = dev.makeTexture(descriptor: md)!
        mirrorRightTex = dev.makeTexture(descriptor: md)!
        let mdd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: 384, height: 384, mipmapped: false)
        mdd.usage = [.renderTarget]
        mdd.storageMode = .private
        mirrorDepthTex = dev.makeTexture(descriptor: mdd)!

        carMeshes = Lotus33Meshes.build(device: dev)
        let lb = MeshBuilder()
        lb.ellipsoid(center: .zero, radii: SIMD3(0.24, 0.24, 0.16), stacks: 6, slices: 10, col: SIMD4(1, 1, 1, 1), mat: MatID.bale)
        lampSphere = lb.build(device: dev)!
    }

    private func trackMesh(for sim: GameSim) -> Track3DMeshes {
        if let m = trackCache[sim.trackID] { return m }
        let theme = CircuitVisualTheme.forTrack(sim.trackID)
        let built = Track3DMeshes.build(device: device, track: sim.track, racingLine: sim.racingLine, theme: theme)
        trackCache[sim.trackID] = built
        return built
    }

    func encodeFrame(sim: GameSim, target: MTLTexture, depthTex: MTLTexture, width: Int, height: Int, now: Double, cmd: MTLCommandBuffer, renderOverlay: Bool = true) {
        let dt = lastRenderTime > 0 ? min(0.05, max(0.0, now - lastRenderTime)) : (1.0 / 60.0)
        lastRenderTime = now
        let p = sim.player
        if sim.screen == .racing && !sim.paused {
            wheelSpin += Float(p.vz / Lotus33Physics.wheelRadius * dt)
        } else if sim.screen != .racing {
            showroomOrbit += Float(dt * 0.26)
        }

        let theme = CircuitVisualTheme.forTrack(sim.trackID)
        let tm = trackMesh(for: sim)
        let aspect = Float(width) / Float(max(1, height))
        let isShowroom = (sim.screen != .racing)
        let isCockpit = (!isShowroom && cameraMode == .cockpit)

        // Camera & per-circuit sun direction
        let sunDir = theme.sunDir
        let eye: SIMD3<Float>
        let targetPt: SIMD3<Float>
        let fovY: Float
        let shadowFocus: SIMD3<Float>

        // Single shared car-local bounce vector (metres) — drives the 3D cockpit eye, foreground 3D steering wheel,
        // AND the projected 2D dashboard panel in exact mathematical lockstep so the entire car bounces as ONE rigid body!
        var chassisBumpX: Float = 0
        var chassisBumpY: Float = 0
        if isCockpit && sim.screen == .racing && !sim.paused {
            let speedRatio = Float(min(1.0, abs(p.vz) / 45.0))
            let crashJolt = p.fenceCrashTimer > 0 ? Float(1.0) : Float(min(1.0, p.impactForce))
            let kerbY = (p.onKerbLeft || p.onKerbRight) ? Float(sin(p.trackS * 7.2)) * speedRatio * 0.0055 : 0
            let kerbX = (p.onKerbLeft || p.onKerbRight) ? Float(sin(p.trackS * 7.2)) * speedRatio * 0.0020 : 0
            let grassY = (p.onGrassLeft || p.onGrassRight) ? Float(sin(now * 58.0) * p.bumpIntensity) * 0.013 : 0
            let grassX = (p.onGrassLeft || p.onGrassRight) ? Float(cos(now * 43.0) * p.bumpIntensity) * 0.006 : 0
            let impactX = crashJolt > 0.05 ? Float(sin(now * 47.0)) * crashJolt * 0.020 : 0
            let impactY = crashJolt > 0.05 ? Float(cos(now * 59.0)) * crashJolt * 0.015 : 0
            let rpmBuzz = p.engineRunning ? Float(sin(now * 110.0)) * Float(max(0, p.rpm - 3000) / 10000.0) * 0.0006 : 0
            chassisBumpX = kerbX + grassX + impactX
            chassisBumpY = kerbY + grassY + impactY + rpmBuzz
        }

        if isShowroom {
            // Live orbiting golden-hour 1965 Lotus 33 showroom ahead of the gantry on the sunlit pit straight!
            let p0 = sim.track.points[sim.track.wrapIndex(5)]
            let carPos = SIMD3<Float>(Float(p0.x), Float(p0.y), Float(p0.z))
            let baseYaw = atan2(Float(p0.tx), Float(p0.tz))
            let orbAngle = sim.screen == .pits ? (baseYaw + 1.24) : (baseYaw + 0.62 + sin(showroomOrbit) * 0.36)
            let dist: Float = sim.screen == .pits ? 4.9 : 4.55
            let hCam: Float = sim.screen == .pits ? 1.18 : 1.05
            eye = carPos + SIMD3(sin(orbAngle) * dist, hCam, cos(orbAngle) * dist)
            targetPt = carPos + SIMD3(0, 0.36, 0)
            fovY = 0.66
            shadowFocus = carPos
        } else if isCockpit {
            let cy = cos(Float(p.yaw)), sy = sin(Float(p.yaw))
            let fwd = SIMD3<Float>(sy, 0, cy)
            let right = SIMD3<Float>(cy, 0, -sy)
            let carPos = SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z))
            // Classic reclined Lotus 33 "bathtub" eye position: lower & slightly further back.
            // Subtract chassisBump in car-local space so when the car bounces UP, nose/mirrors/screen/wheel/dash all rise together!
            eye = carPos + fwd * (-0.14) + SIMD3(0, 0.72 - chassisBumpY, 0) - right * (chassisBumpX - Float(p.roll) * 0.25)
            let pitchVal = Float(p.pitch) * 0.72
            let lookDir = simd_normalize(fwd * cos(pitchVal) + SIMD3<Float>(0, sin(pitchVal) - 0.012, 0))
            targetPt = eye + lookDir * 25.0
            fovY = 0.84 // dramatic low open-wheel wide sightline!
            shadowFocus = carPos + fwd * 18.0
        } else {
            // Elevated 3D Chase Cam pulled comfortably back so the ENTIRE car (exhausts to nose) is visible!
            let cy = cos(Float(p.yaw)), sy = sin(Float(p.yaw))
            let fwd = SIMD3<Float>(sy, 0, cy)
            let carPos = SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z))
            eye = carPos - fwd * 7.6 + SIMD3(0, 2.55, 0)
            targetPt = carPos + fwd * 3.6 + SIMD3(0, 0.38, 0)
            fovY = 0.68
            shadowFocus = carPos + fwd * 12.0
        }

        let view = M4.lookAtLH(eye: eye, target: targetPt)
        let proj = M4.perspectiveLH(fovY: fovY, aspect: aspect, near: 0.12, far: 1600.0)
        let camFwd = simd_normalize(targetPt - eye)
        let camRight = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), camFwd))
        let camUp = simd_cross(camFwd, camRight)

        // Directional sun shadow frustum following camera focus (tighter near/far for sharper contact shadows!)
        let lightEye = shadowFocus + sunDir * 85.0
        let lightView = M4.lookAtLH(eye: lightEye, target: shadowFocus)
        let lightProj = M4.orthoLH(left: -52, right: 52, bottom: -52, top: 52, near: 20, far: 160)

        var elapsedLights: Float = -1
        if case .startingLights(let e) = sim.phase { elapsedLights = Float(e) }

        var frameU = FrameUniforms(
            viewProj: proj * view,
            lightViewProj: lightProj * lightView,
            camPos: SIMD4(eye, Float(now)),
            sunDir: SIMD4(sunDir, Float(min(1.0, p.speedMPH / 155.0))),
            sunColor: SIMD4(theme.sunColor, theme.hazeDensity),
            fogColor: SIMD4(theme.fogColor, Float(min(1.0, p.fenceCrashTimer / 1.5))),
            lightState: SIMD4(elapsedLights, aspect, tan(fovY * 0.5), isCockpit ? 1 : 0),
            camFwd: SIMD4(camFwd, 0),
            camRight: SIMD4(camRight, 0),
            camUp: SIMD4(camUp, 0),
            skyZenith: SIMD4(theme.skyZenith, theme.cloudCover),
            skyMid: SIMD4(theme.skyMid, 0),
            skyHorizon: SIMD4(theme.skyHorizon, 0),
            cloudLit: SIMD4(theme.cloudLit, 0),
            cloudShade: SIMD4(theme.cloudShade, 0)
        )

        // Helper to draw a complete 3D car (chassis + stripe + wishbones/V8 + 4 spinning/steering wheels + optional cockpit steering wheel/driver)
        func drawCar(enc: MTLRenderCommandEncoder, pos: SIMD3<Float>, yaw: Float, pitch: Float, roll: Float,
                     livery: TeamLivery, steerAngle: Float, spin: Float, wheelVisualSteer: Float, hideDriver: Bool, showCockpitWheel: Bool, isShadow: Bool) {
            let bodyM = M4.modelMatrix(pos: pos, yaw: yaw, pitch: pitch, roll: roll)
            let bRGB = livery.bodyRGB
            let sRGB = livery.stripeRGB
            var u = DrawUniforms(
                model: bodyM,
                tint: SIMD4(Float(bRGB.0) / 255, Float(bRGB.1) / 255, Float(bRGB.2) / 255, 1),
                params: SIMD4(0, 0, 0, 0),
                stripeColor: SIMD4(Float(sRGB.0) / 255, Float(sRGB.1) / 255, Float(sRGB.2) / 255, 1)
            )
            func emit(_ mesh: GPUMesh, _ uniforms: inout DrawUniforms) {
                enc.setVertexBuffer(mesh.buffer, offset: 0, index: 0)
                enc.setVertexBytes(&uniforms, length: MemoryLayout<DrawUniforms>.stride, index: 2)
                if !isShadow { enc.setFragmentBytes(&uniforms, length: MemoryLayout<DrawUniforms>.stride, index: 2) }
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mesh.vertexCount)
            }
            emit(carMeshes.bodyPaint, &u)
            u.tint = .zero
            u.stripeColor = .zero
            emit(carMeshes.bodyDetails, &u)
            if !hideDriver { emit(carMeshes.driver, &u) }

            // 4 independent 3D wheels (spin around local X, front 2 steer around local Y!)
            let wheelDefs: [(SIMD3<Float>, Bool, GPUMesh)] = [
                (SIMD3(-0.68, 0.29,  1.18), true,  carMeshes.wheelFront),
                (SIMD3( 0.68, 0.29,  1.18), true,  carMeshes.wheelFront),
                (SIMD3(-0.70, 0.315, -1.13), false, carMeshes.wheelRear),
                (SIMD3( 0.70, 0.315, -1.13), false, carMeshes.wheelRear),
            ]
            for (wPos, steers, wMesh) in wheelDefs {
                let rotX = M4.rotPitch(-spin) // spin wheel forward
                let wm = bodyM * M4.translation(wPos) * M4.rotYaw(steers ? steerAngle : 0) * rotX
                var wu = DrawUniforms(model: wm, tint: .zero, params: .zero)
                emit(wMesh, &wu)
            }

            // Live 3D walnut steering wheel inside player cockpit
            if showCockpitWheel {
                let swM = bodyM * M4.translation(SIMD3(0, 0.565, 0.33)) * M4.rotPitch(-0.22) * M4.rotRoll(-wheelVisualSteer * 1.45)
                var swu = DrawUniforms(model: swM, tint: .zero, params: .zero)
                emit(carMeshes.steeringWheel, &swu)
            }
        }

        // 1. Directional Sunlight Shadow Pass
        let spDesc = MTLRenderPassDescriptor()
        spDesc.depthAttachment.texture = shadowTex
        spDesc.depthAttachment.loadAction = .clear
        spDesc.depthAttachment.storeAction = .store
        spDesc.depthAttachment.clearDepth = 1.0
        if let sEnc = cmd.makeRenderCommandEncoder(descriptor: spDesc) {
            sEnc.setRenderPipelineState(shadowPipe)
            sEnc.setDepthStencilState(depthState)
            sEnc.setVertexBytes(&frameU, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            var ident = DrawUniforms(model: M4.identity, tint: .zero, params: .zero)
            for m in [tm.propsAndTrees, tm.gantryFrame] {
                sEnc.setVertexBuffer(m.buffer, offset: 0, index: 0)
                sEnc.setVertexBytes(&ident, length: MemoryLayout<DrawUniforms>.stride, index: 2)
                sEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: m.vertexCount)
            }
            if isShowroom {
                let p0 = sim.track.points[sim.track.wrapIndex(5)]
                drawCar(enc: sEnc, pos: SIMD3(Float(p0.x), Float(p0.y), Float(p0.z)),
                        yaw: atan2(Float(p0.tx), Float(p0.tz)), pitch: 0, roll: 0,
                        livery: .caledonia, steerAngle: 0.14, spin: 0, wheelVisualSteer: 0,
                        hideDriver: true, showCockpitWheel: true, isShadow: true)
            } else {
                drawCar(enc: sEnc, pos: SIMD3(Float(p.x), Float(p.y), Float(p.z)),
                        yaw: Float(p.yaw), pitch: Float(p.pitch), roll: Float(p.roll),
                        livery: .caledonia, steerAngle: Float(p.steerWheelAngle), spin: wheelSpin,
                        wheelVisualSteer: Float(p.visualSteerRatio), hideDriver: isCockpit, showCockpitWheel: isCockpit, isShadow: true)
                for r in sim.rivals where !r.retired {
                    if hypot(r.x - Double(shadowFocus.x), r.z - Double(shadowFocus.z)) > 75 { continue }
                    drawCar(enc: sEnc, pos: SIMD3(Float(r.x), Float(r.y), Float(r.z)),
                            yaw: Float(r.yaw), pitch: 0, roll: 0,
                            livery: r.profile.livery, steerAngle: 0, spin: wheelSpin * 0.9,
                            wheelVisualSteer: 0, hideDriver: false, showCockpitWheel: false, isShadow: true)
                }
            }
            sEnc.endEncoding()
        }

        // 1b. Live Rear-View Bullet Mirror Render Passes (cockpit view only — ultra-fast 256x256 per side!)
        if isCockpit {
            let cy = cos(Float(p.yaw)), sy = sin(Float(p.yaw))
            let fwd = SIMD3<Float>(sy, 0, cy)
            let right = SIMD3<Float>(cy, 0, -sy)
            let carPos = SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z))
            let mirrorConfigs: [(MTLTexture, Float)] = [
                (mirrorLeftTex, -1.0),
                (mirrorRightTex, 1.0),
            ]
            var identM = DrawUniforms(model: M4.identity, tint: .zero, params: .zero)
            for (mTex, side) in mirrorConfigs {
                let mEye = carPos + right * (side * 0.39) + fwd * 0.35 + SIMD3(0, 0.67, 0)
                let mDir = simd_normalize(-fwd + right * (side * 0.14) + SIMD3(0, 0.02, 0))
                let mTarget = mEye + mDir * 30.0
                let mView = M4.lookAtLH(eye: mEye, target: mTarget)
                let mFov: Float = 0.72
                let mProj = M4.perspectiveLH(fovY: mFov, aspect: 1.0, near: 0.25, far: 720.0)
                let mRight = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), mDir))
                let mUp = simd_cross(mDir, mRight)
                var mFrame = frameU
                mFrame.viewProj = mProj * mView
                mFrame.camPos = SIMD4(mEye, Float(now))
                mFrame.lightState = SIMD4(elapsedLights, 1.0, tan(mFov * 0.5), 0)
                mFrame.camFwd = SIMD4(mDir, 0)
                mFrame.camRight = SIMD4(mRight, 0)
                mFrame.camUp = SIMD4(mUp, 0)

                let mpD = MTLRenderPassDescriptor()
                mpD.colorAttachments[0].texture = mTex
                mpD.colorAttachments[0].loadAction = .clear
                mpD.colorAttachments[0].storeAction = .store
                mpD.colorAttachments[0].clearColor = MTLClearColorMake(Double(theme.fogColor.x), Double(theme.fogColor.y), Double(theme.fogColor.z), 1)
                mpD.depthAttachment.texture = mirrorDepthTex
                mpD.depthAttachment.loadAction = .clear
                mpD.depthAttachment.storeAction = .dontCare
                mpD.depthAttachment.clearDepth = 1.0

                guard let mEnc = cmd.makeRenderCommandEncoder(descriptor: mpD) else { continue }
                mEnc.setRenderPipelineState(skyPipe)
                mEnc.setDepthStencilState(depthReadOnly)
                mEnc.setFragmentBytes(&mFrame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
                mEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

                mEnc.setRenderPipelineState(pbrPipe)
                mEnc.setDepthStencilState(depthState)
                mEnc.setVertexBytes(&mFrame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                mEnc.setFragmentBytes(&mFrame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                mEnc.setFragmentTexture(shadowTex, index: 0)
                for m in [tm.roadAndTerrain, tm.propsAndTrees, tm.gantryFrame] {
                    mEnc.setVertexBuffer(m.buffer, offset: 0, index: 0)
                    mEnc.setVertexBytes(&identM, length: MemoryLayout<DrawUniforms>.stride, index: 2)
                    mEnc.setFragmentBytes(&identM, length: MemoryLayout<DrawUniforms>.stride, index: 2)
                    mEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: m.vertexCount)
                }
                for r in sim.rivals where !r.retired {
                    if hypot(r.x - Double(mEye.x), r.z - Double(mEye.z)) > 360 { continue }
                    drawCar(enc: mEnc, pos: SIMD3(Float(r.x), Float(r.y), Float(r.z)),
                            yaw: Float(r.yaw), pitch: 0, roll: 0,
                            livery: r.profile.livery, steerAngle: 0, spin: wheelSpin * 0.9,
                            wheelVisualSteer: 0, hideDriver: false, showCockpitWheel: false, isShadow: false)
                }
                mEnc.endEncoding()
            }
        }

        // 2. Main PBR + Sky Pass
        let mpDesc = MTLRenderPassDescriptor()
        mpDesc.colorAttachments[0].texture = target
        mpDesc.colorAttachments[0].loadAction = .clear
        mpDesc.colorAttachments[0].storeAction = .store
        mpDesc.colorAttachments[0].clearColor = MTLClearColorMake(0.18, 0.28, 0.44, 1)
        mpDesc.depthAttachment.texture = depthTex
        mpDesc.depthAttachment.loadAction = .clear
        mpDesc.depthAttachment.storeAction = .dontCare
        mpDesc.depthAttachment.clearDepth = 1.0

        guard let enc = cmd.makeRenderCommandEncoder(descriptor: mpDesc) else { return }

        // Sky dome
        enc.setRenderPipelineState(skyPipe)
        enc.setDepthStencilState(depthReadOnly)
        enc.setFragmentBytes(&frameU, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // World + Scenery + Cars PBR pass
        enc.setRenderPipelineState(pbrPipe)
        enc.setDepthStencilState(depthState)
        enc.setVertexBytes(&frameU, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        enc.setFragmentBytes(&frameU, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        enc.setFragmentTexture(shadowTex, index: 0)

        var ident = DrawUniforms(model: M4.identity, tint: .zero, params: .zero)
        for m in [tm.roadAndTerrain, tm.propsAndTrees, tm.gantryFrame] {
            enc.setVertexBuffer(m.buffer, offset: 0, index: 0)
            enc.setVertexBytes(&ident, length: MemoryLayout<DrawUniforms>.stride, index: 2)
            enc.setFragmentBytes(&ident, length: MemoryLayout<DrawUniforms>.stride, index: 2)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: m.vertexCount)
        }

        // Starting lights gantry bulbs
        for (i, lp) in tm.gantryLamps.enumerated() {
            var col = SIMD4<Float>(0.20, 0.14, 0.14, 1)
            var emissive: Float = 0.0
            if elapsedLights >= 0 {
                if elapsedLights > 4.2 { col = SIMD4(1.0, 0.78, 0.12, 1); emissive = 2.4 }
                else if elapsedLights > 1.8 + Float(i) * 0.45 { col = SIMD4(1.0, 0.15, 0.10, 1); emissive = 2.8 }
            }
            var lu = DrawUniforms(model: M4.translation(lp), tint: col, params: SIMD4(0, 0, 0, emissive))
            // Use carPaint mat override trick? Pass tint via params — actually update lamp vertex tint via a fresh quick tint:
            enc.setVertexBuffer(lampSphere.buffer, offset: 0, index: 0)
            enc.setVertexBytes(&lu, length: MemoryLayout<DrawUniforms>.stride, index: 2)
            enc.setFragmentBytes(&lu, length: MemoryLayout<DrawUniforms>.stride, index: 2)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: lampSphere.vertexCount)
        }

        // Draw player car + 19 rival cars
        if isShowroom {
            let p0 = sim.track.points[sim.track.wrapIndex(5)]
            drawCar(enc: enc, pos: SIMD3(Float(p0.x), Float(p0.y), Float(p0.z)),
                    yaw: atan2(Float(p0.tx), Float(p0.tz)), pitch: 0, roll: 0,
                    livery: .caledonia, steerAngle: 0.14, spin: 0, wheelVisualSteer: 0,
                    hideDriver: true, showCockpitWheel: true, isShadow: false)
        } else {
            // In Cockpit view, the 3D walnut steering wheel renders in a foreground pass AFTER the binnacle
            // so the Smiths dials sit authentically BEHIND the turning wheel!
            drawCar(enc: enc, pos: SIMD3(Float(p.x), Float(p.y), Float(p.z)),
                    yaw: Float(p.yaw), pitch: Float(p.pitch), roll: Float(p.roll),
                    livery: .caledonia, steerAngle: Float(p.steerWheelAngle), spin: wheelSpin,
                    wheelVisualSteer: Float(p.visualSteerRatio), hideDriver: isCockpit, showCockpitWheel: false, isShadow: false)
            for r in sim.rivals where !r.retired {
                let d = hypot(r.x - Double(eye.x), r.z - Double(eye.z))
                if d > 420 { continue }
                drawCar(enc: enc, pos: SIMD3(Float(r.x), Float(r.y), Float(r.z)),
                        yaw: Float(r.yaw), pitch: 0, roll: 0,
                        livery: r.profile.livery, steerAngle: 0, spin: wheelSpin * 0.9,
                        wheelVisualSteer: 0, hideDriver: false, showCockpitWheel: false, isShadow: false)
            }
        }

        // Live rear-view glass lenses inside both chrome bullet mirror pods (cockpit view!)
        if isCockpit {
            enc.setRenderPipelineState(mirrorPipe)
            enc.setDepthStencilState(depthState)
            var mu = DrawUniforms(model: M4.modelMatrix(pos: SIMD3(Float(p.x), Float(p.y), Float(p.z)), yaw: Float(p.yaw), pitch: Float(p.pitch), roll: Float(p.roll)), tint: .zero, params: .zero)
            enc.setVertexBytes(&frameU, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            enc.setVertexBytes(&mu, length: MemoryLayout<DrawUniforms>.stride, index: 2)
            enc.setFragmentTexture(mirrorLeftTex, index: 0)
            enc.setVertexBuffer(carMeshes.mirrorGlassLeft.buffer, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: carMeshes.mirrorGlassLeft.vertexCount)
            enc.setFragmentTexture(mirrorRightTex, index: 0)
            enc.setVertexBuffer(carMeshes.mirrorGlassRight.buffer, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: carMeshes.mirrorGlassRight.vertexCount)
        }

        // Practice-only translucent Racing Line ribbon, grounded car contact AO shadows & Perspex windscreen
        enc.setRenderPipelineState(pbrAlphaPipe)
        enc.setDepthStencilState(depthReadOnly)
        // Soft contact AO shadows beneath player/showroom car & nearby rivals so tyres sit solidly on tarmac!
        let pSeg = sim.track.points[sim.track.wrapIndex(isShowroom ? 5 : p.segmentIndex)]
        let shadowGroundY = isShowroom ? Float(pSeg.y) : Float(p.y - p.rideHeight)
        let sgPos = isShowroom ? SIMD3<Float>(Float(pSeg.x), shadowGroundY, Float(pSeg.z)) : SIMD3(Float(p.x), shadowGroundY, Float(p.z))
        let roadYaw = atan2(Float(pSeg.tx), Float(pSeg.tz))
        let sgYaw = isShowroom ? roadYaw : Float(p.yaw)
        let sgPitch = isShowroom ? Float(0) : atanf(Float(pSeg.slope)) * cos(sgYaw - roadYaw)
        var aoU = DrawUniforms(model: M4.modelMatrix(pos: sgPos, yaw: sgYaw, pitch: sgPitch, roll: 0), tint: .zero, params: .zero)
        enc.setVertexBuffer(carMeshes.contactShadow.buffer, offset: 0, index: 0)
        enc.setVertexBytes(&aoU, length: MemoryLayout<DrawUniforms>.stride, index: 2)
        enc.setFragmentBytes(&aoU, length: MemoryLayout<DrawUniforms>.stride, index: 2)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: carMeshes.contactShadow.vertexCount)
        if !isShowroom {
            for r in sim.rivals where !r.retired {
                if hypot(r.x - Double(eye.x), r.z - Double(eye.z)) > 140 { continue }
                var rao = DrawUniforms(model: M4.modelMatrix(pos: SIMD3(Float(r.x), Float(r.y), Float(r.z)), yaw: Float(r.yaw), pitch: 0, roll: 0), tint: .zero, params: .zero)
                enc.setVertexBytes(&rao, length: MemoryLayout<DrawUniforms>.stride, index: 2)
                enc.setFragmentBytes(&rao, length: MemoryLayout<DrawUniforms>.stride, index: 2)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: carMeshes.contactShadow.vertexCount)
            }
        }
        if !isShowroom && sim.phase == .practice && sim.lineMode != .off {
            let lm = sim.lineMode == .conservative ? tm.racingLineConservative : tm.racingLineOptimised
            if let lm {
                enc.setVertexBuffer(lm.buffer, offset: 0, index: 0)
                enc.setVertexBytes(&ident, length: MemoryLayout<DrawUniforms>.stride, index: 2)
                enc.setFragmentBytes(&ident, length: MemoryLayout<DrawUniforms>.stride, index: 2)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: lm.vertexCount)
            }
        }
        // Translucent curved Perspex windscreen on player/showroom car (drawn before HUD & foreground steering wheel)
        let wsPos = isShowroom ? { let p0 = sim.track.points[sim.track.wrapIndex(5)]; return SIMD3<Float>(Float(p0.x), Float(p0.y), Float(p0.z)) }() : SIMD3(Float(p.x), Float(p.y), Float(p.z))
        let wsYaw = isShowroom ? { let p0 = sim.track.points[sim.track.wrapIndex(5)]; return atan2(Float(p0.tx), Float(p0.tz)) }() : Float(p.yaw)
        let wsPitch = isShowroom ? Float(0) : Float(p.pitch)
        let wsRoll = isShowroom ? Float(0) : Float(p.roll)
        var wsu = DrawUniforms(model: M4.modelMatrix(pos: wsPos, yaw: wsYaw, pitch: wsPitch, roll: wsRoll), tint: .zero, params: .zero)
        enc.setVertexBuffer(carMeshes.windscreen.buffer, offset: 0, index: 0)
        enc.setVertexBytes(&wsu, length: MemoryLayout<DrawUniforms>.stride, index: 2)
        enc.setFragmentBytes(&wsu, length: MemoryLayout<DrawUniforms>.stride, index: 2)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: carMeshes.windscreen.vertexCount)

        // Exact screen-space projection of the SAME chassisBump used by the 3D eye & steering wheel (dash plane dz ~ 0.56 m),
        // so the 2D dashboard panel stays mathematically bolted to the 3D monocoque tub & Perspex screen on every bump & crash!
        let tanHalf = tan(fovY * 0.5)
        let dashPlaneDist: Float = 0.56
        let dashShakeX = isCockpit ? CGFloat((chassisBumpX / dashPlaneDist) / (2.0 * tanHalf) * Float(height)) : 0
        let dashShakeY = isCockpit ? CGFloat(-(chassisBumpY / dashPlaneDist) / (2.0 * tanHalf) * Float(height)) : 0

        // 3. Crisp translucent 2D HUD / Smiths Binnacle / Menu overlay (drawn BEHIND the foreground 3D wheel!)
        if renderOverlay, let tex = buildHUDTexture(sim: sim, width: width, height: height, isCockpit: isCockpit, dashShakeX: dashShakeX, dashShakeY: dashShakeY) {
            enc.setRenderPipelineState(hudPipe)
            enc.setDepthStencilState(depthReadOnly)
            enc.setFragmentTexture(tex, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }

        enc.endEncoding()

        // 4. Foreground 3D Walnut Steering Wheel Pass (Cockpit only — depth-cleared so it turns IN FRONT of the binnacle!)
        if isCockpit && !sim.cleanHUD {
            let fgDesc = MTLRenderPassDescriptor()
            fgDesc.colorAttachments[0].texture = target
            fgDesc.colorAttachments[0].loadAction = .load
            fgDesc.colorAttachments[0].storeAction = .store
            fgDesc.depthAttachment.texture = depthTex
            fgDesc.depthAttachment.loadAction = .clear
            fgDesc.depthAttachment.storeAction = .dontCare
            fgDesc.depthAttachment.clearDepth = 1.0
            if let fEnc = cmd.makeRenderCommandEncoder(descriptor: fgDesc) {
                fEnc.setRenderPipelineState(pbrPipe)
                fEnc.setDepthStencilState(depthState)
                fEnc.setVertexBytes(&frameU, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                fEnc.setFragmentBytes(&frameU, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                fEnc.setFragmentTexture(shadowTex, index: 0)

                // View-aligned 3D steering wheel framing the Smiths binnacle cleanly BEHIND it.
                // Uses the exact same `bodyM` + `frameU.viewProj` (no separate offset!) so it moves rigidly with the tub & dash!
                let bodyM = M4.modelMatrix(pos: SIMD3(Float(p.x), Float(p.y), Float(p.z)), yaw: Float(p.yaw), pitch: Float(p.pitch), roll: Float(p.roll))
                let swM = bodyM * M4.translation(SIMD3(0, 0.455, 0.25)) * M4.rotPitch(-0.18) * M4.rotRoll(-Float(p.visualSteerRatio) * 1.45) * M4.scale(SIMD3(1.38, 1.38, 1.0))
                var swu = DrawUniforms(model: swM, tint: .zero, params: .zero)
                fEnc.setVertexBuffer(carMeshes.steeringWheel.buffer, offset: 0, index: 0)
                fEnc.setVertexBytes(&swu, length: MemoryLayout<DrawUniforms>.stride, index: 2)
                fEnc.setFragmentBytes(&swu, length: MemoryLayout<DrawUniforms>.stride, index: 2)
                fEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: carMeshes.steeringWheel.vertexCount)
                fEnc.endEncoding()
            }
        }
    }

    // MARK: - Crisp CoreGraphics Overlay Texture (Smiths Gauges + Glass HUD + Menus)

    private func ensureHUDTexture(width: Int, height: Int) -> MTLTexture? {
        if let t = hudTex, t.width == width, t.height == height { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.shaderRead]
        d.storageMode = .shared
        hudTex = device.makeTexture(descriptor: d)
        return hudTex
    }

    private func buildHUDTexture(sim: GameSim, width: Int, height: Int, isCockpit: Bool, dashShakeX: CGFloat = 0, dashShakeY: CGFloat = 0) -> MTLTexture? {
        guard let tex = ensureHUDTexture(width: width, height: height) else { return nil }
        let cs = CGColorSpaceCreateDeviceRGB()
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(
            data: &buf, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        // Flip to top-down UI coordinates
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        if sim.screen == .racing {
            if !sim.cleanHUD {
                drawHUD(ctx: ctx, sim: sim, w: CGFloat(width), h: CGFloat(height))
                if isCockpit {
                    ctx.saveGState()
                    ctx.translateBy(x: dashShakeX, y: dashShakeY)
                    drawVintageDials(ctx: ctx, sim: sim, w: CGFloat(width), h: CGFloat(height))
                    ctx.restoreGState()
                } else {
                    // Chase Cam: sleek corner telemetry dials leaving the entire car 100% unobstructed!
                    drawChaseDials(ctx: ctx, sim: sim, w: CGFloat(width), h: CGFloat(height))
                }
                drawMiniMap(ctx: ctx, sim: sim, w: CGFloat(width), h: CGFloat(height))
            }
            if sim.paused {
                drawCenterBanner(ctx, text: "PAUSED — F1 / P / OPTIONS", w: CGFloat(width), y: CGFloat(height) * 0.42)
            }
        } else {
            drawMenuOverlay(ctx: ctx, sim: sim, w: CGFloat(width), h: CGFloat(height))
        }

        tex.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: buf, bytesPerRow: width * 4)
        return tex
    }

    private func drawPill(_ ctx: CGContext, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, title: String, sub: String, titleColor: NSColor = .init(white: 0.96, alpha: 1)) {
        let path = CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: 9, cornerHeight: 9, transform: nil)
        ctx.setFillColor(CGColor(red: 0.04, green: 0.08, blue: 0.06, alpha: 0.72))
        ctx.addPath(path); ctx.fillPath()
        ctx.setStrokeColor(CGColor(red: 0.85, green: 0.78, blue: 0.44, alpha: 0.42))
        ctx.setLineWidth(1.2)
        ctx.addPath(path); ctx.strokePath()
        drawString(ctx, title, x: x + 13, y: y + 6, size: 15, bold: true, color: titleColor)
        drawString(ctx, sub, x: x + 13, y: y + 25, size: 11.5, bold: false, color: NSColor(red: 0.82, green: 0.86, blue: 0.80, alpha: 0.92))
    }

    private func drawCenterBanner(_ ctx: CGContext, text: String, w: CGFloat, y: CGFloat) {
        let bw: CGFloat = max(250, CGFloat(text.count) * 10.5 + 48)
        let bx = (w - bw) * 0.5
        let path = CGPath(roundedRect: CGRect(x: bx, y: y, width: bw, height: 42), cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.setFillColor(CGColor(red: 0.05, green: 0.16, blue: 0.10, alpha: 0.88))
        ctx.addPath(path); ctx.fillPath()
        ctx.setStrokeColor(CGColor(red: 0.95, green: 0.83, blue: 0.36, alpha: 0.95))
        ctx.setLineWidth(2)
        ctx.addPath(path); ctx.strokePath()
        drawString(ctx, text, x: bx + 24, y: y + 11, size: 17, bold: true, color: NSColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 1))
    }

    private func drawHUD(ctx: CGContext, sim: GameSim, w: CGFloat, h: CGFloat) {
        let lapStr = "LAP \(sim.lapNumber)" + (sim.phase == .race ? "/\(sim.raceLaps)" : "")
        drawPill(ctx, x: 22, y: 18, w: 132, h: 46, title: lapStr, sub: sim.track.id.shortName)

        switch sim.phase {
        case .practice:
            drawPill(ctx, x: w * 0.5 - 92, y: 18, w: 184, h: 46, title: "PRACTICE", sub: sim.demoActive ? "DEMO LAP" : sim.formatTime(sim.sessionTime - sim.lapStartTime))
        case .qualifying:
            let rem = sim.qualifyingRemaining
            let tc = rem < 15 ? NSColor(red: 0.96, green: 0.32, blue: 0.28, alpha: 1) : (rem < 60 ? NSColor(red: 0.96, green: 0.76, blue: 0.24, alpha: 1) : NSColor.white)
            drawPill(ctx, x: w * 0.5 - 104, y: 18, w: 208, h: 46, title: "QUALY \(sim.formatCountdown(rem))", sub: sim.bestLapTime != nil ? "F9 TO RACE" : "SET A LAP", titleColor: tc)
        case .startingLights:
            drawPill(ctx, x: w * 0.5 - 96, y: 18, w: 192, h: 46, title: "RACE START", sub: sim.player.engineRunning ? "ENG READY" : "HOLD T / Y")
        case .race, .finished:
            drawPill(ctx, x: w * 0.5 - 88, y: 18, w: 176, h: 46, title: "POS \(sim.playerPosition)/20", sub: sim.formatTime(sim.sessionTime - sim.lapStartTime))
        }

        drawPill(ctx, x: w - 172, y: 18, w: 150, h: 46, title: "BEST", sub: sim.bestLapTime.map { sim.formatTime($0) } ?? "--:--.-")
        if let banner = sim.alertBanner {
            drawCenterBanner(ctx, text: banner, w: w, y: 78)
        }
        if sim.phase == .practice, let c = sim.track.cornerName(at: sim.player.trackS) {
            drawPill(ctx, x: 22, y: 74, w: 276, h: 42, title: c.name.uppercased(), sub: "G\(c.gearHint) · \(c.note)")
        }
    }

    private func drawVintageDials(ctx: CGContext, sim: GameSim, w: CGFloat, h: CGFloat) {
        let p = sim.player
        // Authentic 1965 Lotus 33 R10 / Revs curved crackle-black instrument panel anchored at bottom-centre
        // behind the foreground 3D oxblood leather steering wheel. Rev counter sits FRONT AND CENTRE.
        let cx = w * 0.5
        // Scale purely with viewport height `h` to match the projected 3D steering wheel arch
        // on both 16:9 and ultrawide displays!
        let scale = max(1.00, min(1.85, h / 565.0))

        // Curved domed dash panel matching the Lotus 33 cockpit arch
        let leftX = cx - 224.0 * scale
        let rightX = cx + 224.0 * scale
        let shoulderY = h - 118.0 * scale
        let peakY = h - 166.0 * scale
        let cowlPath = CGMutablePath()
        cowlPath.move(to: CGPoint(x: leftX - 12 * scale, y: h + 40))
        cowlPath.addLine(to: CGPoint(x: leftX, y: shoulderY + 32 * scale))
        cowlPath.addQuadCurve(to: CGPoint(x: cx, y: peakY), control: CGPoint(x: cx - 150 * scale, y: peakY - 4 * scale))
        cowlPath.addQuadCurve(to: CGPoint(x: rightX, y: shoulderY + 32 * scale), control: CGPoint(x: cx + 150 * scale, y: peakY - 4 * scale))
        cowlPath.addLine(to: CGPoint(x: rightX + 12 * scale, y: h + 40))
        cowlPath.closeSubpath()

        // BRG outer coaming edge rim + dark crackle-black alloy dash face
        ctx.saveGState()
        ctx.addPath(cowlPath)
        ctx.setFillColor(CGColor(red: 0.055, green: 0.06, blue: 0.065, alpha: 0.94))
        ctx.fillPath()
        ctx.addPath(cowlPath)
        ctx.setStrokeColor(CGColor(red: 0.06, green: 0.28, blue: 0.13, alpha: 0.92))
        ctx.setLineWidth(6.5 * scale)
        ctx.strokePath()
        ctx.addPath(cowlPath)
        ctx.setStrokeColor(CGColor(red: 0.72, green: 0.75, blue: 0.74, alpha: 0.55))
        ctx.setLineWidth(1.6 * scale)
        ctx.strokePath()
        ctx.restoreGState()

        // Subtle crackle-finish silver rivets framing the panel perimeter (Lotus 33 R10 detail!)
        let rivetCol = CGColor(red: 0.76, green: 0.78, blue: 0.80, alpha: 0.9)
        let rivetPts: [CGPoint] = [
            CGPoint(x: cx - 196 * scale, y: h - 78 * scale),
            CGPoint(x: cx - 160 * scale, y: h - 122 * scale),
            CGPoint(x: cx - 98 * scale, y: h - 148 * scale),
            CGPoint(x: cx + 98 * scale, y: h - 148 * scale),
            CGPoint(x: cx + 160 * scale, y: h - 122 * scale),
            CGPoint(x: cx + 196 * scale, y: h - 78 * scale),
        ]
        for pt in rivetPts {
            ctx.setFillColor(rivetCol)
            ctx.fillEllipse(in: CGRect(x: pt.x - 2.6 * scale, y: pt.y - 2.6 * scale, width: 5.2 * scale, height: 5.2 * scale))
            ctx.setFillColor(CGColor(red: 0.18, green: 0.20, blue: 0.22, alpha: 0.8))
            ctx.fillEllipse(in: CGRect(x: pt.x - 0.8 * scale, y: pt.y - 0.8 * scale, width: 1.6 * scale, height: 1.6 * scale))
        }

        // Helper for crisp vintage white Dymo tape labels under every bulb / switch
        func drawTapeTag(_ text: String, cx tx: CGFloat, y ty: CGFloat) {
            let tw = max(24 * scale, CGFloat(text.count) * 6.0 * scale + 8 * scale)
            let th: CGFloat = 11.5 * scale
            let rect = CGRect(x: tx - tw * 0.5, y: ty, width: tw, height: th)
            ctx.setFillColor(CGColor(red: 0.92, green: 0.90, blue: 0.82, alpha: 0.94))
            ctx.fill(rect)
            ctx.setStrokeColor(CGColor(red: 0.14, green: 0.14, blue: 0.14, alpha: 0.8))
            ctx.setLineWidth(0.8 * scale)
            ctx.stroke(rect)
            drawString(ctx, text, x: tx - CGFloat(text.count) * 2.35 * scale, y: ty + 1.0 * scale, size: 7.8 * scale, bold: true, color: NSColor(white: 0.08, alpha: 1))
        }

        // Helper for round chrome-bezel warning jewel bulb with optional glow halo
        func drawBulb(cx bx: CGFloat, cy by: CGFloat, r br: CGFloat, litCol: CGColor, halo: CGColor?, label: String?) {
            if let hCol = halo {
                ctx.setFillColor(hCol)
                ctx.fillEllipse(in: CGRect(x: bx - br * 1.9, y: by - br * 1.9, width: br * 3.8, height: br * 3.8))
            }
            ctx.setFillColor(CGColor(red: 0.72, green: 0.75, blue: 0.78, alpha: 0.95))
            ctx.fillEllipse(in: CGRect(x: bx - br - 2.2 * scale, y: by - br - 2.2 * scale, width: (br + 2.2 * scale) * 2, height: (br + 2.2 * scale) * 2))
            ctx.setFillColor(litCol)
            ctx.fillEllipse(in: CGRect(x: bx - br, y: by - br, width: br * 2, height: br * 2))
            // Crisp specular dome highlight
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.34))
            ctx.fillEllipse(in: CGRect(x: bx - br * 0.55, y: by - br * 0.65, width: br * 0.72, height: br * 0.45))
            if let lbl = label {
                drawTapeTag(lbl, cx: bx, y: by + br + 4.0 * scale)
            }
        }

        // Helper for tiny chrome period toggle switch
        func drawToggle(cx tx: CGFloat, cy ty: CGFloat, up: Bool, label: String) {
            ctx.setFillColor(CGColor(red: 0.62, green: 0.65, blue: 0.68, alpha: 0.95))
            ctx.fillEllipse(in: CGRect(x: tx - 6 * scale, y: ty - 6 * scale, width: 12 * scale, height: 12 * scale))
            ctx.setFillColor(CGColor(red: 0.16, green: 0.18, blue: 0.20, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: tx - 3.2 * scale, y: ty - 3.2 * scale, width: 6.4 * scale, height: 6.4 * scale))
            ctx.setStrokeColor(CGColor(red: 0.88, green: 0.90, blue: 0.92, alpha: 1))
            ctx.setLineWidth(2.6 * scale)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: tx, y: ty))
            ctx.addLine(to: CGPoint(x: tx, y: ty + (up ? -9.5 : 8.5) * scale))
            ctx.strokePath()
            drawTapeTag(label, cx: tx, y: ty + 10.5 * scale)
        }

        // 1. FRONT & CENTRE HERO DIAL: 0–11,000 RPM Tachometer (10,200 rpm redline at 12 o'clock!)
        let tachR: CGFloat = 60.0 * scale
        let tachY = h - 76.0 * scale
        drawSmiths(ctx: ctx, cx: cx, cy: tachY, r: tachR, scale: scale, value: p.rpm, maxValue: 11000, redStart: 10200, label: "RPM ×1000", readout: p.engineRunning ? String(format: "%.1f", p.rpm / 1000.0) : "OFF", redlineAtTwelve: true)

        // Subtle peripheral RPM bar tucked cleanly right below the rev counter
        let barW: CGFloat = 74 * scale, barH: CGFloat = 4.5 * scale
        let barX = cx - barW * 0.5, barY = tachY + tachR + 6 * scale
        ctx.setFillColor(CGColor(red: 0.14, green: 0.16, blue: 0.16, alpha: 0.9))
        ctx.fill(CGRect(x: barX, y: barY, width: barW, height: barH))
        let uRPM = CGFloat(max(0, min(1, p.rpm / 10600.0)))
        ctx.setFillColor(p.rpm >= 10100 ? CGColor(red: 1.0, green: 0.20, blue: 0.14, alpha: 1) : (p.rpm >= 9200 ? CGColor(red: 0.98, green: 0.78, blue: 0.18, alpha: 1) : CGColor(red: 0.28, green: 0.80, blue: 0.44, alpha: 1)))
        ctx.fill(CGRect(x: barX, y: barY, width: barW * uRPM, height: barH))

        // 2. LEFT: 0–180 MPH Speedometer (secondary flank dial)
        let spdR: CGFloat = 42.0 * scale
        let spdX = cx - 126.0 * scale
        let spdY = h - 55.0 * scale
        drawSmiths(ctx: ctx, cx: spdX, cy: spdY, r: spdR, scale: scale, value: p.speedMPH, maxValue: 180, redStart: 155, label: "MPH", readout: String(format: "%3.0f", p.speedMPH))

        // 3. RIGHT: High-visibility Ivory Gear Badge
        let gr: CGFloat = 26.0 * scale
        let gx = cx + 120.0 * scale
        let gy = h - 62.0 * scale
        ctx.setFillColor(CGColor(red: 0.74, green: 0.76, blue: 0.78, alpha: 0.95))
        ctx.fillEllipse(in: CGRect(x: gx - gr - 3.5 * scale, y: gy - gr - 3.5 * scale, width: (gr + 3.5 * scale) * 2, height: (gr + 3.5 * scale) * 2))
        ctx.setFillColor(CGColor(red: 0.94, green: 0.90, blue: 0.78, alpha: 0.98))
        ctx.fillEllipse(in: CGRect(x: gx - gr, y: gy - gr, width: gr * 2, height: gr * 2))
        ctx.setStrokeColor(CGColor(red: 0.20, green: 0.18, blue: 0.16, alpha: 0.95))
        ctx.setLineWidth(2.4 * scale)
        ctx.strokeEllipse(in: CGRect(x: gx - gr, y: gy - gr, width: gr * 2, height: gr * 2))
        let gStr = p.gearDisplay
        drawString(ctx, gStr, x: gx - 8.2 * scale, y: gy - 15.5 * scale, size: 28 * scale, bold: true, color: NSColor(white: 0.08, alpha: 1))
        drawTapeTag("GEAR", cx: gx, y: gy + gr + 5 * scale)

        // 4. Labelled / iconified dashboard bulbs (every bulb has a clear meaning!)
        // SHIFT bulb (upper-right shoulder of central tachometer)
        let shCol: CGColor
        let shHalo: CGColor?
        if p.engineRunning && p.rpm >= 10100 {
            shCol = CGColor(red: 1.0, green: 0.16, blue: 0.10, alpha: 1.0)
            shHalo = CGColor(red: 1.0, green: 0.16, blue: 0.10, alpha: 0.34)
        } else if p.engineRunning && p.rpm >= 9400 {
            shCol = CGColor(red: 0.98, green: 0.74, blue: 0.12, alpha: 1.0)
            shHalo = CGColor(red: 0.98, green: 0.74, blue: 0.12, alpha: 0.28)
        } else {
            shCol = CGColor(red: 0.22, green: 0.10, blue: 0.09, alpha: 0.92)
            shHalo = nil
        }
        drawBulb(cx: cx + 78 * scale, cy: h - 122 * scale, r: 8.5 * scale, litCol: shCol, halo: shHalo, label: "SHIFT")

        // OIL / IGN bulb (far-left flank above IGN toggle)
        let oilCol = p.engineRunning
            ? CGColor(red: 0.20, green: 0.84, blue: 0.34, alpha: 0.98)
            : CGColor(red: 0.92, green: 0.18, blue: 0.14, alpha: 0.98)
        let oilHalo = p.engineRunning
            ? CGColor(red: 0.20, green: 0.84, blue: 0.34, alpha: 0.22)
            : CGColor(red: 0.92, green: 0.18, blue: 0.14, alpha: 0.28)
        drawBulb(cx: cx - 180 * scale, cy: h - 72 * scale, r: 7.0 * scale, litCol: oilCol, halo: oilHalo, label: "OIL")
        drawToggle(cx: cx - 180 * scale, cy: h - 36 * scale, up: p.engineRunning, label: "IGN")

        // BRK bulb (far-right flank above PUMP toggle)
        let braking = p.brakeApplied > 0.15
        let brkCol = braking
            ? CGColor(red: 0.98, green: 0.62, blue: 0.12, alpha: 0.98)
            : CGColor(red: 0.22, green: 0.16, blue: 0.08, alpha: 0.92)
        let brkHalo = braking ? CGColor(red: 0.98, green: 0.62, blue: 0.12, alpha: 0.30) : nil
        drawBulb(cx: cx + 178 * scale, cy: h - 72 * scale, r: 7.0 * scale, litCol: brkCol, halo: brkHalo, label: "BRK")
        drawToggle(cx: cx + 178 * scale, cy: h - 36 * scale, up: p.engineRunning, label: "PUMP")

        // Practice-only G-load / grip limit indicator bulb with a crisp traction-control SKID icon!
        // Strictly hidden in Qualifying & Race.
        if sim.phase == .practice {
            let gUse = p.speedMPH > 12.0 ? max(hypot(p.latG, p.longG * 0.65) / 1.25, max(p.frontSlip, p.rearSlip)) : 0.0
            let isRed = gUse >= 0.90
            let isAmber = !isRed && gUse >= 0.72
            let kx = cx - 78 * scale
            let ky = h - 122 * scale
            let kr: CGFloat = 12.0 * scale
            let bgCol: CGColor
            let haloCol: CGColor?
            let iconCol: CGColor
            if isRed {
                bgCol = CGColor(red: 0.94, green: 0.14, blue: 0.10, alpha: 0.98)
                haloCol = CGColor(red: 1.0, green: 0.16, blue: 0.12, alpha: 0.38)
                iconCol = CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.98)
            } else if isAmber {
                bgCol = CGColor(red: 0.96, green: 0.70, blue: 0.12, alpha: 0.98)
                haloCol = CGColor(red: 0.98, green: 0.72, blue: 0.14, alpha: 0.32)
                iconCol = CGColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 0.96)
            } else {
                bgCol = CGColor(red: 0.11, green: 0.12, blue: 0.12, alpha: 0.94)
                haloCol = nil
                iconCol = CGColor(red: 0.44, green: 0.46, blue: 0.44, alpha: 0.78)
            }
            if let hCol = haloCol {
                ctx.setFillColor(hCol)
                ctx.fillEllipse(in: CGRect(x: kx - kr * 1.85, y: ky - kr * 1.85, width: kr * 3.7, height: kr * 3.7))
            }
            // Chrome bezel + recessed dark glass bulb lens
            ctx.setFillColor(CGColor(red: 0.74, green: 0.76, blue: 0.78, alpha: 0.96))
            ctx.fillEllipse(in: CGRect(x: kx - kr - 2.2 * scale, y: ky - kr - 2.2 * scale, width: (kr + 2.2 * scale) * 2, height: (kr + 2.2 * scale) * 2))
            ctx.setFillColor(bgCol)
            ctx.fillEllipse(in: CGRect(x: kx - kr, y: ky - kr, width: kr * 2, height: kr * 2))

            // Draw classic traction-control / skid icon: rear car silhouette over two wavy tyre tracks
            ctx.saveGState()
            ctx.setFillColor(iconCol)
            ctx.setStrokeColor(iconCol)
            ctx.setLineWidth(1.6 * scale)
            ctx.setLineCap(.round)
            // Car roof & body silhouette
            let carBody = CGPath(roundedRect: CGRect(x: kx - 6.0 * scale, y: ky - 3.6 * scale, width: 12.0 * scale, height: 3.8 * scale), cornerWidth: 1.5 * scale, cornerHeight: 1.5 * scale, transform: nil)
            ctx.addPath(carBody); ctx.fillPath()
            let carRoof = CGMutablePath()
            carRoof.move(to: CGPoint(x: kx - 4.0 * scale, y: ky - 3.4 * scale))
            carRoof.addLine(to: CGPoint(x: kx - 2.5 * scale, y: ky - 6.8 * scale))
            carRoof.addLine(to: CGPoint(x: kx + 2.5 * scale, y: ky - 6.8 * scale))
            carRoof.addLine(to: CGPoint(x: kx + 4.0 * scale, y: ky - 3.4 * scale))
            carRoof.closeSubpath()
            ctx.addPath(carRoof); ctx.fillPath()
            // Two little tyres sitting on wavy skid marks
            ctx.fill(CGRect(x: kx - 5.2 * scale, y: ky - 0.1 * scale, width: 2.8 * scale, height: 2.2 * scale))
            ctx.fill(CGRect(x: kx + 2.4 * scale, y: ky - 0.1 * scale, width: 2.8 * scale, height: 2.2 * scale))
            for sxOff in [CGFloat(-3.8), CGFloat(3.8)] {
                let bx = kx + sxOff * scale
                ctx.move(to: CGPoint(x: bx - 0.8 * scale, y: ky + 2.6 * scale))
                ctx.addCurve(
                    to: CGPoint(x: bx - 0.6 * scale, y: ky + 8.0 * scale),
                    control1: CGPoint(x: bx + 2.0 * scale, y: ky + 4.4 * scale),
                    control2: CGPoint(x: bx - 2.8 * scale, y: ky + 6.2 * scale)
                )
                ctx.strokePath()
            }
            ctx.restoreGState()
            // Subtle glass dome highlight
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
            ctx.fillEllipse(in: CGRect(x: kx - kr * 0.55, y: ky - kr * 0.72, width: kr * 0.9, height: kr * 0.42))
            drawTapeTag("GRIP", cx: kx, y: ky + kr + 3.5 * scale)
        }
    }

    private func drawChaseDials(ctx: CGContext, sim: GameSim, w: CGFloat, h: CGFloat) {
        let p = sim.player
        let sc = max(0.85, min(1.20, h / 768.0))
        // Bottom-left: compact speedometer
        let spdR: CGFloat = 46 * sc
        drawSmiths(ctx: ctx, cx: 74 * sc, cy: h - 72 * sc, r: spdR, scale: sc * 0.90, value: p.speedMPH, maxValue: 180, redStart: 155, label: "MPH", readout: String(format: "%3.0f", p.speedMPH))
        // Bottom-right: compact tachometer + ivory gear badge beside it
        let tachR: CGFloat = 50 * sc
        let tachX = w - 76 * sc
        drawSmiths(ctx: ctx, cx: tachX, cy: h - 76 * sc, r: tachR, scale: sc * 0.92, value: p.rpm, maxValue: 11000, redStart: 10200, label: "RPM ×1000", readout: p.engineRunning ? String(format: "%.1f", p.rpm / 1000.0) : "OFF", redlineAtTwelve: true)
        let gr: CGFloat = 24 * sc
        let gx = tachX - tachR - 42 * sc
        let gy = h - 54 * sc
        ctx.setFillColor(CGColor(red: 0.74, green: 0.76, blue: 0.78, alpha: 0.95))
        ctx.fillEllipse(in: CGRect(x: gx - gr - 3 * sc, y: gy - gr - 3 * sc, width: (gr + 3 * sc) * 2, height: (gr + 3 * sc) * 2))
        ctx.setFillColor(CGColor(red: 0.94, green: 0.90, blue: 0.78, alpha: 0.98))
        ctx.fillEllipse(in: CGRect(x: gx - gr, y: gy - gr, width: gr * 2, height: gr * 2))
        drawCenteredString(ctx, p.gearDisplay, cx: gx, y: gy - 15 * sc, size: 26 * sc, bold: true, color: NSColor(white: 0.08, alpha: 1))
    }

    private func drawSmiths(ctx: CGContext, cx: CGFloat, cy: CGFloat, r: CGFloat, scale: CGFloat, value: Double, maxValue: Double, redStart: Double, label: String, readout: String, redlineAtTwelve: Bool = false) {
        // Outer chrome bezel
        let bz = 3.8 * scale
        ctx.setFillColor(CGColor(red: 0.78, green: 0.80, blue: 0.82, alpha: 0.95))
        ctx.fillEllipse(in: CGRect(x: cx - r - bz, y: cy - r - bz, width: (r + bz) * 2, height: (r + bz) * 2))
        // Dark face
        ctx.setFillColor(CGColor(red: 0.06, green: 0.07, blue: 0.08, alpha: 0.92))
        ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        // Ticks — when `redlineAtTwelve` is true (authentic period mechanic trick!),
        // rotate the dial so `redStart` (10,200 rpm optimal upshift) points STRAIGHT UP at 12 o'clock (0 rad)!
        let sweep: CGFloat = 4.70
        let redFrac = CGFloat(redStart / maxValue)
        let startA: CGFloat = redlineAtTwelve ? (-sweep * redFrac) : -2.35
        for i in 0...24 {
            let u = Double(i) / 24.0
            let a = startA + sweep * CGFloat(u)
            let isMajor = i % 4 == 0
            let len: CGFloat = (isMajor ? 9.5 : 4.8) * scale
            ctx.setStrokeColor(u >= redStart / maxValue ? CGColor(red: 0.92, green: 0.22, blue: 0.18, alpha: 1) : CGColor(red: 0.92, green: 0.90, blue: 0.84, alpha: 1))
            ctx.setLineWidth((isMajor ? 2.1 : 1.0) * scale)
            ctx.move(to: CGPoint(x: cx + sin(a) * (r - 3.5 * scale), y: cy - cos(a) * (r - 3.5 * scale)))
            ctx.addLine(to: CGPoint(x: cx + sin(a) * (r - 3.5 * scale - len), y: cy - cos(a) * (r - 3.5 * scale - len)))
            ctx.strokePath()
        }
        // Subtle 12 o'clock shift-point triangle mark on rotated tachometer
        if redlineAtTwelve {
            ctx.setFillColor(CGColor(red: 0.96, green: 0.24, blue: 0.18, alpha: 0.95))
            ctx.move(to: CGPoint(x: cx, y: cy - r + 12.5 * scale))
            ctx.addLine(to: CGPoint(x: cx - 4.2 * scale, y: cy - r + 4.5 * scale))
            ctx.addLine(to: CGPoint(x: cx + 4.2 * scale, y: cy - r + 4.5 * scale))
            ctx.closePath(); ctx.fillPath()
        }
        let lblSize = 8.8 * scale
        let rdSize = 12.8 * scale
        drawCenteredString(ctx, label, cx: cx, y: cy + 10.5 * scale, size: lblSize, bold: true, color: NSColor(white: 0.82, alpha: 1))
        drawCenteredString(ctx, readout, cx: cx, y: cy + 21.5 * scale, size: rdSize, bold: true, color: NSColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 1))
        // Orange needle
        let u = CGFloat(max(0, min(1, value / maxValue)))
        let ang = startA + sweep * u
        ctx.setStrokeColor(CGColor(red: 0.96, green: 0.42, blue: 0.14, alpha: 1))
        ctx.setLineWidth(2.8 * scale)
        ctx.move(to: CGPoint(x: cx, y: cy))
        ctx.addLine(to: CGPoint(x: cx + sin(ang) * (r - 9.5 * scale), y: cy - cos(ang) * (r - 9.5 * scale)))
        ctx.strokePath()
        ctx.setFillColor(CGColor(red: 0.78, green: 0.79, blue: 0.80, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: cx - 4.8 * scale, y: cy - 4.8 * scale, width: 9.6 * scale, height: 9.6 * scale))
        // Subtle diagonal glass reflection
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
        ctx.fillEllipse(in: CGRect(x: cx - r * 0.72, y: cy - r * 0.82, width: r * 1.15, height: r * 0.58))
    }

    private func drawMiniMap(ctx: CGContext, sim: GameSim, w: CGFloat, h: CGFloat) {
        let mw: CGFloat = 158, mh: CGFloat = 132
        let mx = w - mw - 22, my: CGFloat = 76
        let path = CGPath(roundedRect: CGRect(x: mx, y: my, width: mw, height: mh), cornerWidth: 9, cornerHeight: 9, transform: nil)
        ctx.setFillColor(CGColor(red: 0.04, green: 0.08, blue: 0.06, alpha: 0.68))
        ctx.addPath(path); ctx.fillPath()
        let trk = sim.track
        let sc = min((mw - 24) / CGFloat(max(1, trk.maxX - trk.minX)), (mh - 24) / CGFloat(max(1, trk.maxZ - trk.minZ)))
        let ox = mx + mw * 0.5 - CGFloat(trk.minX + trk.maxX) * 0.5 * sc
        let oy = my + mh * 0.5 + CGFloat(trk.minZ + trk.maxZ) * 0.5 * sc
        func pt(_ x: Double, _ z: Double) -> CGPoint { CGPoint(x: ox + CGFloat(x) * sc, y: oy - CGFloat(z) * sc) }
        ctx.setStrokeColor(CGColor(red: 0.84, green: 0.86, blue: 0.82, alpha: 0.90))
        ctx.setLineWidth(2.0)
        for i in stride(from: 0, to: trk.count, by: 3) {
            let p0 = trk.points[i]
            let p = pt(p0.x, p0.z)
            if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
        }
        ctx.closePath(); ctx.strokePath()
        let s0 = pt(trk.points[0].x, trk.points[0].z)
        ctx.setFillColor(CGColor(red: 0.96, green: 0.84, blue: 0.25, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: s0.x - 3.5, y: s0.y - 3.5, width: 7, height: 7))
        for r in sim.rivals where !r.retired {
            let rp = pt(r.x, r.z); let c = r.profile.livery.bodyRGB
            ctx.setFillColor(CGColor(red: CGFloat(c.0)/255, green: CGFloat(c.1)/255, blue: CGFloat(c.2)/255, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: rp.x - 2.5, y: rp.y - 2.5, width: 5, height: 5))
        }
        let pp = pt(sim.player.x, sim.player.z)
        ctx.setFillColor(CGColor(red: 0.98, green: 0.90, blue: 0.26, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: pp.x - 4.2, y: pp.y - 4.2, width: 8.4, height: 8.4))
    }

    private func drawMenuOverlay(ctx: CGContext, sim: GameSim, w: CGFloat, h: CGFloat) {
        let gold = NSColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 1)
        let cream = NSColor(red: 0.94, green: 0.94, blue: 0.90, alpha: 1)
        let sage = NSColor(red: 0.72, green: 0.86, blue: 0.74, alpha: 1)

        switch sim.screen {
        case .title:
            ctx.setFillColor(CGColor(red: 0.02, green: 0.06, blue: 0.04, alpha: 0.30))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            drawCenteredString(ctx, "F1 GP 65", cx: w * 0.5, y: h * 0.12, size: 80, bold: true, color: gold)
            drawCenteredString(ctx, "1965 HISTORIC GRAND PRIX · METAL 3D", cx: w * 0.5, y: h * 0.12 + 88, size: 17, bold: true, color: cream)
            let cw: CGFloat = 500
            let bx = (w - cw) * 0.5, by = h * 0.77
            let card = CGPath(roundedRect: CGRect(x: bx, y: by, width: cw, height: 90), cornerWidth: 12, cornerHeight: 12, transform: nil)
            ctx.setFillColor(CGColor(red: 0.03, green: 0.09, blue: 0.06, alpha: 0.80)); ctx.addPath(card); ctx.fillPath()
            ctx.setStrokeColor(CGColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 0.88)); ctx.setLineWidth(2); ctx.addPath(card); ctx.strokePath()
            drawCenteredString(ctx, "FOUR CLASSIC BRITISH CIRCUITS · 1.5-LITRE V8 ERA", cx: w * 0.5, y: by + 19, size: 14, bold: false, color: cream)
            drawCenteredString(ctx, "PRESS SPACE / RETURN / CROSS TO START", cx: w * 0.5, y: by + 49, size: 16.5, bold: true, color: gold)

        case .tracks:
            ctx.setFillColor(CGColor(red: 0.03, green: 0.08, blue: 0.05, alpha: 0.68))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            drawString(ctx, "SELECT CIRCUIT", x: w * 0.5 - 135, y: 36, size: 38, bold: true, color: gold)
            let ids = TrackID.allCases
            let gap: CGFloat = 22
            let cols = 2
            let rows = (ids.count + cols - 1) / cols
            let cw: CGFloat = min(500, (w - 110 - CGFloat(cols - 1) * gap) / CGFloat(cols))
            let ch: CGFloat = min(240, (h - 196 - CGFloat(rows - 1) * gap) / CGFloat(rows))
            let sy: CGFloat = 104
            for (i, id) in ids.enumerated() {
                let row = i / cols
                let col = i % cols
                let rowW = CGFloat(cols) * cw + CGFloat(cols - 1) * gap
                let x = (w - rowW) * 0.5 + CGFloat(col) * (cw + gap)
                let y = sy + CGFloat(row) * (ch + gap)
                let td = TrackData.load(id)
                let sel = (i == sim.menuCursor)
                let cp = CGPath(roundedRect: CGRect(x: x, y: y, width: cw, height: ch), cornerWidth: 12, cornerHeight: 12, transform: nil)
                ctx.setFillColor(sel ? CGColor(red: 0.10, green: 0.28, blue: 0.17, alpha: 0.88) : CGColor(red: 0.06, green: 0.12, blue: 0.09, alpha: 0.82))
                ctx.addPath(cp); ctx.fillPath()
                ctx.setStrokeColor(sel ? CGColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 1) : CGColor(red: 0.32, green: 0.42, blue: 0.35, alpha: 0.7))
                ctx.setLineWidth(sel ? 3 : 1.2); ctx.addPath(cp); ctx.strokePath()
                drawString(ctx, "\(i + 1). \(td.name.uppercased())", x: x + 18, y: y + 18, size: 22, bold: true, color: sel ? gold : cream)
                let cleanEvt = td.event.replacingOccurrences(of: " (Clean-Room)", with: "")
                drawString(ctx, cleanEvt, x: x + 18, y: y + 48, size: 13.5, bold: true, color: sage)
                drawString(ctx, String(format: "%.2f km · %.1f m wide · Clean-Room OSM", td.lengthMetres / 1000, td.roadWidthMetres), x: x + 18, y: y + 70, size: 12.5, bold: false, color: cream)
                let shortNote = td.eraNote.replacingOccurrences(of: " (OSM ODbL)", with: "")
                drawString(ctx, shortNote, x: x + 18, y: y + ch - 30, size: 11.5, bold: false, color: cream)
                // Crisp track outline preview on right side of card
                let mapBoxW = min(170, cw * 0.36)
                let mapBoxH = ch - 76
                let sc = min((mapBoxW - 18) / CGFloat(max(1, td.maxX - td.minX)), (mapBoxH - 18) / CGFloat(max(1, td.maxZ - td.minZ)))
                let ox = x + cw - mapBoxW * 0.5 - 12 - CGFloat(td.minX + td.maxX) * 0.5 * sc
                let oy = y + 38 + mapBoxH * 0.5 + CGFloat(td.minZ + td.maxZ) * 0.5 * sc
                ctx.setStrokeColor(sel ? CGColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 1) : CGColor(red: 0.72, green: 0.78, blue: 0.74, alpha: 0.9))
                ctx.setLineWidth(2.6)
                for k in stride(from: 0, to: td.count, by: 4) {
                    let pt = td.points[k]
                    let p = CGPoint(x: ox + CGFloat(pt.x) * sc, y: oy - CGFloat(pt.z) * sc)
                    if k == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
                }
                ctx.closePath(); ctx.strokePath()
            }
            drawString(ctx, "1–\(ids.count) / D-PAD · SPACE / CROSS · F7 DEMO LAP", x: w * 0.5 - 190, y: h - 54, size: 14, bold: true, color: cream)
            drawString(ctx, "Track data © OpenStreetMap contributors (ODbL) · openstreetmap.org/copyright", x: w * 0.5 - 220, y: h - 28, size: 11, bold: false, color: NSColor(white: 0.78, alpha: 0.85))

        case .session:
            ctx.setFillColor(CGColor(red: 0.03, green: 0.08, blue: 0.05, alpha: 0.65))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            drawString(ctx, sim.track.name.uppercased(), x: w * 0.5 - 150, y: 58, size: 42, bold: true, color: gold)
            let opts = [
                "PRACTICE SESSION (FREE LAPS + RACING LINE)",
                "COMPETITION — \(sim.raceLaps) LAPS · \(sim.raceClass.displayName)",
                "RACE LENGTH: \(sim.raceLaps) LAPS (←/→)",
                "OPPONENT CLASS: \(sim.raceClass.displayName) (←/→)",
                "DRIVER: \(sim.playerName)",
            ]
            for (i, label) in opts.enumerated() {
                let y = 172 + CGFloat(i) * 72
                let sel = (i == sim.menuCursor)
                let rp = CGPath(roundedRect: CGRect(x: w * 0.5 - 290, y: y, width: 580, height: 54), cornerWidth: 10, cornerHeight: 10, transform: nil)
                ctx.setFillColor(sel ? CGColor(red: 0.11, green: 0.30, blue: 0.18, alpha: 0.90) : CGColor(red: 0.06, green: 0.12, blue: 0.09, alpha: 0.80))
                ctx.addPath(rp); ctx.fillPath()
                ctx.setStrokeColor(sel ? CGColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 1) : CGColor(red: 0.32, green: 0.42, blue: 0.35, alpha: 0.7))
                ctx.setLineWidth(sel ? 2.5 : 1); ctx.addPath(rp); ctx.strokePath()
                drawString(ctx, label, x: w * 0.5 - 266, y: y + 17, size: 17, bold: true, color: sel ? gold : cream)
            }

        case .driverName:
            ctx.setFillColor(CGColor(red: 0.03, green: 0.08, blue: 0.05, alpha: 0.72))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            drawString(ctx, "ENTER DRIVER NAME", x: w * 0.5 - 165, y: 180, size: 36, bold: true, color: gold)
            let rp = CGPath(roundedRect: CGRect(x: w * 0.5 - 220, y: 260, width: 440, height: 70), cornerWidth: 10, cornerHeight: 10, transform: nil)
            ctx.setFillColor(CGColor(red: 0.07, green: 0.15, blue: 0.10, alpha: 0.92)); ctx.addPath(rp); ctx.fillPath()
            ctx.setStrokeColor(CGColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 1)); ctx.setLineWidth(2.5); ctx.addPath(rp); ctx.strokePath()
            drawString(ctx, sim.playerName + "_", x: w * 0.5 - 180, y: 279, size: 28, bold: true, color: cream)

        case .pits:
            // Cap slider panel width to match the Lotus 33's length cleanly on ultrawide / Full Screen monitors!
            let panelW = min(740.0, w - 96.0)
            let panelX = (w - panelW) * 0.5
            // Clean readable header pill so title never clashes with sky or trees behind it
            let headerRect = CGRect(x: panelX, y: 24, width: panelW, height: 74)
            let hp = CGPath(roundedRect: headerRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
            ctx.setFillColor(CGColor(red: 0.04, green: 0.09, blue: 0.06, alpha: 0.72))
            ctx.addPath(hp); ctx.fillPath()
            ctx.setStrokeColor(CGColor(red: 0.85, green: 0.78, blue: 0.44, alpha: 0.45))
            ctx.setLineWidth(1.2); ctx.addPath(hp); ctx.strokePath()
            drawString(ctx, "THE PITS — \(sim.track.name.uppercased())", x: panelX + 22, y: 31, size: 33, bold: true, color: gold)
            drawString(ctx, "CAR SETUP · NO WINGS · SAVED PER TRACK", x: panelX + 22, y: 71, size: 13.5, bold: true, color: cream)
            let s = sim.setup
            let rows: [(String, Int, String, String)] = [
                ("FINAL DRIVE", s.finalDrive, "\(s.finalDriveLabel) · ~\(s.estimatedTopSpeedMPH) MPH", "LEFT: quicker out of bends   |   RIGHT: higher top speed"),
                ("BRAKE BIAS", s.brakeBias, "\(s.frontBrakePercent)% F / \(100 - s.frontBrakePercent)% R", "LEFT: sharper turn-in brake  |   RIGHT: steadier straight braking"),
                ("ANTI-ROLL BALANCE", s.antiRoll, s.antiRollLabel, "LEFT: agile, looser drift    |   RIGHT: planted rear, mild understeer"),
            ]
            for (i, sl) in rows.enumerated() {
                let y = h - 344 + CGFloat(i) * 94
                let sel = (i == sim.pitSliderIndex)
                let rp = CGPath(roundedRect: CGRect(x: panelX, y: y, width: panelW, height: 82), cornerWidth: 10, cornerHeight: 10, transform: nil)
                ctx.setFillColor(sel ? CGColor(red: 0.08, green: 0.24, blue: 0.14, alpha: 0.84) : CGColor(red: 0.04, green: 0.09, blue: 0.06, alpha: 0.72))
                ctx.addPath(rp); ctx.fillPath()
                ctx.setStrokeColor(sel ? CGColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 1) : CGColor(red: 0.45, green: 0.54, blue: 0.46, alpha: 0.5))
                ctx.setLineWidth(sel ? 2.5 : 1); ctx.addPath(rp); ctx.strokePath()
                drawString(ctx, "\(i + 1). \(sl.0)", x: panelX + 22, y: y + 10, size: 17, bold: true, color: sel ? gold : cream)
                drawString(ctx, "\(sl.1)/40  (\(sl.2))", x: panelX + panelW - 265, y: y + 11, size: 14.5, bold: true, color: cream)
                let bx = panelX + 22, by = y + 40, bw = panelW - 44
                ctx.setFillColor(CGColor(red: 0.12, green: 0.18, blue: 0.14, alpha: 0.9))
                ctx.fill(CGRect(x: bx, y: by, width: bw, height: 14))
                let fw = bw * CGFloat(sl.1 - 1) / 39.0
                ctx.setFillColor(sel ? CGColor(red: 0.96, green: 0.80, blue: 0.28, alpha: 1) : CGColor(red: 0.36, green: 0.66, blue: 0.44, alpha: 1))
                ctx.fill(CGRect(x: bx, y: by, width: fw, height: 14))
                ctx.setFillColor(CGColor(red: 0.98, green: 0.98, blue: 0.95, alpha: 1))
                ctx.fill(CGRect(x: bx + fw - 4, y: by - 3, width: 8, height: 20))
                drawString(ctx, sl.3, x: panelX + 22, y: y + 60, size: 11.5, bold: false, color: NSColor(white: 0.84, alpha: 1))
            }
            drawString(ctx, "↑/↓ SLIDER · ←/→ ADJUST · R / Y / △ RESET TO RECOMMENDED · SPACE / CROSS TO TRACK", x: panelX, y: h - 42, size: 13.5, bold: true, color: gold)

        case .grid:
            ctx.setFillColor(CGColor(red: 0.03, green: 0.08, blue: 0.05, alpha: 0.72))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            drawCenteredString(ctx, "STARTING GRID — \(sim.track.name.uppercased())", cx: w * 0.5, y: 26, size: 32, bold: true, color: gold)
            drawCenteredString(ctx, "\(sim.raceClass.displayName) · \(sim.raceLaps)-LAP GRAND PRIX", cx: w * 0.5, y: 62, size: 13, bold: true, color: sage)

            let topY: CGFloat = 94
            let bottomY: CGFloat = h - 62
            let availH = max(260, bottomY - topY)
            let stagger: CGFloat = min(20, availH * 0.028)
            let rowPitch = max(28, (availH - stagger) / 10.0)
            let rowH = min(56, max(24, rowPitch * 0.78))
            let colGap: CGFloat = 28
            let colW = min(640, (w - 96 - colGap) * 0.5)
            let startX = (w - (colW * 2 + colGap)) * 0.5
            let fontSz = max(12.5, min(17.5, rowH * 0.36))
            let showTeam = colW >= 390
            let poleTime = sim.gridOrder.compactMap { sim.qualifyingTimes[$0] }.min()

            for row in 0..<10 {
                for col in 0..<2 {
                    let pos = row * 2 + col
                    guard pos < sim.gridOrder.count else { continue }
                    let did = sim.gridOrder[pos]; let prof = sim.profiles[did]
                    let x = startX + CGFloat(col) * (colW + colGap)
                    let y = topY + CGFloat(row) * rowPitch + (col == 1 ? stagger : 0)
                    let rp = CGPath(roundedRect: CGRect(x: x, y: y, width: colW, height: rowH), cornerWidth: 6, cornerHeight: 6, transform: nil)
                    ctx.setFillColor(prof.isPlayer ? CGColor(red: 0.12, green: 0.34, blue: 0.19, alpha: 0.92) : CGColor(red: 0.05, green: 0.11, blue: 0.08, alpha: 0.84))
                    ctx.addPath(rp); ctx.fillPath()
                    ctx.setStrokeColor(prof.isPlayer ? CGColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 0.95) : CGColor(red: 0.32, green: 0.42, blue: 0.35, alpha: 0.45))
                    ctx.setLineWidth(prof.isPlayer ? 2.0 : 0.9); ctx.addPath(rp); ctx.strokePath()

                    let textY = y + (rowH - fontSz * 1.15) * 0.5
                    drawString(ctx, "P\(pos + 1)", x: x + 12, y: textY, size: fontSz, bold: true, color: gold)
                    let c = prof.livery.bodyRGB
                    let sc = prof.livery.stripeRGB
                    let swSz = min(18, rowH * 0.42)
                    let swY = y + (rowH - swSz) * 0.5
                    ctx.setFillColor(CGColor(red: CGFloat(c.0)/255, green: CGFloat(c.1)/255, blue: CGFloat(c.2)/255, alpha: 1))
                    ctx.fill(CGRect(x: x + 52, y: swY, width: swSz, height: swSz))
                    ctx.setFillColor(CGColor(red: CGFloat(sc.0)/255, green: CGFloat(sc.1)/255, blue: CGFloat(sc.2)/255, alpha: 1))
                    ctx.fill(CGRect(x: x + 52 + swSz * 0.36, y: swY, width: swSz * 0.28, height: swSz))

                    let nameStr = "#\(prof.carNumber) \(prof.name)"
                    drawString(ctx, nameStr, x: x + 62 + swSz, y: textY, size: fontSz, bold: prof.isPlayer, color: cream)
                    if showTeam {
                        drawString(ctx, prof.livery.teamName, x: x + colW * 0.52, y: textY + 1, size: fontSz * 0.80, bold: false, color: sage)
                    }
                    let qTimeStr: String
                    let qCol: NSColor
                    if let qt = sim.qualifyingTimes[did] {
                        if pos == 0 || poleTime == nil {
                            qTimeStr = sim.formatTime(qt)
                            qCol = gold
                        } else {
                            let gap = max(0, qt - poleTime!)
                            qTimeStr = String(format: "%@ (+%.1f)", sim.formatTime(qt), gap)
                            qCol = cream
                        }
                    } else {
                        qTimeStr = "NO TIME"
                        qCol = NSColor(white: 0.65, alpha: 0.9)
                    }
                    let qFont = CTFontCreateWithName("HelveticaNeue-CondensedBold" as CFString, fontSz * 0.90, nil)
                    let qLine = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, qTimeStr as CFString, [kCTFontAttributeName: qFont, kCTForegroundColorAttributeName: qCol.cgColor] as CFDictionary)!)
                    let qW = CGFloat(CTLineGetTypographicBounds(qLine, nil, nil, nil))
                    drawString(ctx, qTimeStr, x: x + colW - qW - 14, y: textY + 0.5, size: fontSz * 0.90, bold: true, color: qCol)
                }
            }
            drawCenteredString(ctx, "PRESS SPACE / RETURN / CROSS FOR RACE START", cx: w * 0.5, y: h - 42, size: 15, bold: true, color: gold)

        case .results:
            ctx.setFillColor(CGColor(red: 0.03, green: 0.08, blue: 0.05, alpha: 0.72))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            drawCenteredString(ctx, "RACE CLASSIFICATION — \(sim.track.name.uppercased())", cx: w * 0.5, y: 26, size: 32, bold: true, color: gold)
            drawCenteredString(ctx, "FINISHED P\(sim.lastFinishPlace) · BEST \(sim.bestLapTime.map { sim.formatTime($0) } ?? "--:--.-")", cx: w * 0.5, y: 62, size: 16, bold: true, color: cream)

            let topY: CGFloat = 98
            let bottomY: CGFloat = h - 62
            let rowPitch = max(28, (bottomY - topY) / 10.0)
            let rowH = min(54, max(24, rowPitch * 0.78))
            let colGap: CGFloat = 28
            let colW = min(640, (w - 96 - colGap) * 0.5)
            let startX = (w - (colW * 2 + colGap)) * 0.5
            let fontSz = max(12.5, min(17.0, rowH * 0.36))
            for i in 0..<min(20, sim.standings.count) {
                let col = i / 10
                let row = i % 10
                let did = sim.standings[i]; let prof = sim.profiles[did]
                let x = startX + CGFloat(col) * (colW + colGap)
                let y = topY + CGFloat(row) * rowPitch
                let rp = CGPath(roundedRect: CGRect(x: x, y: y, width: colW, height: rowH), cornerWidth: 6, cornerHeight: 6, transform: nil)
                ctx.setFillColor(prof.isPlayer ? CGColor(red: 0.12, green: 0.34, blue: 0.19, alpha: 0.92) : CGColor(red: 0.05, green: 0.11, blue: 0.08, alpha: 0.84))
                ctx.addPath(rp); ctx.fillPath()
                ctx.setStrokeColor(prof.isPlayer ? CGColor(red: 0.96, green: 0.84, blue: 0.36, alpha: 0.95) : CGColor(red: 0.32, green: 0.42, blue: 0.35, alpha: 0.45))
                ctx.setLineWidth(prof.isPlayer ? 2.0 : 0.9); ctx.addPath(rp); ctx.strokePath()
                let textY = y + (rowH - fontSz * 1.15) * 0.5
                drawString(ctx, "P\(i + 1)", x: x + 12, y: textY, size: fontSz, bold: true, color: gold)
                let c = prof.livery.bodyRGB
                let swSz = min(18, rowH * 0.42)
                ctx.setFillColor(CGColor(red: CGFloat(c.0)/255, green: CGFloat(c.1)/255, blue: CGFloat(c.2)/255, alpha: 1))
                ctx.fill(CGRect(x: x + 52, y: y + (rowH - swSz) * 0.5, width: swSz, height: swSz))
                drawString(ctx, "#\(prof.carNumber) \(prof.name)", x: x + 62 + swSz, y: textY, size: fontSz, bold: prof.isPlayer, color: cream)
                if colW >= 390 {
                    drawString(ctx, prof.livery.teamName, x: x + colW * 0.58, y: textY + 1, size: fontSz * 0.82, bold: false, color: sage)
                }
            }
            drawCenteredString(ctx, "PRESS SPACE / RETURN / CROSS TO CONTINUE", cx: w * 0.5, y: h - 42, size: 15, bold: true, color: gold)
        case .racing: break
        }
    }

    private func drawString(_ ctx: CGContext, _ text: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool, color: NSColor) {
        let font = CTFontCreateWithName((bold ? "HelveticaNeue-CondensedBold" : "HelveticaNeue-Medium") as CFString, size, nil)
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color.cgColor]
        let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.saveGState()
        // Context is flipped top-down; flip text locally right-side-up!
        ctx.translateBy(x: x, y: y + size * 0.92)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func drawCenteredString(_ ctx: CGContext, _ text: String, cx: CGFloat, y: CGFloat, size: CGFloat, bold: Bool, color: NSColor) {
        let font = CTFontCreateWithName((bold ? "HelveticaNeue-CondensedBold" : "HelveticaNeue-Medium") as CFString, size, nil)
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color.cgColor]
        let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        ctx.saveGState()
        ctx.translateBy(x: cx - width * 0.5, y: y + size * 0.92)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// Offscreen snapshot helper for automated visual inspection (`--snapshot <dir>`).
    func renderOffscreen(sim: GameSim, width: Int, height: Int, now: Double) -> [UInt8]? {
        let cd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        cd.usage = [.renderTarget, .shaderRead]
        cd.storageMode = .shared
        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        dd.usage = [.renderTarget]
        dd.storageMode = .private
        guard let colorTex = device.makeTexture(descriptor: cd),
              let depthTex = device.makeTexture(descriptor: dd),
              let cmd = commandQueue.makeCommandBuffer()
        else { return nil }
        encodeFrame(sim: sim, target: colorTex, depthTex: depthTex, width: width, height: height, now: now, cmd: cmd)
        cmd.commit()
        cmd.waitUntilCompleted()
        var bgra = [UInt8](repeating: 0, count: width * height * 4)
        colorTex.getBytes(&bgra, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        // Convert BGRA -> RGBA for ImageIO
        var rgba = bgra
        var i = 0
        while i < rgba.count {
            rgba[i] = bgra[i + 2]
            rgba[i + 2] = bgra[i]
            rgba[i + 3] = 255
            i += 4
        }
        return rgba
    }
}
