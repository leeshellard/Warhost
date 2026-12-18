import Foundation
import simd

enum MapStyle: Int, CaseIterable, Identifiable {
    case vale, highlands, dunes, frost, ashen
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .vale: return "Green Vale"
        case .highlands: return "Highlands"
        case .dunes: return "Desert Dunes"
        case .frost: return "Frostlands"
        case .ashen: return "Ashen Wastes"
        }
    }

    struct Look {
        var grassA, grassB, dirt, rock, accent: float3
        var skyTop, skyHorizon, fog: float3
        var sunDir: float3
        var sunColor: float3
        var sunIntensity: Float
        var fogDensity: Float
        var hemiSky, hemiGround: float3
    }

    var look: Look {
        switch self {
        case .vale:
            return Look(grassA: rgb(0x5F8F3A), grassB: rgb(0x7EA04A), dirt: rgb(0x7A6448), rock: rgb(0x7D7A74), accent: rgb(0x9DB860),
                        skyTop: rgb(0x3E7BC8), skyHorizon: rgb(0xBFD8EE), fog: rgb(0xC4D8EA),
                        sunDir: simd_normalize(float3(0.45, 0.75, 0.35)), sunColor: rgb(0xFFF1DA), sunIntensity: 3.0, fogDensity: 0.0022,
                        hemiSky: rgb(0x9CC2EC), hemiGround: rgb(0x6A6A4A))
        case .highlands:
            return Look(grassA: rgb(0x58764A), grassB: rgb(0x8A8A5A), dirt: rgb(0x6A5844), rock: rgb(0x7A7C80), accent: rgb(0xA08A6A),
                        skyTop: rgb(0x55779E), skyHorizon: rgb(0xC9D2DA), fog: rgb(0xBFC9D2),
                        sunDir: simd_normalize(float3(-0.5, 0.55, 0.4)), sunColor: rgb(0xFFE6C8), sunIntensity: 2.6, fogDensity: 0.003,
                        hemiSky: rgb(0xA0B4CA), hemiGround: rgb(0x5E5A50))
        case .dunes:
            return Look(grassA: rgb(0xD8B67A), grassB: rgb(0xE6C68A), dirt: rgb(0xC09660), rock: rgb(0xA57A52), accent: rgb(0xB6A060),
                        skyTop: rgb(0x3A84D6), skyHorizon: rgb(0xEADCC0), fog: rgb(0xEBDCC2),
                        sunDir: simd_normalize(float3(0.3, 0.85, -0.3)), sunColor: rgb(0xFFF4E0), sunIntensity: 3.4, fogDensity: 0.0018,
                        hemiSky: rgb(0xA8C8EA), hemiGround: rgb(0xA08A60))
        case .frost:
            return Look(grassA: rgb(0xE8EEF3), grassB: rgb(0xD6E0EA), dirt: rgb(0x8C929A), rock: rgb(0x6C727A), accent: rgb(0xB8C8D8),
                        skyTop: rgb(0x6F8FB8), skyHorizon: rgb(0xDDE6EE), fog: rgb(0xDCE4EC),
                        sunDir: simd_normalize(float3(0.6, 0.35, 0.5)), sunColor: rgb(0xFFE0C0), sunIntensity: 2.4, fogDensity: 0.0035,
                        hemiSky: rgb(0xB4C8E0), hemiGround: rgb(0x9AA4B0))
        case .ashen:
            return Look(grassA: rgb(0x3E3A38), grassB: rgb(0x524640), dirt: rgb(0x4A3A30), rock: rgb(0x2E2C2C), accent: rgb(0x8A3A1E),
                        skyTop: rgb(0x2A1E22), skyHorizon: rgb(0x9A5A3A), fog: rgb(0x7A4A36),
                        sunDir: simd_normalize(float3(-0.4, 0.3, -0.6)), sunColor: rgb(0xFFA070), sunIntensity: 2.4, fogDensity: 0.0042,
                        hemiSky: rgb(0x8A5A50), hemiGround: rgb(0x3A2A26))
        }
    }
}

struct TerrainVertex {
    var position: float4
    var normal: float4
}

struct DecorInstance {
    var mesh: Int
    var position: float3
    var yaw: Float
    var scale: Float
}

final class Terrain {
    static let size: Float = 640          // world extent (metres), centred on origin
    static let res = 257                  // vertices per side
    static let battleHalf: Float = 150    // playable half-extent

    let style: MapStyle
    private(set) var heights: [Float]
    private(set) var vertices: [TerrainVertex] = []
    private(set) var indices: [UInt32] = []
    private(set) var decor: [DecorInstance] = []
    let cell: Float

    init(style: MapStyle, seed: Int32 = 7) {
        self.style = style
        let res = Terrain.res
        cell = Terrain.size / Float(res - 1)
        heights = [Float](repeating: 0, count: res * res)
        for j in 0..<res {
            for i in 0..<res {
                let x = -Terrain.size / 2 + Float(i) * cell
                let z = -Terrain.size / 2 + Float(j) * cell
                heights[j * res + i] = Terrain.generateHeight(x, z, style: style, seed: seed)
            }
        }
        buildMesh()
    }

    static func generateHeight(_ x: Float, _ z: Float, style: MapStyle, seed: Int32) -> Float {
        let r = max(abs(x), abs(z))
        let rim = smoothstepf(165, 300, r)
        var h: Float = 0
        switch style {
        case .vale:
            h = (fbm(x / 140, z / 140, octaves: 5, seed: seed) - 0.5) * 9
            h += (fbm(x / 35, z / 35, octaves: 3, seed: seed + 5) - 0.5) * 1.6
            h += rim * (25 + fbm(x / 60, z / 60, octaves: 4, seed: seed + 9) * 40)
        case .highlands:
            h = (fbm(x / 110, z / 110, octaves: 6, seed: seed) - 0.5) * 22
            h += powf(fbm(x / 70, z / 70, octaves: 4, seed: seed + 3), 2) * 10
            h += rim * (35 + fbm(x / 50, z / 50, octaves: 5, seed: seed + 9) * 55)
        case .dunes:
            let d = sinf(x / 23 + fbm(x / 90, z / 90, octaves: 3, seed: seed) * 6) * 0.5 + 0.5
            h = d * d * 3.5 + (fbm(x / 160, z / 160, octaves: 4, seed: seed + 2) - 0.5) * 12
            h += rim * (20 + fbm(x / 80, z / 80, octaves: 4, seed: seed + 9) * 30)
        case .frost:
            h = (fbm(x / 130, z / 130, octaves: 5, seed: seed) - 0.5) * 12
            h += rim * (30 + fbm(x / 45, z / 45, octaves: 5, seed: seed + 9) * 60)
        case .ashen:
            h = (fbm(x / 100, z / 100, octaves: 5, seed: seed) - 0.5) * 14
            let crater = fbm(x / 40, z / 40, octaves: 2, seed: seed + 11)
            h -= smoothstepf(0.62, 0.75, crater) * 3
            h += rim * (30 + powf(fbm(x / 55, z / 55, octaves: 5, seed: seed + 9), 1.5) * 70)
        }
        return h
    }

    private func buildMesh() {
        let res = Terrain.res
        vertices.reserveCapacity(res * res)
        for j in 0..<res {
            for i in 0..<res {
                let x = -Terrain.size / 2 + Float(i) * cell
                let z = -Terrain.size / 2 + Float(j) * cell
                let hL = heights[j * res + max(i - 1, 0)], hR = heights[j * res + min(i + 1, res - 1)]
                let hD = heights[max(j - 1, 0) * res + i], hU = heights[min(j + 1, res - 1) * res + i]
                let n = simd_normalize(float3(hL - hR, 2 * cell, hD - hU))
                vertices.append(TerrainVertex(position: float4(x, heights[j * res + i], z, 1), normal: float4(n.x, n.y, n.z, 0)))
            }
        }
        indices.reserveCapacity((res - 1) * (res - 1) * 6)
        for j in 0..<(res - 1) {
            for i in 0..<(res - 1) {
                let a = UInt32(j * res + i), b = a + 1, c = a + UInt32(res), d = c + 1
                // counter-clockwise seen from above (+y)
                indices += [a, c, b, b, c, d]
            }
        }
    }

    func height(_ x: Float, _ z: Float) -> Float {
        let res = Terrain.res
        let fx = clampf((x + Terrain.size / 2) / cell, 0, Float(res - 1) - 0.001)
        let fz = clampf((z + Terrain.size / 2) / cell, 0, Float(res - 1) - 0.001)
        let i = Int(fx), j = Int(fz)
        let tx = fx - Float(i), tz = fz - Float(j)
        let h00 = heights[j * res + i], h10 = heights[j * res + i + 1]
        let h01 = heights[(j + 1) * res + i], h11 = heights[(j + 1) * res + i + 1]
        return mixf(mixf(h00, h10, tx), mixf(h01, h11, tx), tz)
    }

    /// Decor mesh ids are indices into the renderer's prop table (see Renderer.PropMesh).
    func scatterDecor(meshFor: (MapStyle, inout RNG) -> Int, rockMesh: Int, bannerMesh: Int) {
        var rng = RNG(seed: UInt64(style.rawValue * 977 + 13))
        decor.removeAll()
        var attempts = 0
        while decor.count < 1400 && attempts < 20000 {
            attempts += 1
            let x = rng.range(-300, 300), z = rng.range(-300, 300)
            let r = max(abs(x), abs(z))
            // sparse inside the battlefield, forests around it
            let density = smoothstepf(120, 175, r) * 0.9 + 0.025
            let clump = fbm(x / 40, z / 40, octaves: 2, seed: 99)
            if rng.float() > density * (0.4 + clump * 1.2) { continue }
            let isRock = rng.float() < (style == .ashen || style == .highlands ? 0.35 : 0.15)
            let mesh = isRock ? rockMesh : meshFor(style, &rng)
            let s = isRock ? rng.range(0.6, 2.2) : rng.range(0.8, 1.5)
            decor.append(DecorInstance(mesh: mesh, position: float3(x, height(x, z) - (isRock ? 0.3 * s : 0.05), z), yaw: rng.range(0, 6.28), scale: s))
        }
    }

    /// Ray-march the heightfield.
    func raycast(origin: float3, dir: float3) -> float3? {
        var t: Float = 0
        var prev = origin
        let step: Float = 1.0
        for _ in 0..<2000 {
            t += step
            let p = origin + dir * t
            if abs(p.x) > Terrain.size / 2 || abs(p.z) > Terrain.size / 2 { if p.y < -50 { return nil } }
            if p.y <= height(p.x, p.z) {
                var lo = prev, hi = p
                for _ in 0..<16 {
                    let mid = (lo + hi) * 0.5
                    if mid.y <= height(mid.x, mid.z) { hi = mid } else { lo = mid }
                }
                return hi
            }
            prev = p
            if t > 1500 { break }
        }
        return nil
    }
}
