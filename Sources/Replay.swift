import Foundation
import simd

/// Records the battle a few times a second so it can be scrubbed back through afterwards.
/// Positions are stored as half floats to keep long battles small.
final class ReplayRecorder {
    /// Limits on what one recording may hold. Past either, the older snapshots are thinned out,
    /// so a very long or very large battle gets coarser steps rather than more memory.
    static let maxFrames = 1800
    var maxBytes = 256 << 20
    /// What one soldier costs in one snapshot: three half floats, four bytes and a 16-bit type id.
    static let bytesPerSoldier = 12

    struct Frame {
        let time: Float
        let count: Int
        var x: [Float16], z: [Float16], alt: [Float16]
        var facing: [UInt8]       // 0...255 around the circle
        var death: [UInt8]        // death animation time × 20
        var attack: [UInt8]       // 255 = not attacking, else attack time × 100
        var kind: [Int16]
        var flags: [UInt8]        // bit 0 alive, bit 1 blue team
        var aliveCount: [Int]
        var kills: [Int]
    }

    private(set) var frames: [Frame] = []
    /// Memory held by `frames`, in bytes.
    private(set) var bytes = 0
    private var interval: Float = 0.2
    private var lastTime: Float = -1

    /// Battle time of the first snapshot: 0, unless the recording had to start again part-way through a battle.
    private var origin: Float { frames.first?.time ?? 0 }
    var duration: Float { frames.last.map { $0.time - origin } ?? 0 }
    var isEmpty: Bool { frames.count < 2 }

    func reset() { frames.removeAll(); bytes = 0; interval = 0.2; lastTime = -1 }

    /// A unit type was deleted from the catalog. A recording that shows soldiers of that type can no longer
    /// be drawn, so it starts again from here; otherwise the later type ids just move down by one.
    func unitTypeRemoved(_ id: Int) {
        let gone = Int16(id)
        if frames.contains(where: { $0.kind.contains(gone) }) { reset(); return }
        for f in frames.indices {
            frames[f].kind.withUnsafeMutableBufferPointer { k in
                for i in 0..<k.count where k[i] > gone { k[i] -= 1 }
            }
        }
    }

    func record(_ b: Battle, force: Bool = false) {
        if !force && lastTime >= 0 && b.time - lastTime < interval { return }
        lastTime = b.time
        let n = b.count
        var f = Frame(time: b.time, count: n,
                      x: [Float16](repeating: 0, count: n), z: [Float16](repeating: 0, count: n), alt: [Float16](repeating: 0, count: n),
                      facing: [UInt8](repeating: 0, count: n), death: [UInt8](repeating: 0, count: n), attack: [UInt8](repeating: 255, count: n),
                      kind: [Int16](repeating: 0, count: n), flags: [UInt8](repeating: 0, count: n),
                      aliveCount: b.aliveCount, kills: b.kills)
        let twoPi = Float.pi * 2
        for i in 0..<n {
            f.x[i] = Float16(b.px[i]); f.z[i] = Float16(b.pz[i]); f.alt[i] = Float16(b.alt[i])
            var a = b.facing[i].truncatingRemainder(dividingBy: twoPi)
            if a < 0 { a += twoPi }
            f.facing[i] = UInt8(min(255, Int(a / twoPi * 256)))
            f.death[i] = UInt8(min(255, Int(b.deathT[i] * 20)))
            f.attack[i] = b.attackT[i] < 0 ? 255 : UInt8(min(254, Int(b.attackT[i] * 100)))
            f.kind[i] = Int16(b.kind[i])
            f.flags[i] = (b.alive[i] ? 1 : 0) | (b.team[i] == 1 ? 2 : 0)
        }
        frames.append(f)
        bytes += n * ReplayRecorder.bytesPerSoldier
        // keep memory bounded on very long or very large battles: thin out older frames
        while frames.count > 2 && (frames.count > ReplayRecorder.maxFrames || bytes > maxBytes) {
            frames = frames.enumerated().filter { $0.offset % 2 == 0 || $0.offset == frames.count - 1 }.map { $0.element }
            interval *= 2
            bytes = frames.reduce(0) { $0 + $1.count * ReplayRecorder.bytesPerSoldier }
        }
    }

    /// Write the battle as it was at time `t` into the live arrays, for the renderer to draw.
    func apply(_ t: Float, to b: Battle, realDt: Float) {
        guard frames.count >= 2 else { return }
        let t = t + origin
        var lo = 0, hi = frames.count - 1
        if t <= frames[0].time { hi = 0 } else if t >= frames[hi].time { lo = hi } else {
            while hi - lo > 1 { let m = (lo + hi) / 2; if frames[m].time <= t { lo = m } else { hi = m } }
        }
        let a = frames[lo], c = frames[hi]
        let span = max(c.time - a.time, 0.0001)
        let u = lo == hi ? 0 : max(0, min(1, (t - a.time) / span))
        let blend = a.count == c.count && lo != hi
        let n = a.count
        b.setReplayCount(n)
        let twoPi = Float.pi * 2
        for i in 0..<n {
            var x = Float(a.x[i]), z = Float(a.z[i]), al = Float(a.alt[i])
            var fa = Float(a.facing[i]) / 256 * twoPi
            var moving: Float = 0
            if blend && c.kind[i] == a.kind[i] {
                let x2 = Float(c.x[i]), z2 = Float(c.z[i])
                moving = simd_length(float2(x2 - x, z2 - z)) / span
                x += (x2 - x) * u; z += (z2 - z) * u
                al += (Float(c.alt[i]) - al) * u
                var d = Float(c.facing[i]) / 256 * twoPi - fa
                if d > .pi { d -= twoPi } else if d < -.pi { d += twoPi }
                fa += d * u
            }
            b.px[i] = x; b.pz[i] = z; b.nx[i] = x; b.nz[i] = z; b.alt[i] = al
            b.facing[i] = fa
            b.kind[i] = Int32(a.kind[i])
            b.team[i] = (a.flags[i] & 2) != 0 ? 1 : 0
            b.alive[i] = (a.flags[i] & 1) != 0
            b.deathT[i] = Float(a.death[i]) / 20 + (b.alive[i] ? 0 : u * span)
            b.attackT[i] = a.attack[i] == 255 ? -1 : Float(a.attack[i]) / 100 + u * span
            b.speedNow[i] = moving
            b.walk[i] += moving * realDt * 2.2
            b.flash[i] = 0
        }
        b.aliveCount = a.aliveCount
        b.kills = a.kills
    }
}

import AppKit

enum Screenshots {
    static var folder: URL {
        let pics = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory())
        return pics.appendingPathComponent("Warhost", isDirectory: true)
    }

    /// Writes a PNG to Pictures/Warhost and copies it to the clipboard.
    static func save(bgra: Data, width: Int, height: Int) -> URL? {
        guard let provider = CGDataProvider(data: bgra as CFData),
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let img = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: cs,
                                bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let rep = NSBitmapImageRep(cgImage: img)
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let url = folder.appendingPathComponent("Warhost \(f.string(from: Date())).png")
        do { try png.write(to: url) } catch { return nil }
        DispatchQueue.main.async {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([NSImage(data: png) ?? NSImage()])
        }
        return url
    }
}
