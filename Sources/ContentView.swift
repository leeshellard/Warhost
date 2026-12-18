import SwiftUI

private let red = Color(red: 0.78, green: 0.20, blue: 0.16)
private let blue = Color(red: 0.18, green: 0.38, blue: 0.78)
private let panel = Color(red: 0.11, green: 0.11, blue: 0.13)
private let card = Color(red: 0.16, green: 0.16, blue: 0.19)
private let gold = Color(red: 0.92, green: 0.72, blue: 0.30)

func teamColor(_ t: Int) -> Color { t == 0 ? red : blue }

struct ContentView: View {
    @ObservedObject var state: AppState

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(state: state)
                .frame(width: 310)
            ZStack {
                BattleViewport(state: state)
                Overlay(state: state, hud: state.hud)
            }
        }
        .background(panel)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    teamPicker
                    section("Faction") { factionGrid }
                    section("Units") { unitList }
                    section("Formation") { formation }
                    section("Battlefield") { battlefield }
                }
                .padding(14)
            }
            Divider()
            controls
                .padding(14)
        }
        .background(panel)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("WARHOST")
                .font(.system(size: 22, weight: .heavy, design: .serif))
                .foregroundColor(gold)
            Text("battle simulator")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
            Spacer()
        }
    }

    private var teamPicker: some View {
        HStack(spacing: 8) {
            ForEach(0..<2) { t in
                Button(action: { state.selectedTeam = t }) {
                    HStack {
                        Image(systemName: "flag.fill")
                        Text(t == 0 ? "Red Army" : "Blue Army").fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(teamColor(t).opacity(state.selectedTeam == t ? 1 : 0.25))
                    .foregroundColor(.white)
                    .cornerRadius(8)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(state.selectedTeam == t ? 0.7 : 0), lineWidth: 1.5))
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
    }

    private var factionGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
            ForEach(Faction.allCases) { f in
                Button(action: { state.select(faction: f) }) {
                    VStack(spacing: 3) {
                        Image(systemName: f.symbol).font(.system(size: 15))
                        Text(f.name).font(.system(size: 10, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(state.selectedFaction == f ? gold.opacity(0.9) : card)
                    .foregroundColor(state.selectedFaction == f ? .black : .primary)
                    .cornerRadius(7)
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
    }

    private var unitList: some View {
        VStack(spacing: 6) {
            ForEach(UnitCatalog.units(of: state.selectedFaction)) { u in
                UnitRow(unit: u, selected: state.selectedUnit == u.id, team: state.selectedTeam)
                    .onTapGesture { state.select(unit: u) }
            }
        }
    }

    private var formation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $state.tool) {
                Text("Place").tag(Tool.place)
                Text("Erase").tag(Tool.erase)
            }
            .pickerStyle(SegmentedPickerStyle())
            .labelsHidden()
            if state.tool == .place {
                labeledSlider("Soldiers", value: $state.formationCount, range: 1...600, format: "%.0f")
                labeledSlider("Columns", value: $state.formationColumns, range: 1...120, format: "%.0f")
                Text("Click the ground to deploy. Drag to paint more blocks.")
                    .font(.system(size: 10)).foregroundColor(.secondary)
            } else {
                labeledSlider("Radius", value: $state.eraseRadius, range: 2...40, format: "%.0f m")
                Text("Click or drag to remove soldiers.")
                    .font(.system(size: 10)).foregroundColor(.secondary)
            }
        }
    }

    private var battlefield: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Map", selection: $state.mapStyle) {
                ForEach(MapStyle.allCases) { m in Text(m.name).tag(m) }
            }
            Menu {
                ForEach(Scenario.allCases) { s in
                    Button(s.name) { state.load(s) }
                }
            } label: {
                Label("Load scenario…", systemImage: "map")
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Button(action: { state.toggleRun() }) {
                HStack {
                    Image(systemName: state.running ? "pause.fill" : "play.fill")
                    Text(state.running ? "Pause" : (state.started ? "Resume" : "Start Battle"))
                        .fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(state.running ? Color.orange : Color.green.opacity(0.85))
                .foregroundColor(.black)
                .cornerRadius(9)
            }
            .buttonStyle(PlainButtonStyle())
            HStack {
                Button(action: { state.reset() }) { Label("Reset", systemImage: "arrow.counterclockwise") }
                    .help("Return every soldier to the deployment you set up")
                Spacer()
                Button(action: { state.clear() }) { Label("Clear", systemImage: "trash") }
                    .help("Remove every soldier")
            }
            HStack {
                Text("Speed").font(.system(size: 11)).foregroundColor(.secondary)
                Picker("", selection: $state.speed) {
                    Text("¼×").tag(0.25)
                    Text("½×").tag(0.5)
                    Text("1×").tag(1.0)
                    Text("2×").tag(2.0)
                    Text("4×").tag(4.0)
                }
                .pickerStyle(SegmentedPickerStyle())
                .labelsHidden()
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.secondary)
            content()
        }
    }

    private func labeledSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: String) -> some View {
        HStack {
            Text(title).font(.system(size: 11)).frame(width: 58, alignment: .leading)
            Slider(value: value, in: range, step: 1)
            Text(String(format: format, value.wrappedValue))
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 46, alignment: .trailing)
        }
    }
}

struct UnitRow: View {
    let unit: UnitType
    let selected: Bool
    let team: Int

    private var roleSymbol: String {
        switch unit.role {
        case .melee: return "shield.fill"
        case .ranged: return "scope"
        case .cavalry: return "hare.fill"
        case .giant: return "figure.stand"
        case .siege: return "flame.fill"
        case .caster: return "wand.and.stars"
        case .hero: return "crown.fill"
        case .vehicle: return "car.fill"
        case .flying: return "paperplane.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().fill(teamColor(team).opacity(0.85))
                Image(systemName: roleSymbol).font(.system(size: 13, weight: .bold)).foregroundColor(.white)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(unit.name).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(unit.role.rawValue)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(4)
                }
                Text(unit.blurb).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(2)
                HStack(spacing: 6) {
                    stat("heart.fill", Int(unit.stats.hp))
                    stat("bolt.fill", Int(unit.stats.damage))
                    stat("shield.lefthalf.fill", Int(unit.stats.armor * 100), suffix: "%")
                    if unit.stats.projectile != nil { stat("scope", Int(unit.stats.range), suffix: "m") }
                    stat("speedometer", Int(unit.stats.speed.rounded()))
                }
                .padding(.top, 1)
            }
        }
        .padding(8)
        .background(selected ? gold.opacity(0.18) : card)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? gold : Color.clear, lineWidth: 1.5))
        .cornerRadius(8)
        .contentShape(Rectangle())
    }

    private func stat(_ symbol: String, _ v: Int, suffix: String = "") -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 8))
            Text("\(v)\(suffix)").font(.system(size: 10, design: .monospaced)).fixedSize()
        }
        .foregroundColor(.secondary)
    }
}

// MARK: - Overlay on the 3D view

struct Overlay: View {
    @ObservedObject var state: AppState
    @ObservedObject var hud: HudModel

    var body: some View {
        ZStack {
            VStack {
                scoreBar
                if !state.started {
                    Text("DEPLOYMENT — place your armies, then press Space or Start Battle")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.black.opacity(0.45))
                        .cornerRadius(6)
                        .foregroundColor(.white)
                }
                Spacer()
                HStack(alignment: .bottom) {
                    if state.showHelp { help } else {
                        Button(action: { state.showHelp = true }) { Image(systemName: "questionmark.circle") }
                    }
                    Spacer()
                    Text("\(hud.fps) fps · \(hud.redAlive + hud.blueAlive) alive")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.white.opacity(0.7))
                        .padding(6)
                        .background(Color.black.opacity(0.35))
                        .cornerRadius(5)
                }
            }
            .padding(12)

            if let w = state.winner {
                VStack(spacing: 10) {
                    Text(w == 0 ? "RED ARMY WINS" : "BLUE ARMY WINS")
                        .font(.system(size: 40, weight: .heavy, design: .serif))
                        .foregroundColor(.white)
                        .shadow(color: .black, radius: 6)
                    Text("\(w == 0 ? hud.redAlive : hud.blueAlive) survivors · \(w == 0 ? hud.redKills : hud.blueKills) kills")
                        .foregroundColor(.white.opacity(0.9))
                    HStack {
                        Button("Replay battle") { state.reset() }
                        Button("Keep watching") { state.winner = -1 }
                    }
                }
                .padding(28)
                .background(teamColor(w).opacity(0.85))
                .cornerRadius(14)
                .opacity(w < 0 ? 0 : 1)
            }

            if let err = state.rendererError {
                Text(err).padding().background(Color.red).cornerRadius(8)
            }
        }
    }

    private var scoreBar: some View {
        let total = max(hud.redAlive + hud.blueAlive, 1)
        let frac = CGFloat(hud.redAlive) / CGFloat(total)
        return HStack(spacing: 10) {
            teamLabel(0, alive: hud.redAlive, start: hud.redStart, kills: hud.redKills)
            GeometryReader { g in
                HStack(spacing: 0) {
                    Rectangle().fill(red).frame(width: g.size.width * frac)
                    Rectangle().fill(blue)
                }
                .cornerRadius(4)
            }
            .frame(height: 10)
            teamLabel(1, alive: hud.blueAlive, start: hud.blueStart, kills: hud.blueKills)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.black.opacity(0.45))
        .cornerRadius(10)
        .frame(maxWidth: 640)
    }

    private func teamLabel(_ t: Int, alive: Int, start: Int, kills: Int) -> some View {
        VStack(alignment: t == 0 ? .leading : .trailing, spacing: 1) {
            Text("\(alive)").font(.system(size: 18, weight: .bold, design: .monospaced)).foregroundColor(teamColor(t))
            Text(state.started ? "of \(start) · \(kills) kills" : (t == 0 ? "Red" : "Blue"))
                .font(.system(size: 9)).foregroundColor(.white.opacity(0.7))
        }
        .frame(width: 110, alignment: t == 0 ? .leading : .trailing)
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("CONTROLS").font(.system(size: 9, weight: .bold))
                Spacer()
                Button(action: { state.showHelp = false }) { Image(systemName: "xmark") }
                    .buttonStyle(PlainButtonStyle())
            }
            Group {
                Text("Click / drag — deploy or erase")
                Text("Right-drag or ⌃-drag — rotate camera")
                Text("⌥-drag, middle-drag, 2-finger scroll — pan")
                Text("WASD / arrows — move · Q E — turn · R F — tilt")
                Text("Scroll wheel, pinch, Z X — zoom")
                Text("Space — start / pause · 1 2 — pick army · C — cinematic")
            }
            .font(.system(size: 10))
        }
        .foregroundColor(.white.opacity(0.85))
        .padding(10)
        .frame(width: 290)
        .background(Color.black.opacity(0.5))
        .cornerRadius(8)
    }
}
