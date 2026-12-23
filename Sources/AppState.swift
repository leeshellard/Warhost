import Foundation
import SwiftUI
import AppKit

/// Live numbers for the HUD, kept separate so they don't re-render the sidebar.
final class HudModel: ObservableObject {
    @Published var redAlive = 0
    @Published var blueAlive = 0
    @Published var redKills = 0
    @Published var blueKills = 0
    @Published var redStart = 0
    @Published var blueStart = 0
    @Published var fps = 0
    /// Survivors per unit type, for the troop chart.
    @Published var roster: [RosterEntry] = []
}

struct RosterEntry: Identifiable, Equatable {
    let id: Int            // unit type index
    var alive: [Int]       // [red, blue]
    var start: [Int]       // [red, blue] at the start of the battle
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
        didSet {
            guard mapStyle != oldValue else { return }
            // a new map returns the armies to their deployment, so the old result and any open replay go with it
            winner = nil
            replaying = false
            game.setMap(mapStyle)
            syncRunState()
        }
    }
    @Published var speed: Double = 1 { didSet { game.speed = Float(speed) } }
    @Published var running = false
    @Published var started = false
    @Published var winner: Int? = nil
    @Published var showHelp = true
    @Published var showRoster = true
    var benchStarted = false
    @Published var quality: GraphicsQuality = .high {
        didSet { if quality != oldValue && ProcessInfo.processInfo.environment["WARHOST_LOG"] != nil { print("AUTO \(oldValue.name) -> \(quality.name)"); fflush(stdout) } }
    }
    @Published var autoQuality = true
    private var rosterStart: [[Int]] = [[], []]
    @Published var rendererError: String?
    /// The unit open in the unit maker, if any.
    @Published var editingUnit: CustomUnitSpec?
    var editingIsNew = false

    var mouseInsideIsOrbiting = false
    var fps: Int {
        get { hud.fps }
        set { if hud.fps != newValue { hud.fps = newValue } }
    }

    // MARK: Auto quality
    // Judged by GPU time per frame, not frame rate: macOS slows down covered windows,
    // which would make the frame rate look bad when the game itself is fine.
    private var slowSamples = 0
    private var fastSamples = 0
    private var holdUntil = Date().addingTimeInterval(5)   // ignore start-up hitches
    private var ceiling: GraphicsQuality? = nil              // a level that proved too slow recently
    private var ceilingUntil = Date.distantPast

    /// Called about twice a second with the average GPU milliseconds per frame.
    func reportGPU(ms: Double) {
        guard autoQuality, !benchStarted, ms > 0 else { return }
        let now = Date()
        if now < holdUntil { return }
        if ms > 28 { slowSamples += 1; fastSamples = 0 }
        else if ms < 10 { fastSamples += 1; slowSamples = 0 }
        else { slowSamples = 0; fastSamples = 0 }

        if slowSamples >= 4, let lower = GraphicsQuality(rawValue: quality.rawValue - 1) {
            ceiling = quality; ceilingUntil = now.addingTimeInterval(60)
            quality = lower
            slowSamples = 0; holdUntil = now.addingTimeInterval(2.5)
        } else if fastSamples >= 10, let higher = GraphicsQuality(rawValue: quality.rawValue + 1) {
            fastSamples = 0
            if let c = ceiling, now < ceilingUntil, higher.rawValue >= c.rawValue { return }
            quality = higher
            holdUntil = now.addingTimeInterval(2.5)
        }
    }

    /// Give Auto a moment after loading something new before it judges speed again.
    func holdAutoQuality(_ seconds: Double = 3) {
        holdUntil = max(holdUntil, Date().addingTimeInterval(seconds))
        slowSamples = 0; fastSamples = 0
    }

    func setQuality(_ q: GraphicsQuality?) {
        if let q = q { autoQuality = false; quality = q } else { autoQuality = true; ceiling = nil }
    }
    private var lastRefresh = Date.distantPast

    init() {
        game = Game(style: .vale)
        selectedUnit = UnitCatalog.named("Swordsman")
        game.state = self
        game.loadScenario(.classic)
        if let q = ProcessInfo.processInfo.environment["WARHOST_QUALITY"],
           let gq = GraphicsQuality.allCases.first(where: { $0.name.lowercased() == q.lowercased() }) {
            quality = gq
            autoQuality = false
        }
        if let m = ProcessInfo.processInfo.environment["WARHOST_MAP"], let n = Int(m), let ms = MapStyle(rawValue: n) { mapStyle = ms }
        // test option: WARHOST_AUTOSTART=<scenario number> loads and starts a battle
        if let a = ProcessInfo.processInfo.environment["WARHOST_AUTOSTART"], let n = Int(a), let sc = Scenario(rawValue: n) {
            game.loadScenario(sc)
            game.start()
            running = game.running; started = game.started
        }
        applyTestCamera()
        snapshotStart()
        // test option: WARHOST_REPLAYTEST=<seconds> fights that long, opens the replay,
        // jumps to the middle, saves a screenshot and quits.
        if let r = ProcessInfo.processInfo.environment["WARHOST_REPLAYTEST"], let secs = Double(r) {
            replayTest = true
            DispatchQueue.main.asyncAfter(deadline: .now() + secs) {
                self.startReplay()
                print("REPLAY frames=\(self.game.recorder.frames.count) duration=\(self.game.recorder.duration) active=\(self.replaying)"); fflush(stdout)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self.game.replayPlaying = false
                    self.game.replayTime = self.game.recorder.duration / 2
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.takeScreenshot() }
                }
            }
        }
    }
    private var replayTest = false

    /// Optional test camera: WARHOST_CAMERA="distance,pitch,x,z,yaw"
    func applyTestCamera() {
        guard let cam = ProcessInfo.processInfo.environment["WARHOST_CAMERA"] else { return }
        let f = cam.split(separator: ",").compactMap { Float($0) }
        if f.count >= 2 { game.camera.distance = f[0]; game.camera.pitch = f[1] }
        if f.count >= 4 { game.camera.target = float3(f[2], game.terrain.height(f[2], f[3]), f[3]) }
        if f.count >= 5 { game.camera.yaw = f[4] }
    }

    func select(unit: UnitType) {
        selectedUnit = unit.id
        formationCount = Double(unit.defaultCount)
        formationColumns = Double(max(1, min(unit.defaultCount, Int((Double(unit.defaultCount) * 2).squareRoot() * 1.6))))
        tool = .place
    }

    // MARK: Custom units

    func newCustomUnit() {
        var s = CustomUnitSpec()
        s.name = "Custom unit \(UnitCatalog.custom.count + 1)"
        editingIsNew = true
        editingUnit = s
    }

    func editCustom(_ type: UnitType) {
        let i = type.id - UnitCatalog.builtIn.count
        guard i >= 0 && i < UnitCatalog.custom.count else { return }
        editingIsNew = false
        editingUnit = UnitCatalog.custom[i]
    }

    func saveCustom(_ spec: CustomUnitSpec) {
        var list = UnitCatalog.custom
        if let i = list.firstIndex(where: { $0.id == spec.id }) { list[i] = spec } else { list.append(spec) }
        UnitCatalog.setCustom(list)
        game.battle.refreshCatalog()
        editingUnit = nil
        selectedFaction = .custom
        if let i = list.firstIndex(where: { $0.id == spec.id }) { select(unit: UnitCatalog.all[UnitCatalog.builtIn.count + i]) }
        refreshCounts(force: true)
    }

    func deleteCustom(_ spec: CustomUnitSpec) {
        var list = UnitCatalog.custom
        guard let i = list.firstIndex(where: { $0.id == spec.id }) else { editingUnit = nil; return }
        let removedId = UnitCatalog.builtIn.count + i
        if replaying { stopReplay() }   // back to the live battle before its unit types change
        list.remove(at: i)
        UnitCatalog.setCustom(list)
        game.unitTypeRemoved(removedId)
        rosterStart = [[], []]
        editingUnit = nil
        if let first = UnitCatalog.units(of: .custom).first { select(unit: first) } else { selectedUnit = UnitCatalog.named("Swordsman") }
        refreshCounts(force: true)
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
        refreshRoster()
    }

    /// Count living soldiers of each unit type, per team.
    private func countByType() -> [[Int]] {
        let b = game.battle
        let n = b.types.count
        var c = [[Int]](repeating: [Int](repeating: 0, count: n), count: 2)
        for i in 0..<b.count where b.alive[i] {
            let t = Int(b.team[i]), k = Int(b.kind[i])
            if t < 2 && k < n { c[t][k] += 1 }
        }
        return c
    }

    private func refreshRoster() {
        let c = countByType()
        let n = c[0].count
        if rosterStart[0].count != n { rosterStart = c }
        var rows: [RosterEntry] = []
        for k in 0..<n {
            let s = [max(rosterStart[0][k], c[0][k]), max(rosterStart[1][k], c[1][k])]
            if s[0] + s[1] == 0 { continue }
            rows.append(RosterEntry(id: k, alive: [c[0][k], c[1][k]], start: s))
        }
        rows.sort { ($0.start[0] + $0.start[1], $1.id) > ($1.start[0] + $1.start[1], $0.id) }
        if rows != hud.roster { hud.roster = rows }
    }

    private func snapshotStart() {
        hud.redStart = game.battle.aliveCount[0]
        hud.blueStart = game.battle.aliveCount[1]
        rosterStart = countByType()
    }

    private func syncRunState() {
        running = game.running
        started = game.started
        refreshCounts(force: true)
    }

    // MARK: - Actions

    func toggleRun() {
        if replaying { game.replayPlaying.toggle(); objectWillChange.send(); return }
        if game.running {
            game.pause()
        } else {
            if !game.started { snapshotStart() }
            game.start()
        }
        syncRunState()
    }

    // MARK: Screenshots

    @Published var lastScreenshot: URL?
    @Published var screenshotFailed = false
    weak var renderer: Renderer?

    func takeScreenshot() {
        renderer?.captureRequested = true
    }

    func screenshotSaved(_ url: URL?) {
        if replayTest {
            print("SHOT \(url?.path ?? "failed") alive=\(game.battle.aliveCount)"); fflush(stdout)
            stopReplay()
            print("RESTORED alive=\(game.battle.aliveCount) time=\(game.battle.time)"); fflush(stdout)
            exit(0)
        }
        screenshotFailed = url == nil
        lastScreenshot = url
        // hide the toast after a while
        let shown = url
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if self?.lastScreenshot == shown { self?.lastScreenshot = nil }
        }
    }

    func revealScreenshot() {
        if let u = lastScreenshot { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }

    func shareScreenshot() {
        guard let u = lastScreenshot, let window = NSApp.keyWindow ?? NSApp.windows.first, let view = window.contentView else { return }
        let picker = NSSharingServicePicker(items: [u])
        let r = NSRect(x: view.bounds.midX, y: 60, width: 1, height: 1)
        picker.show(relativeTo: r, of: view, preferredEdge: .maxY)
    }

    // MARK: Replay

    @Published var replaying = false

    func startReplay() {
        game.enterReplay()
        replaying = game.replayActive
        syncRunState()
    }

    func stopReplay() {
        game.exitReplay()
        replaying = false
        syncRunState()
        refreshCounts(force: true)
    }

    func reset() {
        winner = nil
        replaying = false
        game.rebuildFromDeployment()
        syncRunState()
        snapshotStart()
    }

    func clear() {
        winner = nil
        replaying = false
        game.clearAll()
        syncRunState()
        snapshotStart()
    }

    func load(_ s: Scenario) {
        winner = nil
        replaying = false
        holdAutoQuality()
        game.loadScenario(s)
        syncRunState()
        snapshotStart()
    }
}
