import simd
import Foundation

typealias float2 = SIMD2<Float>
typealias float3 = SIMD3<Float>
typealias float4 = SIMD4<Float>

// MARK: - Matrices (right-handed, Metal clip-space z in 0...1)

func perspectiveRH(fovy: Float, aspect: Float, near: Float, far: Float) -> float4x4 {
    let ys = 1 / tanf(fovy * 0.5)
    let xs = ys / aspect
    let zs = far / (near - far)
    return float4x4(columns: (
        float4(xs, 0, 0, 0),
        float4(0, ys, 0, 0),
        float4(0, 0, zs, -1),
        float4(0, 0, zs * near, 0)))
}

func orthographicRH(left l: Float, right r: Float, bottom b: Float, top t: Float, near n: Float, far f: Float) -> float4x4 {
    return float4x4(columns: (
        float4(2 / (r - l), 0, 0, 0),
        float4(0, 2 / (t - b), 0, 0),
        float4(0, 0, 1 / (n - f), 0),
        float4((l + r) / (l - r), (t + b) / (b - t), n / (n - f), 1)))
}

func lookAtRH(eye: float3, center: float3, up: float3) -> float4x4 {
    let f = simd_normalize(center - eye)
    let s = simd_normalize(simd_cross(f, up))
    let u = simd_cross(s, f)
    return float4x4(columns: (
        float4(s.x, u.x, -f.x, 0),
        float4(s.y, u.y, -f.y, 0),
        float4(s.z, u.z, -f.z, 0),
        float4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
}

func translation(_ t: float3) -> float4x4 {
    var m = matrix_identity_float4x4
    m.columns.3 = float4(t.x, t.y, t.z, 1)
    return m
}

func scaling(_ s: float3) -> float4x4 {
    return float4x4(diagonal: float4(s.x, s.y, s.z, 1))
}

func rotationX(_ a: Float) -> float4x4 {
    let c = cosf(a), s = sinf(a)
    return float4x4(columns: (float4(1, 0, 0, 0), float4(0, c, s, 0), float4(0, -s, c, 0), float4(0, 0, 0, 1)))
}

func rotationY(_ a: Float) -> float4x4 {
    let c = cosf(a), s = sinf(a)
    return float4x4(columns: (float4(c, 0, -s, 0), float4(0, 1, 0, 0), float4(s, 0, c, 0), float4(0, 0, 0, 1)))
}

func rotationZ(_ a: Float) -> float4x4 {
    let c = cosf(a), s = sinf(a)
    return float4x4(columns: (float4(c, s, 0, 0), float4(-s, c, 0, 0), float4(0, 0, 1, 0), float4(0, 0, 0, 1)))
}

extension float4x4 {
    func transformPoint(_ p: float3) -> float3 {
        let r = self * float4(p.x, p.y, p.z, 1)
        return float3(r.x, r.y, r.z)
    }
    func transformDir(_ d: float3) -> float3 {
        let r = self * float4(d.x, d.y, d.z, 0)
        return float3(r.x, r.y, r.z)
    }
}

// MARK: - Random

struct RNG {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func float() -> Float { Float(next() >> 40) / Float(1 << 24) }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * float() }
    mutating func signed() -> Float { float() * 2 - 1 }
    mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(n, 1))) }
}

// MARK: - Noise

@inline(__always) func hash2(_ x: Int32, _ y: Int32, _ seed: Int32) -> Float {
    var h = UInt32(bitPattern: x &* 374761393 &+ y &* 668265263 &+ seed &* 1442695041)
    h = (h ^ (h >> 13)) &* 1274126177
    h = h ^ (h >> 16)
    return Float(h & 0xFFFFFF) / Float(0xFFFFFF)
}

func valueNoise(_ x: Float, _ y: Float, seed: Int32) -> Float {
    let xi = Int32(floorf(x)), yi = Int32(floorf(y))
    let xf = x - floorf(x), yf = y - floorf(y)
    let u = xf * xf * (3 - 2 * xf), v = yf * yf * (3 - 2 * yf)
    let a = hash2(xi, yi, seed), b = hash2(xi + 1, yi, seed)
    let c = hash2(xi, yi + 1, seed), d = hash2(xi + 1, yi + 1, seed)
    return (a + (b - a) * u) + ((c + (d - c) * u) - (a + (b - a) * u)) * v
}

func fbm(_ x: Float, _ y: Float, octaves: Int, seed: Int32) -> Float {
    var sum: Float = 0, amp: Float = 0.5, freq: Float = 1, norm: Float = 0
    for o in 0..<octaves {
        sum += amp * valueNoise(x * freq, y * freq, seed: seed &+ Int32(o) &* 31)
        norm += amp
        amp *= 0.5
        freq *= 2.03
    }
    return sum / norm
}

@inline(__always) func clampf(_ v: Float, _ lo: Float, _ hi: Float) -> Float { min(max(v, lo), hi) }
@inline(__always) func mixf(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func smoothstepf(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = clampf((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)
}

func wrapAngle(_ a: Float) -> Float {
    var x = a
    while x > .pi { x -= 2 * .pi }
    while x < -.pi { x += 2 * .pi }
    return x
}

func rgb(_ hex: UInt32) -> float3 {
    float3(Float((hex >> 16) & 0xFF) / 255, Float((hex >> 8) & 0xFF) / 255, Float(hex & 0xFF) / 255)
}

@inline(__always) func fractf(_ x: Float) -> Float { x - floorf(x) }
