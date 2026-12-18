import Foundation
import SwiftUI

/// Live numbers for the HUD, kept separate so they don't re-render the sidebar.
final class HudModel: ObservableObject {
    @Published var redAlive = 0
    @Published var blueAlive = 0
    @Published var redKills = 0
    @Published var blueKills = 0
    @Published var redStart = 0
    @Published var blueStart = 0
    @Published var fps = 0
}

final class AppState: ObservableObject {
    let game: Game
    let hud = HudModel()

    @Published var selectedTeam = 0
    @Published var selectedFaction: Faction = .kingdom
    @Published var selectedUnit: Int
    @Published var formationCount: Double = 80
    @Published var formationColumns: Double = 20
    @Published var tool: Tool = .place
    @Published var eraseRadius: Double = 8
    @Published var mapStyle: MapStyle = .vale {
        didSet { if mapStyle != oldValue { game.setMap(mapStyle); syncRunState() } }
    }
    @Published var speed: Double = 1 { didSet { game.speed = Float(speed) } }
    @Published var running = false
    @Published var started = false
    @Published var winner: Int? = nil
    @Published var showHelp = true
    @Published var rendererError: String?

    var mouseInsideIsOrbiting = false
    var fps: Int {
        get { hud.fps }
        set { if hud.fps != newValue { hud.fps = newValue } }
    }
    private var lastRefresh = Date.distantPast

    init() {
        game = Game(style: .vale)
        selectedUnit = UnitCatalog.named("Swordsman")
        game.state = self
        game.loadScenario(.classic)
        // optional test camera: WARHOST_CAMERA="distance,pitch,x,z"
        if let cam = ProcessInfo.processInfo.environment["WARHOST_CAMERA"] {
            let f = cam.split(separator: ",").compactMap { Float($0) }
            if f.count >= 2 { game.camera.distance = f[0]; game.camera.pitch = f[1] }
            if f.count >= 4 { game.camera.target = float3(f[2], game.terrain.height(f[2], f[3]), f[3]) }
            if f.count >= 5 { game.camera.yaw = f[4] }
        }
        snapshotStart()
    }

    func select(unit: UnitType) {
        selectedUnit = unit.id
        formationCount = Double(unit.defaultCount)
        formationColumns = Double(max(1, min(unit.defaultCount, Int((Double(unit.defaultCount) * 2).squareRoot() * 1.6))))
        tool = .place
    }

    func select(faction: Faction) {
        selectedFaction = faction
        if let first = UnitCatalog.units(of: faction).first { select(unit: first) }
    }

    func refreshCounts(force: Bool) {
        let now = Date()
        if !force && now.timeIntervalSince(lastRefresh) < 0.2 { return }
        lastRefresh = now
        let b = game.battle
        if hud.redAlive != b.aliveCount[0] { hud.redAlive = b.aliveCount[0] }
        if hud.blueAlive != b.aliveCount[1] { hud.blueAlive = b.aliveCount[1] }
        if hud.redKills != b.kills[0] { hud.redKills = b.kills[0] }
        if hud.blueKills != b.kills[1] { hud.blueKills = b.kills[1] }
        if !game.started { snapshotStart() }
    }

    private func snapshotStart() {
        hud.redStart = game.battle.aliveCount[0]
        hud.blueStart = game.battle.aliveCount[1]
    }

    private func syncRunState() {
        running = game.running
        started = game.started
        refreshCounts(force: true)
    }

    // MARK: - Actions

    func toggleRun() {
        if game.running {
            game.pause()
        } else {
            if winner != nil { return }
            if !game.started { snapshotStart() }
            game.start()
        }
        syncRunState()
    }

    func reset() {
        winner = nil
        game.rebuildFromDeployment()
        syncRunState()
        snapshotStart()
    }

    func clear() {
        winner = nil
        game.clearAll()
        syncRunState()
        snapshotStart()
    }

    func load(_ s: Scenario) {
        winner = nil
        game.loadScenario(s)
        syncRunState()
        snapshotStart()
    }
}
