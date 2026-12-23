import Foundation
import simd

let maxUnits = 60000

struct Projectile {
    var pos: float3
    var vel: float3
    var kind: ProjectileKind
    var team: UInt8
    var damage: Float
    var splash: Float
    var knockback: Float
    var bounces: Int = 0
    var age: Float = 0
}

struct StuckArrow {
    var pos: float3
    var yaw: Float
    var pitch: Float
    var kind: ProjectileKind
}

struct Particle {
    var pos: float3
    var vel: float3
    var color: float4
    var size: Float
    var grow: Float
    var life: Float
    var maxLife: Float
    var gravity: Float
    var drag: Float
    var additive: Float
}

final class Battle {
    var terrain: Terrain
    private(set) var stats: [UnitStats]
    private(set) var types: [UnitType]
    private(set) var count = 0

    // Per-type lookups as raw pointers, so the hot loops (some on worker threads) read them
    // without array bookkeeping. Rebuilt whenever the unit catalog changes.
    private var tStats = UnsafeMutablePointer<UnitStats>.allocate(capacity: 1)
    private var tHeight = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private var tScale = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private var tMounted = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
    /// Living soldiers per team as of the last grid build (read by worker threads).
    private let teamPresent = UnsafeMutablePointer<Int32>.allocate(capacity: 2)

    private func rebuildTypeTables() {
        tStats.deallocate(); tHeight.deallocate(); tScale.deallocate(); tMounted.deallocate()
        let n = max(types.count, 1)
        tStats = .allocate(capacity: n); tHeight = .allocate(capacity: n); tScale = .allocate(capacity: n); tMounted = .allocate(capacity: n)
        for (i, t) in types.enumerated() {
            (tStats + i).initialize(to: t.stats)
            tHeight[i] = t.height; tScale[i] = t.visual.scale; tMounted[i] = t.isMounted
        }
    }

    // Structure-of-arrays unit storage (raw pointers so worker threads can write disjoint slots).
    let px = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let pz = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let vx = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let vz = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let nx = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let nz = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let kbx = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let kbz = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let facing = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let hp = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let cooldown = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let walk = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let attackT = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let deathT = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let flash = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let ability = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let speedNow = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)
    let kind = UnsafeMutablePointer<Int32>.allocate(capacity: maxUnits)
    let team = UnsafeMutablePointer<UInt8>.allocate(capacity: maxUnits)
    let alive = UnsafeMutablePointer<Bool>.allocate(capacity: maxUnits)
    let target = UnsafeMutablePointer<Int32>.allocate(capacity: maxUnits)
    let alt = UnsafeMutablePointer<Float>.allocate(capacity: maxUnits)

    // Spatial grid
    static let cellSize: Float = 4
    static let gridN = 160
    let cellStart = UnsafeMutablePointer<Int32>.allocate(capacity: gridN * gridN + 1)
    let cellItems = UnsafeMutablePointer<Int32>.allocate(capacity: maxUnits)
    let cellCursor = UnsafeMutablePointer<Int32>.allocate(capacity: gridN * gridN + 1)

    var projectiles: [Projectile] = []
    var stuck: [StuckArrow] = []
    private var stuckCursor = 0
    var particles: [Particle] = []
    var time: Float = 0
    private var frame = 0
    private var rng = RNG(seed: 42)
    private var samples: [[Int32]] = [[], []]
    var aliveCount = [0, 0]
    var kills = [0, 0]   // kills scored by team
    var explosionLog: [(float3, Float)] = []
    /// Sounds made this frame, for the audio engine (cleared by the game each frame).
    var soundEvents: [(SoundKind, float3)] = []
    private func sound(_ k: SoundKind, _ x: Float, _ z: Float) {
        if soundEvents.count < 400 { soundEvents.append((k, float3(x, terrain.height(x, z), z))) }
    }
    /// How the fight has marked the ground (mud, scorch, blood).
    let scars = ScarMap()
    /// Wind that carries smoke and dust (metres per second).
    var wind = float2(1.4, 0.6)
    /// Scales ambient effects like charge dust (set from the graphics quality).
    var effectScale: Float = 1
    private var scarTimer: Float = 0

    private let zombieKind: Int32
    private let shamblerKind: Int32
    /// Victims of zombie bites waiting to rise: (unit, team, time to rise).
    private var infected: [(Int, UInt8, Float)] = []
    /// Bloaters that burst this step: (position, team, damage).
    private var bursts: [(float3, UInt8, Float)] = []
    private let necroKind: Int32

    init(terrain: Terrain) {
        self.terrain = terrain
        types = UnitCatalog.all
        stats = types.map { $0.stats }
        zombieKind = Int32(UnitCatalog.named("Zombie"))
        shamblerKind = Int32(UnitCatalog.named("Shambler"))
        necroKind = Int32(UnitCatalog.named("Necromancer"))
        teamPresent[0] = 0; teamPresent[1] = 0
        rebuildTypeTables()
    }

    deinit {
        for p in [px, pz, vx, vz, nx, nz, kbx, kbz, facing, hp, cooldown, walk, attackT, deathT, flash, ability, speedNow, alt] { p.deallocate() }
        kind.deallocate(); team.deallocate(); alive.deallocate(); target.deallocate()
        cellStart.deallocate(); cellItems.deallocate(); cellCursor.deallocate()
        tStats.deallocate(); tHeight.deallocate(); tScale.deallocate(); tMounted.deallocate(); teamPresent.deallocate()
    }

    // MARK: - Spawning / removal

    @discardableResult
    func addUnit(kind k: Int, team t: Int, x: Float, z: Float, facing f: Float) -> Bool {
        guard count < maxUnits, k >= 0, k < stats.count else { return false }
        let i = count
        let lim = Terrain.size / 2 - 25
        px[i] = clampf(x, -lim, lim); pz[i] = clampf(z, -lim, lim)
        vx[i] = 0; vz[i] = 0; kbx[i] = 0; kbz[i] = 0
        facing[i] = f
        hp[i] = stats[k].hp
        cooldown[i] = Float(i % 17) * 0.05
        walk[i] = Float(i % 13) * 0.5
        attackT[i] = -1; deathT[i] = 0; flash[i] = 0
        ability[i] = 4 + Float(i % 7)
        speedNow[i] = 0
        kind[i] = Int32(k); team[i] = UInt8(t); alive[i] = true; target[i] = -1
        alt[i] = stats[k].flyHeight * 0.6
        count += 1
        aliveCount[t] += 1
        return true
    }

    func removeUnits(nearX x: Float, z: Float, radius: Float) {
        var w = 0
        let r2 = radius * radius
        for i in 0..<count {
            let dx = px[i] - x, dz = pz[i] - z
            if dx * dx + dz * dz < r2 { continue }
            if w != i { copySlot(i, to: w) }
            w += 1
        }
        count = w
        infected.removeAll()
        recount()
    }

    func clear() {
        count = 0
        projectiles.removeAll(); stuck.removeAll(); particles.removeAll()
        stuckCursor = 0
        aliveCount = [0, 0]; kills = [0, 0]
        time = 0
        scars.clear()
        infected.removeAll(); bursts.removeAll()
        let a = rng.range(0, 2 * .pi)
        wind = float2(cosf(a), sinf(a)) * rng.range(0.8, 2.2)
    }

    private func copySlot(_ s: Int, to d: Int) {
        px[d] = px[s]; pz[d] = pz[s]; vx[d] = vx[s]; vz[d] = vz[s]; kbx[d] = kbx[s]; kbz[d] = kbz[s]
        facing[d] = facing[s]; hp[d] = hp[s]; cooldown[d] = cooldown[s]; walk[d] = walk[s]; attackT[d] = attackT[s]
        deathT[d] = deathT[s]; flash[d] = flash[s]; ability[d] = ability[s]; speedNow[d] = speedNow[s]
        kind[d] = kind[s]; team[d] = team[s]; alive[d] = alive[s]; target[d] = -1; alt[d] = alt[s]
    }

    private func recount() {
        aliveCount = [0, 0]
        for i in 0..<count {
            target[i] = -1
            if alive[i] { aliveCount[Int(team[i])] += 1 }
        }
    }

    // MARK: - Grid

    @inline(__always) func cellCoord(_ v: Float) -> Int {
        let c = Int((v + Terrain.size / 2) / Battle.cellSize)
        return min(max(c, 0), Battle.gridN - 1)
    }

    private func buildGrid() {
        let cells = Battle.gridN * Battle.gridN
        cellStart.initialize(repeating: 0, count: cells + 1)
        var red: Int32 = 0, blue: Int32 = 0
        for i in 0..<count where alive[i] {
            let c = cellCoord(pz[i]) * Battle.gridN + cellCoord(px[i])
            cellStart[c + 1] += 1
            if team[i] == 0 { red += 1 } else { blue += 1 }
        }
        teamPresent[0] = red; teamPresent[1] = blue
        for c in 0..<cells { cellStart[c + 1] += cellStart[c] }
        cellCursor.assign(from: cellStart, count: cells + 1)
        for i in 0..<count where alive[i] {
            let c = cellCoord(pz[i]) * Battle.gridN + cellCoord(px[i])
            cellItems[Int(cellCursor[c])] = Int32(i)
            cellCursor[c] += 1
        }
    }

    private func refreshSamples() {
        samples[0].removeAll(keepingCapacity: true)
        samples[1].removeAll(keepingCapacity: true)
        let stride = max(1, count / 400)
        var i = frame % stride
        while i < count {
            if alive[i] { samples[Int(team[i])].append(Int32(i)) }
            i += stride
        }
        // make sure a lone survivor is always findable
        if samples[0].isEmpty || samples[1].isEmpty {
            for j in 0..<count where alive[j] {
                let t = Int(team[j])
                if samples[t].count < 8 { samples[t].append(Int32(j)) }
            }
        }
    }

    // MARK: - Step

    func step(dt: Float) {
        time += dt
        frame += 1
        buildGrid()
        refreshSamples()

        let n = count
        if n > 0 {
            let chunks = min(64, max(1, n / 256))
            let per = (n + chunks - 1) / chunks
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                let lo = c * per, hi = min(n, lo + per)
                if lo < hi { for i in lo..<hi { self.think(i, dt: dt) } }
            }
            for i in 0..<n where alive[i] { px[i] = nx[i]; pz[i] = nz[i] }
        }

        combat(dt: dt)
        updateInfection()
        updateProjectiles(dt: dt)
        updateParticles(dt: dt)

        // feet churn the ground into mud (a few times a second is plenty)
        scarTimer += dt
        if scarTimer >= 0.12 {
            scarTimer = 0
            for i in 0..<n where alive[i] && alt[i] < 0.5 && speedNow[i] > 0.6 {
                let st = stats[Int(kind[i])]
                scars.trample(px[i], pz[i], amount: st.mass > 3 ? 8 : (st.mass > 1.5 ? 4 : 2))
            }
            scars.commit()
        }
    }

    /// Per-unit targeting + movement. Runs on worker threads: writes only slot i.
    private func think(_ i: Int, dt: Float) {
        if !alive[i] {
            deathT[i] += dt
            if alt[i] > 0 { alt[i] = max(0, alt[i] - dt * (4 + deathT[i] * 18)) }
            return
        }
        let k = Int(kind[i])
        let tStats = self.tStats
        let s = tStats[k]
        let myTeam = team[i]
        let x = px[i], z = pz[i]

        // --- targeting
        var t = Int(target[i])
        let retarget = t < 0 || !alive[t] || (frame + i) % 20 == 0
        if retarget {
            t = findTarget(i, x: x, z: z, team: myTeam, ranged: s.projectile != nil || s.isFlying, range: s.range)
            target[i] = Int32(t)
        }

        // --- desired motion
        var dvx: Float = 0, dvz: Float = 0
        var faceX: Float = 0, faceZ: Float = 0
        var engaged = false
        if t >= 0 {
            let dx = px[t] - x, dz = pz[t] - z
            let d = max(sqrtf(dx * dx + dz * dz), 0.001)
            let reach = s.range + s.radius + tStats[Int(kind[t])].radius
            faceX = dx / d; faceZ = dz / d
            engaged = d < reach * 1.25
            if d > reach * 0.92 {
                var sp = s.speed
                // ranged units advance carefully while closing in
                if s.projectile != nil && d < reach * 1.3 { sp *= 0.5 }
                dvx = faceX * sp; dvz = faceZ * sp
            }
        }

        if s.isFlying {
            let want = engaged ? s.attackAltitude : s.flyHeight
            alt[i] += (want - alt[i]) * min(1, dt * 1.1)
            walk[i] += dt * (s.mass > 30 ? 3.2 : 5.5)
        }

        // --- separation
        var pushX: Float = 0, pushZ: Float = 0
        let r = s.radius
        let ring = r > 1.2 ? 2 : 1
        let cx = cellCoord(x), cz = cellCoord(z)
        let gN = Battle.gridN
        for gz in max(cz - ring, 0)...min(cz + ring, gN - 1) {
            for gx in max(cx - ring, 0)...min(cx + ring, gN - 1) {
                let c = gz * gN + gx
                var p = Int(cellStart[c])
                let e = Int(cellStart[c + 1])
                while p < e {
                    let j = Int(cellItems[p]); p += 1
                    if j == i { continue }
                    let sj = tStats[Int(kind[j])]
                    if sj.isFlying != s.isFlying { continue }
                    let ox = x - px[j], oz = z - pz[j]
                    let minD = r + sj.radius
                    let d2 = ox * ox + oz * oz
                    if d2 < minD * minD {
                        let d = sqrtf(d2)
                        let w = sj.mass / (s.mass + sj.mass)
                        let overlap = minD - d
                        if d > 1e-4 {
                            pushX += ox / d * overlap * w * 0.55
                            pushZ += oz / d * overlap * w * 0.55
                        } else {
                            let a = Float((i * 7919) % 628) / 100
                            pushX += cosf(a) * 0.05; pushZ += sinf(a) * 0.05
                        }
                    }
                }
            }
        }

        // --- integrate
        let accel = min(1, dt * 9 / (1 + s.mass * 0.15))
        var nvx = vx[i] + (dvx - vx[i]) * accel
        var nvz = vz[i] + (dvz - vz[i]) * accel
        if t < 0 { nvx *= 0.9; nvz *= 0.9 }
        vx[i] = nvx; vz[i] = nvz
        let decay = expf(-dt * 5)
        kbx[i] *= decay; kbz[i] *= decay
        let lim = Terrain.size / 2 - 25
        nx[i] = clampf(x + (nvx + kbx[i]) * dt + clampf(pushX, -0.5, 0.5), -lim, lim)
        nz[i] = clampf(z + (nvz + kbz[i]) * dt + clampf(pushZ, -0.5, 0.5), -lim, lim)
        let sp = sqrtf(nvx * nvx + nvz * nvz)
        speedNow[i] = sp

        // --- facing
        var want = facing[i]
        if sp > 0.4 { want = atan2f(nvx, nvz) }
        else if t >= 0 { want = atan2f(faceX, faceZ) }
        let diff = wrapAngle(want - facing[i])
        let turn = dt * (s.mass > 10 ? 2.5 : 7)
        facing[i] = wrapAngle(facing[i] + clampf(diff, -turn, turn))

        let scale = tScale[k]
        let stride: Float = tMounted[k] ? 1.3 : 2.6
        walk[i] += sp * dt * stride / max(scale, 0.6)
    }

    private func findTarget(_ i: Int, x: Float, z: Float, team myTeam: UInt8, ranged: Bool, range: Float) -> Int {
        // nobody left to fight: skip the search (it would scan every ring and find nothing)
        if teamPresent[myTeam == 0 ? 1 : 0] == 0 { return -1 }
        let gN = Battle.gridN
        let cx = cellCoord(x), cz = cellCoord(z)
        let maxRing = ranged ? min(Int((range + 8) / Battle.cellSize) + 1, 18) : 7
        var best = -1
        var bestD2 = Float.greatestFiniteMagnitude
        for ring in 0...maxRing {
            let z0 = cz - ring, z1 = cz + ring, x0 = cx - ring, x1 = cx + ring
            for gz in z0...z1 where gz >= 0 && gz < gN {
                let edgeRow = gz == z0 || gz == z1
                var gx = x0
                while gx <= x1 {
                    if gx >= 0 && gx < gN {
                        let c = gz * gN + gx
                        var p = Int(cellStart[c])
                        let e = Int(cellStart[c + 1])
                        while p < e {
                            let j = Int(cellItems[p]); p += 1
                            if team[j] == myTeam { continue }
                            if !ranged && alt[j] > 5 { continue }
                            let dx = px[j] - x, dz = pz[j] - z
                            // tiny per-unit jitter spreads targets across the enemy line
                            let d2 = dx * dx + dz * dz + Float((i &* 31 &+ j) % 7)
                            if d2 < bestD2 { bestD2 = d2; best = j }
                        }
                    }
                    gx += edgeRow ? 1 : (x1 - x0)
                    if x1 == x0 { break }
                }
            }
            if best >= 0 {
                let ringDist = Float(ring) * Battle.cellSize
                if ringDist * ringDist >= bestD2 { break }
            }
        }
        if best >= 0 { return best }
        // fallback: nearest sampled enemy anywhere on the field
        let enemies = samples[myTeam == 0 ? 1 : 0]
        for j32 in enemies {
            let j = Int(j32)
            if !alive[j] { continue }
            let dx = px[j] - x, dz = pz[j] - z
            let d2 = dx * dx + dz * dz
            if d2 < bestD2 { bestD2 = d2; best = j }
        }
        return best
    }

    // MARK: - Combat

    private func combat(dt: Float) {
        for i in 0..<count {
            if flash[i] > 0 { flash[i] = max(0, flash[i] - dt * 9) }
            if attackT[i] >= 0 { attackT[i] += dt; if attackT[i] > 1.2 { attackT[i] = -1 } }
            guard alive[i] else { continue }
            let k = Int(kind[i])
            let s = tStats[k]
            cooldown[i] -= dt

            if Int32(k) == necroKind {
                ability[i] -= dt
                if ability[i] <= 0 { ability[i] = 7 + rng.range(0, 3); raiseDead(i) }
            }

            // dust kicked up by anything moving fast on the ground
            if alt[i] < 0.5 && speedNow[i] > 2.2 && particles.count < Int(6000 * effectScale) {
                let heavy: Float = tMounted[k] || s.mass > 3 ? 0.10 : 0.012
                let chance = heavy * effectScale * min(1, speedNow[i] / max(s.speed, 1))
                if rng.float() < chance {
                    let h = terrain.height(px[i], pz[i])
                    emitDust(float3(px[i], h + 0.2, pz[i]), amount: 1, size: s.mass > 3 ? 1.6 : 1)
                }
            }

            let t = Int(target[i])
            guard t >= 0, alive[t], cooldown[i] <= 0 else { continue }
            let dx = px[t] - px[i], dz = pz[t] - pz[i]
            let d = sqrtf(dx * dx + dz * dz)
            let reach = s.range + s.radius + tStats[Int(kind[t])].radius
            guard d <= reach else { continue }
            if s.projectile == nil {
                // need to roughly face the target for melee
                let want = atan2f(dx, dz)
                if abs(wrapAngle(want - facing[i])) > 0.9 { continue }
                // can't reach flyers that are too high up
                if alt[t] - alt[i] > tHeight[k] + s.range + 0.5 { continue }
            }
            cooldown[i] = s.cooldown * rng.range(0.85, 1.15)
            attackT[i] = 0
            if let pk = s.projectile {
                fire(i, at: t, kind: pk, stats: s)
            } else {
                melee(i, t, s, dx: dx, dz: dz, d: d)
            }
        }
    }

    private func melee(_ i: Int, _ t: Int, _ s: UnitStats, dx: Float, dz: Float, d: Float) {
        let ki = Int(kind[i])
        let vis = types[ki].visual, role = types[ki].role
        switch vis.weapon {
        case .club, .hammer, .none: sound(vis.riderless ? .bite : .thud, px[t], pz[t])
        case .claws: sound(.bite, px[t], pz[t])
        default: sound(vis.riderless || vis.body == .dragon ? .bite : .clash, px[t], pz[t])
        }
        if (role == .giant || vis.mount == .trex) && vis.head != .robot && rng.float() < 0.3 { sound(.roar, px[i], pz[i]) }
        var dmg = s.damage * rng.range(0.8, 1.2)
        if s.chargeBonus > 1 && speedNow[i] > s.speed * 0.55 { dmg *= s.chargeBonus }
        if tMounted[Int(kind[t])] { dmg *= s.bonusVsMounted }
        let myTeam = team[i]
        if s.splash > 0 {
            // ground-pound around the target
            let cxp = px[t], czp = pz[t]
            forEachUnit(near: cxp, czp, radius: s.splash + 1.5) { j in
                guard self.team[j] != myTeam else { return }
                let ox = self.px[j] - cxp, oz = self.pz[j] - czp
                let dd = sqrtf(ox * ox + oz * oz)
                if dd > s.splash + self.stats[Int(self.kind[j])].radius { return }
                let fall = 1 - min(dd / (s.splash + 0.01), 1) * 0.5
                let kx = self.px[j] - self.px[i], kz = self.pz[j] - self.pz[i]
                let kl = max(sqrtf(kx * kx + kz * kz), 0.01)
                self.damage(j, dmg * fall, dirX: kx / kl, dirZ: kz / kl, knockback: s.knockback, attackerTeam: Int(myTeam))
            }
            let h = terrain.height(cxp, czp)
            emitDust(float3(cxp, h + 0.2, czp), amount: 6)
        } else {
            let inv = 1 / max(d, 0.01)
            damage(t, dmg, dirX: dx * inv, dirZ: dz * inv, knockback: s.knockback, attackerTeam: Int(myTeam))
        }
        if s.infects && !alive[t] && deathT[t] == 0 && canBeInfected(t) {
            infected.append((t, myTeam, time + rng.range(2.0, 3.5)))
        }
    }

    /// Pick up added, edited or removed custom units. `removed` is the unit type id
    /// that was deleted, if any: its soldiers leave the field and later ids shift down.
    func refreshCatalog(removed: Int? = nil) {
        if let r = removed {
            var w = 0
            for i in 0..<count where Int(kind[i]) != r {
                if w != i { copySlot(i, to: w) }
                if Int(kind[w]) > r { kind[w] -= 1 }
                w += 1
            }
            count = w
            infected.removeAll()
            recount()
        }
        types = UnitCatalog.all
        stats = types.map { $0.stats }
        rebuildTypeTables()
    }

    // MARK: - Save / restore (used around replays)

    struct Saved {
        var count = 0
        var floats: [[Float]] = []
        var kind: [Int32] = [], team: [UInt8] = [], alive: [Bool] = [], target: [Int32] = []
        var aliveCount = [0, 0], kills = [0, 0]
        var time: Float = 0
        var projectiles: [Projectile] = []
        var infected: [(Int, UInt8, Float)] = []
    }
    private var floatFields: [UnsafeMutablePointer<Float>] {
        [px, pz, vx, vz, nx, nz, kbx, kbz, facing, hp, cooldown, walk, attackT, deathT, flash, ability, speedNow, alt]
    }

    func save() -> Saved {
        var s = Saved()
        s.count = count
        s.floats = floatFields.map { Array(UnsafeBufferPointer(start: $0, count: count)) }
        s.kind = Array(UnsafeBufferPointer(start: kind, count: count))
        s.team = Array(UnsafeBufferPointer(start: team, count: count))
        s.alive = Array(UnsafeBufferPointer(start: alive, count: count))
        s.target = Array(UnsafeBufferPointer(start: target, count: count))
        s.aliveCount = aliveCount; s.kills = kills; s.time = time
        s.projectiles = projectiles; s.infected = infected
        return s
    }

    func restore(_ s: Saved) {
        count = s.count
        for (f, src) in zip(floatFields, s.floats) { src.withUnsafeBufferPointer { f.assign(from: $0.baseAddress!, count: s.count) } }
        if s.count > 0 {
            s.kind.withUnsafeBufferPointer { kind.assign(from: $0.baseAddress!, count: s.count) }
            s.team.withUnsafeBufferPointer { team.assign(from: $0.baseAddress!, count: s.count) }
            s.alive.withUnsafeBufferPointer { alive.assign(from: $0.baseAddress!, count: s.count) }
            s.target.withUnsafeBufferPointer { target.assign(from: $0.baseAddress!, count: s.count) }
        }
        aliveCount = s.aliveCount; kills = s.kills; time = s.time
        projectiles = s.projectiles; infected = s.infected
    }

    /// Replay playback writes positions straight into the arrays; this sets how many are shown.
    func setReplayCount(_ n: Int) {
        count = max(0, min(n, maxUnits))
        projectiles.removeAll()
    }

    /// Particles keep drifting and fading while a replay is shown.
    func tickEffects(dt: Float) { updateParticles(dt: dt) }

    private func canBeInfected(_ j: Int) -> Bool {
        let tj = types[Int(kind[j])]
        if tj.isMounted || tj.visual.body != .humanoid || alt[j] > 0.5 { return false }
        switch tj.role { case .siege, .giant, .hero, .vehicle, .flying: return false; default: break }
        return tj.faction != .robots && tj.faction != .undead && tj.visual.head != .robot
    }

    /// Bitten soldiers rise as shamblers on the biter's side; bloaters burst.
    private func updateInfection() {
        if !bursts.isEmpty {
            let list = bursts
            bursts.removeAll()
            for b in list {
                explode(Projectile(pos: b.0, vel: .zero, kind: .magic, team: b.1, damage: b.2, splash: 2.6, knockback: 2.5))
            }
        }
        guard !infected.isEmpty else { return }
        var keep: [(Int, UInt8, Float)] = []
        for e in infected {
            if e.2 > time { keep.append(e); continue }
            let j = e.0
            guard j < count && !alive[j] else { continue }
            kind[j] = shamblerKind
            team[j] = e.1
            hp[j] = stats[Int(shamblerKind)].hp
            alive[j] = true
            deathT[j] = 0; target[j] = -1; cooldown[j] = 1; attackT[j] = -1
            aliveCount[Int(e.1)] += 1
            let h = terrain.height(px[j], pz[j])
            emitMagic(float3(px[j], h + 0.4, pz[j]), color: float4(0.45, 0.8, 0.25, 1), amount: 6)
        }
        infected = keep
    }

    private func forEachUnit(near x: Float, _ z: Float, radius: Float, _ body: (Int) -> Void) {
        let ring = Int(ceilf(radius / Battle.cellSize))
        let cx = cellCoord(x), cz = cellCoord(z)
        let gN = Battle.gridN
        for gz in max(cz - ring, 0)...min(cz + ring, gN - 1) {
            for gx in max(cx - ring, 0)...min(cx + ring, gN - 1) {
                let c = gz * gN + gx
                var p = Int(cellStart[c])
                let e = Int(cellStart[c + 1])
                while p < e {
                    let j = Int(cellItems[p]); p += 1
                    if alive[j] { body(j) }
                }
            }
        }
    }

    private func damage(_ j: Int, _ raw: Float, dirX: Float, dirZ: Float, knockback: Float, attackerTeam: Int) {
        guard alive[j] else { return }
        let kj = Int(kind[j])
        let sj = tStats[kj]
        let eff = raw * (1 - sj.armor)
        hp[j] -= eff
        flash[j] = min(1, flash[j] + 0.6)
        let h = terrain.height(px[j], pz[j])
        let height = tHeight[kj]
        let hitPos = float3(px[j], h + alt[j] + height * 0.6, pz[j])
        if sj.armor >= 0.35 && rng.float() < 0.5 {
            emitSparks(hitPos, amount: 3)
        }
        let faction = types[kj].faction
        let undeadLike = faction == .undead || types[kj].role == .giant && faction == .arcane
        emitBlood(hitPos, dirX: dirX, dirZ: dirZ, amount: eff > 40 ? 8 : 3, bone: undeadLike)
        if knockback > 0 {
            let k = knockback * 4 / sqrtf(sj.mass)
            kbx[j] += dirX * k; kbz[j] += dirZ * k
        }
        if hp[j] <= 0 {
            if !undeadLike && alt[j] < 0.5 && faction != .robots {
                scars.splat(px[j], pz[j], radius: 0.5 + sj.radius * 0.6, mud: 0, scorch: 0, blood: 150)
            }
            alive[j] = false
            deathT[j] = 0
            if sj.deathBurst > 0 { bursts.append((hitPos, team[j], sj.deathBurst)) }
            attackT[j] = -1
            aliveCount[Int(team[j])] -= 1
            if attackerTeam >= 0 { kills[attackerTeam] += 1 }
            emitBlood(hitPos, dirX: dirX, dirZ: dirZ, amount: 10, bone: undeadLike)
        }
    }

    private func raiseDead(_ i: Int) {
        let x = px[i], z = pz[i]
        var raised = 0
        for j in 0..<count where !alive[j] && deathT[j] > 1.5 {
            let tj = types[Int(kind[j])]
            if tj.isMounted || tj.role == .siege || tj.role == .giant || tj.role == .hero { continue }
            let dx = px[j] - x, dz = pz[j] - z
            if dx * dx + dz * dz > 144 { continue }
            kind[j] = zombieKind
            team[j] = team[i]
            hp[j] = stats[Int(zombieKind)].hp * 0.8
            alive[j] = true
            deathT[j] = 0
            target[j] = -1
            cooldown[j] = 1
            aliveCount[Int(team[i])] += 1
            let h = terrain.height(px[j], pz[j])
            emitMagic(float3(px[j], h + 0.5, pz[j]), color: float4(0.3, 1.0, 0.45, 1), amount: 10)
            raised += 1
            if raised >= 3 { break }
        }
        if raised > 0 {
            let h = terrain.height(x, z)
            emitMagic(float3(x, h + 2.2, z), color: float4(0.3, 1.0, 0.45, 1), amount: 14)
        }
    }

    // MARK: - Projectiles

    static func gravity(_ k: ProjectileKind) -> Float {
        switch k {
        case .bullet, .laser: return 1.0
        case .rocket: return 2.0
        case .shell: return 4.0
        case .plasma: return 3.0
        case .magic: return 2.5
        case .fireball: return 6
        default: return 9.81
        }
    }

    private func fire(_ i: Int, at t: Int, kind pk: ProjectileKind, stats s: UnitStats) {
        let k = Int(kind[i])
        let vis = types[k].visual
        switch pk {
        case .arrow, .bolt, .stone: sound(.arrow, px[i], pz[i])
        case .bullet: sound(vis.weapon == .musket || vis.weapon == .pistol ? .musket : .gun, px[i], pz[i])
        case .laser: sound(.laser, px[i], pz[i])
        case .plasma: sound(.plasma, px[i], pz[i])
        case .rocket: sound(.rocket, px[i], pz[i])
        case .cannonball, .shell: sound(.cannon, px[i], pz[i])
        case .magic: sound(.magic, px[i], pz[i])
        case .fireball: sound(.roar, px[i], pz[i])
        case .boulder: sound(.roar, px[i], pz[i])
        case .bomb: sound(.thud, px[i], pz[i])
        }
        let h = terrain.height(px[i], pz[i])
        let fwdX = sinf(facing[i]), fwdZ = cosf(facing[i])
        var origin = float3(px[i], h + alt[i] + types[k].height * (s.isFlying ? 0.3 : 0.78), pz[i])
        if vis.body == .tank { origin = float3(px[i] + fwdX * 3.6, h + 2.0, pz[i] + fwdZ * 3.6) }
        if vis.body == .dragon { origin = float3(px[i] + fwdX * 4.5 * vis.scale, h + alt[i] + 3.2 * vis.scale, pz[i] + fwdZ * 4.5 * vis.scale) }
        if vis.body == .cannon { origin = float3(px[i] + fwdX * 1.8 * vis.scale, h + 1.0, pz[i] + fwdZ * 1.8 * vis.scale) }
        if vis.body == .catapult { origin = float3(px[i] - fwdX * 0.6, h + 2.6, pz[i] - fwdZ * 0.6) }

        let tk = Int(kind[t])
        let th = terrain.height(px[t], pz[t])
        var aim = float3(px[t], th + alt[t] + types[tk].height * 0.55, pz[t])
        let dist = simd_length(float2(aim.x - origin.x, aim.z - origin.z))
        let g = Battle.gravity(pk)
        let flat = pk == .bullet || pk == .laser || pk == .shell || pk == .rocket
        let speedH = s.projectileSpeed * (flat ? 1 : 0.82)
        var flight = dist / speedH
        // lead the target
        aim.x += vx[t] * flight * 0.9
        aim.z += vz[t] * flight * 0.9
        // aiming error
        let err = dist * s.spread
        aim.x += (rng.float() + rng.float() - 1) * err
        aim.z += (rng.float() + rng.float() - 1) * err
        aim.y = terrain.height(aim.x, aim.z) + (aim.y - th)
        let delta = aim - origin
        let dh = simd_length(float2(delta.x, delta.z))
        flight = max(dh / speedH, 0.05)
        let vy = (delta.y + 0.5 * g * flight * flight) / flight
        let vel = float3(delta.x / flight, vy, delta.z / flight)

        projectiles.append(Projectile(pos: origin, vel: vel, kind: pk, team: team[i], damage: s.damage, splash: s.splash, knockback: s.knockback))

        switch pk {
        case .bullet:
            // black-powder muskets leave a lingering haze; modern guns only a small puff
            let w = types[Int(kind[i])].visual.weapon
            if w == .musket || w == .pistol {
                emitSmoke(origin + float3(fwdX, 0, fwdZ) * 0.6, amount: 3, size: 0.55)
            } else {
                emitSmoke(origin + float3(fwdX, 0, fwdZ) * 0.6, amount: 1, size: 0.22, linger: 0.15)
            }
            emitFlash(origin + float3(fwdX, 0, fwdZ) * 0.7)
        case .cannonball:
            emitSmoke(origin + float3(fwdX, 0.1, fwdZ) * 1.0, amount: 10, size: 1.3)
            emitFlash(origin + float3(fwdX, 0, fwdZ) * 1.0)
        case .shell:
            emitSmoke(origin, amount: 9, size: 1.3, linger: 0.7)
            emitFlash(origin, size: 2.2)
        case .rocket:
            emitSmoke(origin, amount: 3, size: 0.5, linger: 0.5)
        case .laser:
            let c = teamColors[Int(team[i])]
            particles.append(Particle(pos: origin, vel: .zero, color: float4(c.x, c.y, c.z, 1), size: 0.5, grow: 2, life: 0, maxLife: 0.08, gravity: 0, drag: 0, additive: 1))
        case .plasma:
            emitMagic(origin, color: float4(0.3, 0.9, 1.0, 1), amount: 6)
        case .fireball, .magic:
            emitMagic(origin, color: pk == .fireball ? float4(1, 0.55, 0.15, 1) : float4(0.3, 1.0, 0.45, 1), amount: 6)
        default: break
        }
    }

    private func updateProjectiles(dt: Float) {
        var w = 0
        let lim = Terrain.size / 2
        let terrain = self.terrain
        for idx in 0..<projectiles.count {
            var p = projectiles[idx]
            p.age += dt
            p.vel.y -= Battle.gravity(p.kind) * dt
            p.pos += p.vel * dt
            var dead = false
            if p.age > 14 || abs(p.pos.x) > lim || abs(p.pos.z) > lim { dead = true }

            if !dead {
                // trails
                if p.kind == .fireball && rng.float() < 0.9 {
                    particles.append(Particle(pos: p.pos, vel: float3(rng.signed(), rng.signed(), rng.signed()) * 0.6, color: float4(1, 0.5, 0.12, 1), size: 0.7, grow: -0.6, life: 0, maxLife: 0.45, gravity: -1, drag: 1, additive: 1))
                } else if p.kind == .magic && rng.float() < 0.7 {
                    particles.append(Particle(pos: p.pos, vel: .zero, color: float4(0.35, 1, 0.5, 1), size: 0.45, grow: -0.6, life: 0, maxLife: 0.4, gravity: 0, drag: 1, additive: 1))
                } else if p.kind == .rocket {
                    particles.append(Particle(pos: p.pos, vel: .zero, color: float4(1, 0.6, 0.2, 1), size: 0.35, grow: -0.5, life: 0, maxLife: 0.15, gravity: 0, drag: 0, additive: 1))
                    if rng.float() < 0.45 { particles.append(Particle(pos: p.pos, vel: float3(rng.signed(), rng.signed(), rng.signed()) * 0.3, color: float4(0.8, 0.8, 0.8, 0.28), size: 0.22, grow: 0.45, life: 0, maxLife: 0.8, gravity: -0.2, drag: 1, additive: 0)) }
                } else if p.kind == .plasma && rng.float() < 0.8 {
                    particles.append(Particle(pos: p.pos, vel: .zero, color: float4(0.3, 0.9, 1, 1), size: 0.5, grow: -0.8, life: 0, maxLife: 0.3, gravity: 0, drag: 1, additive: 1))
                } else if p.kind == .bomb && rng.float() < 0.5 {
                    particles.append(Particle(pos: p.pos, vel: .zero, color: float4(0.4, 0.4, 0.4, 0.5), size: 0.3, grow: 0.6, life: 0, maxLife: 0.6, gravity: -0.3, drag: 1, additive: 0))
                } else if p.kind == .cannonball && p.bounces == 0 && rng.float() < 0.5 {
                    particles.append(Particle(pos: p.pos, vel: .zero, color: float4(0.6, 0.6, 0.6, 0.35), size: 0.4, grow: 0.8, life: 0, maxLife: 0.5, gravity: 0, drag: 1, additive: 0))
                }

                let ground = terrain.height(p.pos.x, p.pos.z)
                // unit hits
                if p.pos.y - ground < 30 {
                    var hit = -1
                    let cx = cellCoord(p.pos.x), cz = cellCoord(p.pos.z)
                    let gN = Battle.gridN
                    search: for gz in max(cz - 1, 0)...min(cz + 1, gN - 1) {
                        for gx in max(cx - 1, 0)...min(cx + 1, gN - 1) {
                            let c = gz * gN + gx
                            var q = Int(cellStart[c])
                            let e = Int(cellStart[c + 1])
                            while q < e {
                                let j = Int(cellItems[q]); q += 1
                                if team[j] == p.team || !alive[j] { continue }
                                let kj = Int(kind[j])
                                let dx = px[j] - p.pos.x, dz = pz[j] - p.pos.z
                                let rr = tStats[kj].radius + 0.2
                                if dx * dx + dz * dz > rr * rr { continue }
                                let base = terrain.height(px[j], pz[j]) + alt[j]
                                if p.pos.y < base + tHeight[kj] && p.pos.y > base - 0.3 { hit = j; break search }
                            }
                        }
                    }
                    if hit >= 0 {
                        if p.splash > 0 && p.kind != .cannonball {
                            explode(p)
                            dead = true
                        } else {
                            let dmg = p.damage * rng.range(0.85, 1.15)
                            let vl = max(simd_length(float2(p.vel.x, p.vel.z)), 0.01)
                            damage(hit, dmg, dirX: p.vel.x / vl, dirZ: p.vel.z / vl, knockback: p.knockback, attackerTeam: Int(p.team))
                            if p.kind == .cannonball {
                                p.vel *= 0.82
                                if simd_length(p.vel) < 6 { dead = true }
                            } else {
                                dead = true
                            }
                        }
                    }
                }

                if !dead && p.pos.y <= ground {
                    p.pos.y = ground
                    switch p.kind {
                    case .arrow, .bolt:
                        let hv = simd_length(float2(p.vel.x, p.vel.z))
                        let a = StuckArrow(pos: p.pos, yaw: atan2f(p.vel.x, p.vel.z), pitch: atan2f(-p.vel.y, hv), kind: p.kind)
                        if stuck.count < 5000 { stuck.append(a) } else { stuck[stuckCursor] = a; stuckCursor = (stuckCursor + 1) % 5000 }
                        dead = true
                    case .cannonball:
                        explode(p, scale: 0.6)
                        p.bounces += 1
                        p.vel.y = abs(p.vel.y) * 0.3
                        p.vel.x *= 0.65; p.vel.z *= 0.65
                        p.pos.y = ground + 0.05
                        if p.bounces > 3 || simd_length(p.vel) < 5 { dead = true }
                    case .stone, .bullet, .laser:
                        emitDust(p.pos, amount: 2)
                        dead = true
                    default:
                        explode(p)
                        dead = true
                    }
                }
            }
            if !dead { projectiles[w] = p; w += 1 }
        }
        projectiles.removeLast(projectiles.count - w)
    }

    private func explode(_ p: Projectile, scale: Float = 1) {
        let radius = max(p.splash, 1.2) * scale
        explosionLog.append((p.pos, radius))
        sound(p.kind == .magic && scale >= 1 && p.splash < 2.5 ? .magic : .explosion, p.pos.x, p.pos.z)
        let team = p.team
        forEachUnit(near: p.pos.x, p.pos.z, radius: radius + 1.5) { j in
            guard self.team[j] != team else { return }
            let ox = self.px[j] - p.pos.x, oz = self.pz[j] - p.pos.z
            let d = sqrtf(ox * ox + oz * oz)
            if d > radius + self.stats[Int(self.kind[j])].radius { return }
            let fall = 1 - min(d / radius, 1) * 0.6
            let l = max(d, 0.01)
            self.damage(j, p.damage * fall * self.rng.range(0.85, 1.15), dirX: ox / l, dirZ: oz / l, knockback: p.knockback * 1.5, attackerTeam: Int(team))
        }
        let fireColor: float4
        switch p.kind {
        case .magic: fireColor = float4(0.3, 1.0, 0.45, 1)
        case .plasma: fireColor = float4(0.3, 0.9, 1.0, 1)
        case .boulder, .cannonball: fireColor = float4(0.7, 0.6, 0.45, 1)
        default: fireColor = float4(1.0, 0.55, 0.15, 1)
        }
        let fiery = p.kind == .fireball || p.kind == .bomb || p.kind == .magic || p.kind == .plasma || p.kind == .rocket || p.kind == .shell
        let gh = terrain.height(p.pos.x, p.pos.z)
        if p.pos.y - gh < 2 {
            scars.splat(p.pos.x, p.pos.z, radius: radius * 1.1, mud: 120, scorch: fiery ? 230 : 40, blood: 0)
        }
        if fiery {
            for _ in 0..<Int(18 * scale + 6) {
                let v = float3(rng.signed(), rng.range(0.2, 1.2), rng.signed()) * radius * 2.2
                particles.append(Particle(pos: p.pos + float3(0, 0.4, 0), vel: v, color: fireColor, size: rng.range(0.8, 1.6) * radius * 0.5, grow: 1.2, life: 0, maxLife: rng.range(0.35, 0.7), gravity: -2, drag: 3, additive: 1))
            }
            emitFlash(p.pos + float3(0, 0.5, 0), size: radius * 2.5)
            emitSmoke(p.pos + float3(0, 0.6, 0), amount: Int(6 * scale + 3), size: radius * 0.55, linger: 0.8)
        }
        // debris & dust
        for _ in 0..<Int(12 * scale + 4) {
            let v = float3(rng.signed() * 4, rng.range(3, 9), rng.signed() * 4) * (0.6 + scale * 0.4)
            particles.append(Particle(pos: p.pos + float3(0, 0.2, 0), vel: v, color: float4(0.32, 0.26, 0.2, 1), size: rng.range(0.12, 0.3), grow: 0, life: 0, maxLife: rng.range(0.8, 1.4), gravity: 14, drag: 0.5, additive: 0))
        }
        emitDust(p.pos, amount: Int(6 * scale + 2))
    }

    // MARK: - Particles

    private func updateParticles(dt: Float) {
        var w = 0
        let terrain = self.terrain
        let wind = self.wind
        particles.withUnsafeMutableBufferPointer { buf in
        for i in 0..<buf.count {
            var p = buf[i]
            p.life += dt
            if p.life >= p.maxLife { continue }
            p.vel.y -= p.gravity * dt
            p.vel *= max(0, 1 - p.drag * dt)
            p.pos += p.vel * dt
            if p.gravity <= 0 && p.additive < 0.5 {
                // smoke and dust drift with the wind, more as they rise and spread
                let k = min(1, p.life * 0.8)
                p.pos.x += wind.x * k * dt
                p.pos.z += wind.y * k * dt
            }
            p.size = max(0.01, p.size + p.grow * dt)
            if p.gravity > 0 {
                let g = terrain.height(p.pos.x, p.pos.z)
                if p.pos.y < g + 0.02 { p.pos.y = g + 0.02; p.vel = .zero }
            }
            buf[w] = p
            w += 1
        }
        }
        particles.removeLast(particles.count - w)
        if particles.count > 45000 { particles.removeFirst(particles.count - 45000) }
    }

    func emitBlood(_ pos: float3, dirX: Float, dirZ: Float, amount: Int, bone: Bool) {
        for _ in 0..<amount {
            let v = float3(dirX * rng.range(0.5, 3) + rng.signed(), rng.range(0.5, 3.5), dirZ * rng.range(0.5, 3) + rng.signed())
            let c = bone ? float4(0.85, 0.82, 0.72, 1) : float4(rng.range(0.45, 0.6), 0.03, 0.03, 1)
            particles.append(Particle(pos: pos, vel: v, color: c, size: rng.range(0.07, 0.15), grow: 0, life: 0, maxLife: rng.range(0.5, 0.9), gravity: 12, drag: 0.5, additive: 0))
        }
    }

    func emitSparks(_ pos: float3, amount: Int) {
        for _ in 0..<amount {
            let v = float3(rng.signed() * 4, rng.range(1, 4), rng.signed() * 4)
            particles.append(Particle(pos: pos, vel: v, color: float4(1, 0.85, 0.4, 1), size: 0.08, grow: -0.1, life: 0, maxLife: rng.range(0.15, 0.35), gravity: 9, drag: 1, additive: 1))
        }
    }

    func emitDust(_ pos: float3, amount: Int, size: Float = 1) {
        let look = terrain.style.look
        let base = (look.dirt * 0.7 + look.grassB * 0.3) * 1.15
        for _ in 0..<amount {
            let v = float3(rng.signed() * 1.2, rng.range(0.3, 1.2), rng.signed() * 1.2)
            particles.append(Particle(pos: pos + float3(rng.signed() * 0.4, 0, rng.signed() * 0.4), vel: v, color: float4(base.x, base.y, base.z, 0.42), size: rng.range(0.6, 1.0) * size, grow: 1.1 * size, life: 0, maxLife: rng.range(1.8, 3.2), gravity: -0.05, drag: 1.4, additive: 0))
        }
    }

    /// linger scales how long the smoke hangs around (1 = 4–8 seconds).
    func emitSmoke(_ pos: float3, amount: Int, size: Float, linger: Float = 1) {
        for _ in 0..<amount {
            let v = float3(rng.signed() * 0.8, rng.range(0.3, 1.4), rng.signed() * 0.8)
            let g = rng.range(0.55, 0.75)
            particles.append(Particle(pos: pos, vel: v, color: float4(g, g, g, 0.4), size: size * rng.range(0.6, 1.2), grow: size * 0.75, life: 0, maxLife: max(0.6, rng.range(4.0, 8.0) * linger), gravity: -0.12, drag: 1.0, additive: 0))
        }
    }

    func emitFlash(_ pos: float3, size: Float = 1.2) {
        particles.append(Particle(pos: pos, vel: .zero, color: float4(1, 0.8, 0.4, 1), size: size, grow: size * 2, life: 0, maxLife: 0.12, gravity: 0, drag: 0, additive: 1))
    }

    func emitMagic(_ pos: float3, color: float4, amount: Int) {
        for _ in 0..<amount {
            let v = float3(rng.signed() * 2, rng.range(0.5, 3), rng.signed() * 2)
            particles.append(Particle(pos: pos, vel: v, color: color, size: rng.range(0.2, 0.45), grow: -0.3, life: 0, maxLife: rng.range(0.5, 1.0), gravity: -0.5, drag: 1.5, additive: 1))
        }
    }
}
