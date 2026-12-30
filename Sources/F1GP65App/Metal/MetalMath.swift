import simd

/// Clean 4x4 column-major matrix helpers matching Metal's NDC (z in [0, 1]).
enum M4 {
    static let identity = matrix_identity_float4x4

    static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(
            SIMD4(1, 0, 0, 0),
            SIMD4(0, 1, 0, 0),
            SIMD4(0, 0, 1, 0),
            SIMD4(t.x, t.y, t.z, 1)
        )
    }

    static func scale(_ s: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(
            SIMD4(s.x, 0, 0, 0),
            SIMD4(0, s.y, 0, 0),
            SIMD4(0, 0, s.z, 0),
            SIMD4(0, 0, 0, 1)
        )
    }

    /// Rotation around +Y matching F1 GP 65's world yaw (yaw = 0 faces +Z, positive yaw turns RIGHT / CW from above).
    /// Wait: in standard RH (+X right, +Y up, +Z forward), rotating (0,0,1) toward (+1,0,0):
    /// x' = x*cos(y) + z*sin(y), z' = -x*sin(y) + z*cos(y)
    static func rotYaw(_ yaw: Float) -> simd_float4x4 {
        let c = cos(yaw), s = sin(yaw)
        return simd_float4x4(
            SIMD4(c, 0, -s, 0),
            SIMD4(0, 1,  0, 0),
            SIMD4(s, 0,  c, 0),
            SIMD4(0, 0,  0, 1)
        )
    }

    /// Pitch around local +X (positive pitch lifts nose +Z toward +Y).
    static func rotPitch(_ pitch: Float) -> simd_float4x4 {
        let c = cos(pitch), s = sin(pitch)
        return simd_float4x4(
            SIMD4(1, 0, 0, 0),
            SIMD4(0, c, -s, 0),
            SIMD4(0, s,  c, 0),
            SIMD4(0, 0, 0, 1)
        )
    }

    /// Roll around local +Z (positive roll leans right side +X down toward -Y).
    static func rotRoll(_ roll: Float) -> simd_float4x4 {
        let c = cos(roll), s = sin(roll)
        return simd_float4x4(
            SIMD4( c, -s, 0, 0),
            SIMD4( s,  c, 0, 0),
            SIMD4( 0,  0, 1, 0),
            SIMD4( 0,  0, 0, 1)
        )
    }

    static func modelMatrix(pos: SIMD3<Float>, yaw: Float, pitch: Float = 0, roll: Float = 0, scale s: SIMD3<Float> = SIMD3(1, 1, 1)) -> simd_float4x4 {
        translation(pos) * rotYaw(yaw) * rotPitch(pitch) * rotRoll(roll) * scale(s)
    }

    /// Look-at matrix for left-handed view space where camera looks down **+Z**, **+X** is right, **+Y** is up.
    /// Wait: matching F1 GP 65's coordinate frame (`X` right, `Y` up, `Z` forward) keeps ALL signs crystal clear!
    static func lookAtLH(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float> = SIMD3(0, 1, 0)) -> simd_float4x4 {
        let zAxis = simd_normalize(target - eye)
        let xAxis = simd_normalize(simd_cross(up, zAxis))
        let yAxis = simd_cross(zAxis, xAxis)
        return simd_float4x4(
            SIMD4(xAxis.x, yAxis.x, zAxis.x, 0),
            SIMD4(xAxis.y, yAxis.y, zAxis.y, 0),
            SIMD4(xAxis.z, yAxis.z, zAxis.z, 0),
            SIMD4(-simd_dot(xAxis, eye), -simd_dot(yAxis, eye), -simd_dot(zAxis, eye), 1)
        )
    }

    /// Left-handed perspective projection into Metal NDC (x,y in [-1,1], z in [0,1]).
    static func perspectiveLH(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let ys = 1.0 / tan(fovY * 0.5)
        let xs = ys / max(0.1, aspect)
        let zs = far / (far - near)
        return simd_float4x4(
            SIMD4(xs, 0, 0, 0),
            SIMD4(0, ys, 0, 0),
            SIMD4(0, 0, zs, 1),
            SIMD4(0, 0, -near * zs, 0)
        )
    }

    /// Left-handed orthographic projection for directional sunlight shadow map (z in [0,1]).
    static func orthoLH(left: Float, right: Float, bottom: Float, top: Float, near: Float, far: Float) -> simd_float4x4 {
        let sx = 2.0 / (right - left)
        let sy = 2.0 / (top - bottom)
        let sz = 1.0 / (far - near)
        return simd_float4x4(
            SIMD4(sx, 0, 0, 0),
            SIMD4(0, sy, 0, 0),
            SIMD4(0, 0, sz, 0),
            SIMD4(-(right + left) / (right - left), -(top + bottom) / (top - bottom), -near * sz, 1)
        )
    }
}
