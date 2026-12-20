import Foundation

/// A low-resolution map of how the battle has marked the ground:
/// R = trampled mud, G = scorch, B = blood. Read by the terrain and grass shaders.
final class ScarMap {
    static let res = 512
    static let half: Float = 180          // metres from the centre to the edge of the map
    private(set) var pixels: [UInt8]
    private(set) var version = 0          // bumps when something changed
    private var dirty = false

    init() { pixels = [UInt8](repeating: 0, count: ScarMap.res * ScarMap.res * 4) }

    func clear() {
        for i in 0..<pixels.count { pixels[i] = 0 }
        version += 1
    }

    /// Publish pending changes (call a few times a second, not every edit).
    func commit() {
        if dirty { version += 1; dirty = false }
    }

    @inline(__always) private func cell(_ x: Float, _ z: Float) -> (Int, Int)? {
        let s = Float(ScarMap.res) / (ScarMap.half * 2)
        let cx = Int((x + ScarMap.half) * s), cz = Int((z + ScarMap.half) * s)
        if cx < 0 || cz < 0 || cx >= ScarMap.res || cz >= ScarMap.res { return nil }
        return (cx, cz)
    }

    @inline(__always) private func add(_ idx: Int, _ amount: Int) {
        let v = Int(pixels[idx]) + amount
        pixels[idx] = UInt8(min(255, v))
    }

    /// Feet churning the ground at one spot.
    func trample(_ x: Float, _ z: Float, amount: Int) {
        guard let (cx, cz) = cell(x, z) else { return }
        add((cz * ScarMap.res + cx) * 4, amount)
        dirty = true
    }

    /// A soft disc of mud / scorch / blood.
    func splat(_ x: Float, _ z: Float, radius: Float, mud: Int, scorch: Int, blood: Int) {
        let s = Float(ScarMap.res) / (ScarMap.half * 2)
        let r = max(radius * s, 0.8)
        guard let (cx, cz) = cell(x, z) else { return }
        let ri = Int(ceilf(r))
        for dz in -ri...ri {
            for dx in -ri...ri {
                let px = cx + dx, pz = cz + dz
                if px < 0 || pz < 0 || px >= ScarMap.res || pz >= ScarMap.res { continue }
                let d = sqrtf(Float(dx * dx + dz * dz)) / r
                if d > 1 { continue }
                // ragged edge so marks don't look like perfect circles
                let n = hash2(Int32(px), Int32(pz), 7)
                let f = (1 - d) * (0.6 + 0.8 * n)
                if f <= 0 { continue }
                let i = (pz * ScarMap.res + px) * 4
                if mud > 0 { add(i, Int(Float(mud) * f)) }
                if scorch > 0 { add(i + 1, Int(Float(scorch) * f)) }
                if blood > 0 { add(i + 2, Int(Float(blood) * f)) }
            }
        }
        dirty = true
    }
}
