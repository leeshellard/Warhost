import Foundation
import simd
import AppKit

struct OrbitCamera {
    var target = float3(0, 0, 0)
    var yaw: Float = .pi - 0.45
    var pitch: Float = 0.36
    var distance: Float = 90

    var eye: float3 {
        target + float3(cosf(pitch) * sinf(yaw), sinf(pitch), cosf(pitch) * cosf(yaw)) * distance
    }
    var groundForward: float2 { float2(-sinf(yaw), -cosf(yaw)) }
    var groundRight: float2 { float2(cosf(yaw), -sinf(yaw)) }
}

struct Deployment {
    var kind: Int
    var team: Int
    var x: Float
    var z: Float
    var facing: Float
}

enum Tool: Int { case place, erase }

/// Owns the simulation, camera and input; driven by the renderer each frame.
final class Game {
    private(set) var terrain: Terrain
    private(set) var battle: Battle
    var camera = OrbitCamera()
    var deployment: [Deployment] = []
    var running = false
    var started = false
    var speed: Float = 1
    weak var state: AppState?

    var keys = Set<UInt16>()
    var shake: Float = 0
    var hoverPoint: float3?
    var viewProj = matrix_identity_float4x4
    var invViewProj = matrix_identity_float4x4
    var viewSize = CGSize(width: 1, height: 1)
    private var accumulator: Float = 0
    private var lastPlaced: float3?
    private var cinematic = false

    // Replays
    let recorder = ReplayRecorder()
    private(set) var replayActive = false
    var replayTime: Float = 0
    var replayPlaying = false
    var replaySpeed: Float = 1
    private var liveSave: Battle.Saved?

    init(style: MapStyle) {
        terrain = Terrain(style: style)
        battle = Battle(terrain: terrain)
        camera.target.y = terrain.height(0, 0)
    }

    // MARK: - Map

    func setMap(_ style: MapStyle) {
        terrain = Terrain(style: style)
        battle.terrain = terrain
        rebuildFromDeployment()
    }

    // MARK: - Frame update

    func update(realDt: Float) {
        let dt = min(realDt, 1.0 / 20.0)
        battle.explosionLog.removeAll()
        battle.soundEvents.removeAll(keepingCapacity: true)
        shake *= expf(-dt * 6)
        updateCamera(dt: dt)
        if replayActive {
            if replayPlaying {
                replayTime += dt * replaySpeed
                if replayTime >= recorder.duration { replayTime = recorder.duration; replayPlaying = false }
            }
            recorder.apply(replayTime, to: battle, realDt: dt * (replayPlaying ? replaySpeed : 0))
            battle.tickEffects(dt: dt)
            SoundEngine.shared.update(events: [], camera: camera, running: false)
            return
        }
        if running {
            accumulator += dt * speed
            let step: Float = 1.0 / 60.0
            var n = 0
            while accumulator >= step && n < 8 {
                battle.step(dt: step)
                accumulator -= step
                n += 1
            }
            if n == 8 { accumulator = 0 }
            if started { recorder.record(battle) }
            for e in battle.explosionLog {
                let d = simd_distance(e.0, camera.target) + camera.distance * 0.5
                shake = min(1.2, shake + e.1 * 18 / (d * d + 30))
            }
            checkVictory()
        }
        SoundEngine.shared.update(events: battle.soundEvents, camera: camera, running: running)
    }

    private func checkVictory() {
        guard started, let st = state else { return }
        let a = battle.aliveCount
        if st.winner == nil && (a[0] == 0 || a[1] == 0) && (a[0] + a[1] > 0) {
            st.winner = a[0] > 0 ? 0 : 1
        }
    }

    private func updateCamera(dt: Float) {
        var move = float2(0, 0)
        if keys.contains(13) || keys.contains(126) { move.y += 1 } // W / up
        if keys.contains(1) || keys.contains(125) { move.y -= 1 }  // S / down
        if keys.contains(0) || keys.contains(123) { move.x -= 1 }  // A / left
        if keys.contains(2) || keys.contains(124) { move.x += 1 }  // D / right
        let fast: Float = NSEvent.modifierFlags.contains(.shift) ? 2.5 : 1
        let panSpeed = (20 + camera.distance * 0.9) * fast
        let delta = (camera.groundForward * move.y + camera.groundRight * move.x) * panSpeed * dt
        camera.target.x = clampf(camera.target.x + delta.x, -Terrain.size / 2 + 20, Terrain.size / 2 - 20)
        camera.target.z = clampf(camera.target.z + delta.y, -Terrain.size / 2 + 20, Terrain.size / 2 - 20)
        if keys.contains(12) { camera.yaw += dt * 1.6 }   // Q
        if keys.contains(14) { camera.yaw -= dt * 1.6 }   // E
        if keys.contains(15) { camera.pitch = clampf(camera.pitch + dt * 0.9, 0.08, 1.45) } // R
        if keys.contains(3) { camera.pitch = clampf(camera.pitch - dt * 0.9, 0.08, 1.45) }  // F
        if cinematic { camera.yaw += dt * 0.08 }
        let groundY = terrain.height(camera.target.x, camera.target.z)
        camera.target.y += (groundY - camera.target.y) * min(1, dt * 6)
    }

    func orbit(dx: Float, dy: Float) {
        camera.yaw -= dx * 0.006
        camera.pitch = clampf(camera.pitch + dy * 0.005, 0.08, 1.45)
    }

    func pan(dx: Float, dy: Float) {
        let s = camera.distance * 0.0022
        let d = camera.groundRight * (-dx * s) + camera.groundForward * (dy * s)
        camera.target.x = clampf(camera.target.x + d.x, -Terrain.size / 2 + 20, Terrain.size / 2 - 20)
        camera.target.z = clampf(camera.target.z + d.y, -Terrain.size / 2 + 20, Terrain.size / 2 - 20)
    }

    func zoom(_ amount: Float) {
        camera.distance = clampf(camera.distance * expf(-amount), 6, 420)
    }

    func toggleCinematic() { cinematic.toggle() }

    /// Safe eye position (kept above the ground).
    var eye: float3 {
        var e = camera.eye
        if shake > 0.01 {
            let t = Float(CACurrentMediaTime())
            e += float3(sinf(t * 53), sinf(t * 61 + 1), cosf(t * 47)) * shake * 0.5
        }
        let g = terrain.height(e.x, e.z) + 2.5
        if e.y < g { e.y = g }
        return e
    }

    // MARK: - Picking

    func pick(viewPoint p: CGPoint) -> float3? {
        let w = Float(max(viewSize.width, 1)), h = Float(max(viewSize.height, 1))
        let ndc = float2(Float(p.x) / w * 2 - 1, Float(p.y) / h * 2 - 1)
        let n4 = invViewProj * float4(ndc.x, ndc.y, 0, 1)
        let f4 = invViewProj * float4(ndc.x, ndc.y, 1, 1)
        let n = float3(n4.x, n4.y, n4.z) / n4.w
        let f = float3(f4.x, f4.y, f4.z) / f4.w
        return terrain.raycast(origin: n, dir: simd_normalize(f - n))
    }

    // MARK: - Placement

    func formationSlots(at c: float3, kind: Int, team: Int, count: Int, columns: Int) -> [float2] {
        let t = UnitCatalog.all[kind]
        let sp = max(t.stats.radius * 2.25, 1.15)
        let cols = max(1, min(columns, count))
        let rows = (count + cols - 1) / cols
        let face: Float = team == 0 ? 0 : .pi
        let fwd = float2(sinf(face), cosf(face))
        let right = float2(cosf(face), -sinf(face))
        var out: [float2] = []
        out.reserveCapacity(count)
        var rng = RNG(seed: UInt64(abs(Int(c.x * 13 + c.z * 7))))
        for i in 0..<count {
            let r = i / cols, col = i % cols
            let inRow = r == rows - 1 ? count - r * cols : cols
            let offC = Float(col) - Float(inRow - 1) / 2
            let offR = Float(r) - Float(rows - 1) / 2
            let across: float2 = right * (offC * sp)
            let back: float2 = fwd * (offR * sp)
            let jitter: float2 = float2(rng.signed(), rng.signed()) * (sp * 0.12)
            let p: float2 = float2(c.x, c.z) + across - back + jitter
            out.append(p)
        }
        return out
    }

    func placeFormation(at c: float3, kind: Int, team: Int, count: Int, columns: Int) {
        let face: Float = team == 0 ? 0 : .pi
        for p in formationSlots(at: c, kind: kind, team: team, count: count, columns: columns) {
            if battle.count >= maxUnits { break }
            battle.addUnit(kind: kind, team: team, x: p.x, z: p.y, facing: face)
            if !started { deployment.append(Deployment(kind: kind, team: team, x: p.x, z: p.y, facing: face)) }
        }
        state?.refreshCounts(force: true)
    }

    func erase(at c: float3, radius: Float) {
        battle.removeUnits(nearX: c.x, z: c.z, radius: radius)
        if !started {
            deployment.removeAll { d in
                let dx = d.x - c.x, dz = d.z - c.z
                return dx * dx + dz * dz < radius * radius
            }
        }
        state?.refreshCounts(force: true)
    }

    func mouseDown(at p: CGPoint) {
        guard !replayActive, let st = state, let hit = pick(viewPoint: p) else { return }
        if st.tool == .place {
            placeFormation(at: hit, kind: st.selectedUnit, team: st.selectedTeam, count: Int(st.formationCount), columns: Int(st.formationColumns))
            lastPlaced = hit
        } else {
            erase(at: hit, radius: Float(st.eraseRadius))
        }
    }

    func mouseDragged(to p: CGPoint) {
        guard !replayActive, let st = state, let hit = pick(viewPoint: p) else { return }
        hoverPoint = hit
        if st.tool == .place {
            let t = UnitCatalog.all[st.selectedUnit]
            let sp = max(t.stats.radius * 2.25, 1.15)
            let cols = Float(max(1, min(Int(st.formationColumns), Int(st.formationCount))))
            let rows = ceilf(Float(st.formationCount) / cols)
            let minGap = max(cols, rows) * sp + sp
            if let last = lastPlaced, simd_distance(float2(last.x, last.z), float2(hit.x, hit.z)) < minGap { return }
            placeFormation(at: hit, kind: st.selectedUnit, team: st.selectedTeam, count: Int(st.formationCount), columns: Int(st.formationColumns))
            lastPlaced = hit
        } else {
            erase(at: hit, radius: Float(st.eraseRadius))
        }
    }

    func mouseUp() { lastPlaced = nil }

    // MARK: - Battle control

    func start() {
        if !started { started = true; recorder.reset(); recorder.record(battle, force: true); SoundEngine.shared.battleStarted() }
        running = true
    }

    func pause() { running = false }

    var canReplay: Bool { started && !recorder.isEmpty }

    func enterReplay() {
        guard !replayActive else { return }
        recorder.record(battle, force: true)
        guard !recorder.isEmpty else { return }
        running = false
        liveSave = battle.save()
        replayActive = true
        replayTime = 0
        replayPlaying = true
    }

    func exitReplay() {
        guard replayActive else { return }
        if let s = liveSave { battle.restore(s) }
        liveSave = nil
        replayActive = false
        replayPlaying = false
    }

    /// A custom unit design was deleted. Its soldiers leave the field, the saved deployment and the
    /// replay, and every later unit type id moves down by one to stay in step with the catalog.
    func unitTypeRemoved(_ id: Int) {
        exitReplay()
        battle.refreshCatalog(removed: id)
        deployment.removeAll { $0.kind == id }
        for i in deployment.indices where deployment[i].kind > id { deployment[i].kind -= 1 }
        recorder.unitTypeRemoved(id)
    }

    func rebuildFromDeployment() {
        replayActive = false; liveSave = nil
        recorder.reset()
        battle.clear()
        for d in deployment { battle.addUnit(kind: d.kind, team: d.team, x: d.x, z: d.z, facing: d.facing) }
        running = false
        started = false
        accumulator = 0
    }

    func clearAll() {
        deployment.removeAll()
        rebuildFromDeployment()
    }

    // MARK: - Scenarios

    private func block(_ team: Int, _ name: String, _ x: Float, _ z: Float, _ count: Int, _ cols: Int) {
        let k = UnitCatalog.named(name)
        placeFormation(at: float3(x, 0, z), kind: k, team: team, count: count, columns: cols)
    }

    /// Mirror helper: the blue army is laid out with z flipped.
    private func army(_ team: Int, _ entries: [(String, Float, Float, Int, Int)]) {
        let sign: Float = team == 0 ? -1 : 1
        for e in entries { block(team, e.0, e.1, e.2 * sign, e.3, e.4) }
    }

    func loadScenario(_ s: Scenario) {
        clearAll()
        switch s {
        case .classic:
            army(0, [("Swordsman", -30, 35, 120, 30), ("Spearman", 30, 35, 120, 30), ("Archer", 0, 52, 120, 40),
                     ("Knight", -80, 40, 40, 10), ("Knight", 80, 40, 40, 10), ("King", 0, 62, 1, 1), ("Crossbowman", 0, 58, 60, 30)])
            army(1, [("Orc Warrior", -25, 35, 140, 35), ("Goblin", 35, 35, 220, 40), ("Orc Archer", 0, 55, 100, 40),
                     ("Wolf Rider", -85, 40, 40, 10), ("Wolf Rider", 85, 40, 40, 10), ("Troll", 0, 45, 6, 6)])
        case .legionVsUndead:
            army(0, [("Legionary", -20, 30, 200, 40), ("Hoplite", 50, 30, 120, 30), ("Slinger", 0, 48, 120, 40),
                     ("Equites", -80, 35, 50, 10), ("War Elephant", 0, 40, 5, 5), ("Onager", -20, 75, 3, 3), ("Onager", 20, 75, 3, 3)])
            army(1, [("Skeleton", 0, 30, 400, 60), ("Zombie", 0, 40, 200, 50), ("Skeleton Archer", 0, 55, 150, 50),
                     ("Death Knight", 90, 35, 40, 10), ("Necromancer", 0, 70, 8, 8), ("Bone Giant", -40, 45, 3, 3), ("Bone Giant", 40, 45, 3, 3)])
        case .musketLine:
            army(0, [("Musketeer", 0, 30, 240, 80), ("Pikeman", 0, 38, 160, 80), ("Grenadier", 0, 46, 60, 30),
                     ("Cannon", -40, 65, 4, 4), ("Cannon", 40, 65, 4, 4), ("Cuirassier", 100, 40, 40, 10)])
            army(1, [("Knight", -40, 60, 120, 30), ("Knight", 40, 60, 120, 30), ("Peasant", 0, 40, 500, 70), ("King", 0, 80, 1, 1)])
        case .giants:
            army(0, [("Stone Golem", -30, 25, 4, 4), ("Treant", 30, 25, 4, 4), ("Battle Mage", 0, 55, 30, 15), ("Spellblade", 0, 35, 120, 30)])
            army(1, [("Troll", -30, 25, 6, 6), ("Bone Giant", 30, 25, 4, 4), ("Goblin", 0, 35, 400, 50), ("Necromancer", 0, 60, 6, 6)])
        case .epic:
            army(0, [("Swordsman", -60, 30, 1000, 70), ("Spearman", 60, 30, 1000, 70), ("Archer", 0, 60, 1200, 120),
                     ("Knight", -140, 35, 300, 20), ("Knight", 140, 35, 300, 20), ("Musketeer", 0, 45, 600, 120), ("Cannon", 0, 85, 12, 12)])
            army(1, [("Skeleton", 0, 30, 2500, 150), ("Zombie", 0, 42, 1500, 120), ("Skeleton Archer", 0, 60, 800, 100),
                     ("Death Knight", -140, 35, 300, 20), ("Death Knight", 140, 35, 300, 20), ("Bone Giant", 0, 50, 10, 10), ("Necromancer", 0, 80, 20, 20)])
        case .dragonsVsModern:
            army(0, [("Rifleman", 0, 35, 200, 50), ("Heavy Gunner", -50, 38, 40, 20), ("Heavy Gunner", 50, 38, 40, 20),
                     ("Rocket Trooper", 0, 45, 60, 30), ("Tank", -60, 55, 4, 4), ("Tank", 60, 55, 4, 4), ("Attack Helicopter", 0, 70, 4, 4)])
            army(1, [("Dragon", -40, 60, 2, 2), ("Dragon", 40, 60, 2, 2), ("Wyvern", 0, 50, 14, 7), ("Minotaur", 0, 30, 30, 15),
                     ("Cyclops", -30, 38, 3, 3), ("Cyclops", 30, 38, 3, 3), ("Frost Giant", 0, 70, 3, 3)])
        case .aliensVsRobots:
            army(0, [("Battle Droid", 0, 35, 400, 80), ("Sentinel", 0, 28, 120, 60), ("Combat Drone", -60, 50, 30, 10), ("Combat Drone", 60, 50, 30, 10),
                     ("Titan Mech", -30, 60, 2, 2), ("Titan Mech", 30, 60, 2, 2)])
            army(1, [("Xeno Drone", 0, 28, 400, 80), ("Alien Trooper", 0, 40, 200, 60), ("Plasma Gunner", 0, 48, 50, 25),
                     ("Xeno Brute", -40, 34, 3, 3), ("Xeno Brute", 40, 34, 3, 3), ("Flying Saucer", 0, 70, 4, 4)])
        case .random:
            var rng = RNG(seed: UInt64(Date().timeIntervalSince1970 * 1000))
            for team in 0..<2 {
                let factions = UnitCatalog.playableFactions.filter { $0 != .custom }
                let faction = factions[rng.int(factions.count)]
                let units = UnitCatalog.units(of: faction)
                var x: Float = -90
                for u in units {
                    let n = max(1, Int(Float(u.defaultCount) * rng.range(1.0, 2.5)))
                    let cols = max(1, min(n, Int(sqrtf(Float(n)) * 2)))
                    let z: Float = (u.role == .ranged || u.role == .caster || u.role == .siege) ? 60 : 35
                    army(team, [(u.name, x, z, n, cols)])
                    x += 180 / Float(units.count)
                }
            }
        case .samuraiVsVikings:
            army(0, [("Samurai", -25, 35, 120, 30), ("Ashigaru", 35, 32, 160, 40), ("Yumi Archer", 0, 52, 120, 40), ("Teppo Gunner", 0, 60, 60, 30),
                     ("Ninja", -80, 30, 40, 10), ("Mounted Samurai", 85, 40, 40, 10), ("Shogun", 0, 66, 1, 1)])
            army(1, [("Raider", -20, 35, 180, 40), ("Shieldmaiden", 40, 33, 120, 30), ("Berserker", -70, 30, 60, 15),
                     ("Huscarl", 0, 42, 60, 20), ("Bowman", 0, 55, 100, 40), ("Jarl", 0, 48, 1, 1)])
        case .piratesVsZombies:
            army(0, [("Deckhand", -20, 35, 160, 40), ("Buccaneer", 25, 40, 100, 40), ("Pirate Musketeer", 0, 52, 100, 50),
                     ("Grenadier", 0, 58, 40, 20), ("Deck Cannon", -30, 72, 3, 3), ("Deck Cannon", 30, 72, 3, 3), ("Pirate Captain", 0, 64, 1, 1)])
            army(1, [("Shambler", -10, 40, 750, 70), ("Runner", 60, 40, 150, 30), ("Runner", -80, 40, 120, 30),
                     ("Bloater", 0, 52, 30, 15), ("Zombie Brute", 0, 60, 4, 4)])
        case .dinosVsMarines:
            army(0, [("Space Marine", -10, 45, 60, 20), ("Plasma Marine", 25, 50, 30, 15), ("Assault Marine", 0, 38, 60, 20),
                     ("Dreadnought", -40, 50, 3, 3), ("Gunship", 0, 70, 2, 2)])
            army(1, [("Raptor", -40, 40, 140, 30), ("Raptor", 50, 40, 120, 30), ("Triceratops", 0, 48, 12, 6),
                     ("T-Rex", 0, 60, 3, 3), ("Pteranodon", 0, 70, 14, 7)])
        case .allFactions:
            // every team draws a mix of unit types from across all the factions
            var rng = RNG(seed: UInt64(Date().timeIntervalSince1970 * 1000))
            let pool = UnitCatalog.all.filter { $0.role != .hero }
            for team in 0..<2 {
                var picks: [UnitType] = []
                while picks.count < 9 {
                    let u = pool[rng.int(pool.count)]
                    if !picks.contains(where: { $0.id == u.id }) { picks.append(u) }
                }
                var x: Float = -90
                for u in picks {
                    let n = max(1, Int(Float(u.defaultCount) * rng.range(1.0, 1.8)))
                    let cols = max(1, min(n, Int(sqrtf(Float(n)) * 2)))
                    let back = u.role == .ranged || u.role == .caster || u.role == .siege || u.role == .flying
                    army(team, [(u.name, x, back ? 60 : 35, n, cols)])
                    x += 180 / Float(picks.count)
                }
            }
        }
        camera.target = float3(0, terrain.height(0, -25), -25)
        camera.distance = s == .epic ? 170 : 90
    }
}

enum Scenario: Int, CaseIterable, Identifiable {
    case classic, legionVsUndead, musketLine, giants, dragonsVsModern, aliensVsRobots, epic, random
    case samuraiVsVikings, piratesVsZombies, dinosVsMarines, allFactions
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .classic: return "Kingdom vs Horde"
        case .legionVsUndead: return "Legion vs Undead"
        case .musketLine: return "Musket Line vs Knights"
        case .giants: return "Clash of Giants"
        case .dragonsVsModern: return "Dragons vs Modern Army"
        case .aliensVsRobots: return "Aliens vs Robots"
        case .epic: return "Epic: 10,000 soldiers"
        case .random: return "Random Armies"
        case .samuraiVsVikings: return "Samurai vs Vikings"
        case .piratesVsZombies: return "Pirates vs Zombie Horde"
        case .dinosVsMarines: return "Dinosaurs vs Space Marines"
        case .allFactions: return "All Factions Brawl"
        }
    }
}
