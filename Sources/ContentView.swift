import SwiftUI
import AppKit

// MARK: - Palette

private let red = Color(red: 0.90, green: 0.27, blue: 0.22)
private let blue = Color(red: 0.25, green: 0.50, blue: 0.95)
let accent = Color(red: 1.00, green: 0.74, blue: 0.32)
let accentDeep = Color(red: 0.96, green: 0.52, blue: 0.20)
let hairline = Color.white.opacity(0.09)
let tile = Color.white.opacity(0.055)
let tileHover = Color.white.opacity(0.10)

func teamColor(_ t: Int) -> Color { t == 0 ? red : blue }

let accentGradient = LinearGradient(gradient: Gradient(colors: [accent, accentDeep]),
                                            startPoint: .topLeading, endPoint: .bottomTrailing)

func teamGradient(_ t: Int) -> LinearGradient {
    let c = teamColor(t)
    return LinearGradient(gradient: Gradient(colors: [c.opacity(1), c.opacity(0.72)]),
                          startPoint: .topLeading, endPoint: .bottomTrailing)
}

// MARK: - Frosted glass

struct Glass: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .withinWindow
        v.state = .active
        v.appearance = NSAppearance(named: .vibrantDark)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

struct GlassPanel: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        content
            .background(Glass().clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous)))
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.black.opacity(0.18)))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(hairline, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.35), radius: 18, x: 0, y: 8)
    }
}

extension View {
    func glassPanel(_ radius: CGFloat = 18) -> some View { modifier(GlassPanel(radius: radius)) }
}

/// A plain button that brightens on hover and dips slightly when pressed.
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct Hoverable<Content: View>: View {
    let content: (Bool) -> Content
    @State private var hover = false
    init(@ViewBuilder _ content: @escaping (Bool) -> Content) { self.content = content }
    var body: some View {
        content(hover).onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

// MARK: - Root

struct ContentView: View {
    @ObservedObject var state: AppState

    var body: some View {
        ZStack(alignment: .topLeading) {
            BattleViewport(state: state)
                .edgesIgnoringSafeArea(.all)
            Overlay(state: state, hud: state.hud)
                .padding(.leading, 344)
            Sidebar(state: state)
                .frame(width: 316)
                .glassPanel(20)
                .padding(.leading, 12)
                .padding(.vertical, 12)
                .padding(.top, 26)
        }
        .edgesIgnoringSafeArea(.all)
        .background(Color.black)
        .preferredColorScheme(.dark)
        .sheet(item: $state.editingUnit) { spec in
            UnitMakerView(state: state, spec: spec, isNew: state.editingIsNew)
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 12)
            teamPicker
                .padding(.horizontal, 14).padding(.bottom, 12)
            Rectangle().fill(hairline).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    section("Faction", symbol: "flag.2.crossed.fill") { factionGrid }
                    section("Units", symbol: "person.3.fill") { unitList }
                    section("Formation", symbol: "square.grid.3x3.fill") { formation }
                    section("Battlefield", symbol: "mountain.2.fill") { battlefield }
                    section("Sound", symbol: "speaker.wave.2.fill") { SoundControls() }
                }
                .padding(14)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accentGradient)
                Image(systemName: "shield.lefthalf.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.black.opacity(0.75))
            }
            .frame(width: 34, height: 34)
            .shadow(color: accentDeep.opacity(0.5), radius: 8, x: 0, y: 2)
            VStack(alignment: .leading, spacing: 1) {
                Text("Warhost")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                Text("Battle simulator")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
    }

    private var teamPicker: some View {
        HStack(spacing: 4) {
            ForEach(0..<2) { t in
                let on = state.selectedTeam == t
                Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { state.selectedTeam = t } }) {
                    HStack(spacing: 6) {
                        Circle().fill(teamColor(t)).frame(width: 8, height: 8)
                            .shadow(color: teamColor(t), radius: on ? 4 : 0)
                        Text(t == 0 ? "Red Army" : "Blue Army")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(on ? teamColor(t).opacity(0.28) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(on ? teamColor(t).opacity(0.8) : Color.clear, lineWidth: 1)
                    )
                    .foregroundColor(on ? .white : .secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SoftButtonStyle())
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.25)))
    }

    private var factionGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
            ForEach(Faction.allCases) { f in
                let on = state.selectedFaction == f
                Button(action: { withAnimation(.easeOut(duration: 0.15)) { state.select(faction: f) } }) {
                    Hoverable { hover in
                        VStack(spacing: 5) {
                            Image(systemName: f.symbol).font(.system(size: 16, weight: .semibold))
                            Text(f.name).font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(hover ? tileHover : tile)
                                if on { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(accentGradient) }
                            }
                        )
                        .foregroundColor(on ? Color.black.opacity(0.82) : .primary)
                        .shadow(color: on ? accentDeep.opacity(0.45) : .clear, radius: 8, x: 0, y: 3)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(SoftButtonStyle())
            }
        }
    }

    private var unitList: some View {
        VStack(spacing: 6) {
            ForEach(UnitCatalog.units(of: state.selectedFaction)) { u in
                UnitRow(unit: u, selected: state.selectedUnit == u.id, team: state.selectedTeam)
                    .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { state.select(unit: u) } }
                    .overlay(
                        Group {
                            if u.faction == .custom {
                                Button(action: { state.editCustom(u) }) {
                                    Image(systemName: "slider.horizontal.3").font(.system(size: 11, weight: .semibold))
                                        .padding(6).background(Circle().fill(Color.black.opacity(0.35)))
                                }
                                .buttonStyle(SoftButtonStyle())
                                .help("Edit this unit")
                                .padding(.trailing, 8).padding(.bottom, 8)
                            }
                        }, alignment: .bottomTrailing)
            }
            if state.selectedFaction == .custom {
                if UnitCatalog.units(of: .custom).isEmpty {
                    Text("Design your own soldiers: choose a body, weapon, armour and stats.")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button(action: { state.newCustomUnit() }) {
                    Label("Design a new unit", systemImage: "plus")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(accentGradient))
                        .foregroundColor(.black.opacity(0.8))
                }
                .buttonStyle(SoftButtonStyle())
            }
        }
    }

    private var formation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $state.tool) {
                Label("Place", systemImage: "plus.circle").tag(Tool.place)
                Label("Erase", systemImage: "eraser").tag(Tool.erase)
            }
            .pickerStyle(SegmentedPickerStyle())
            .labelsHidden()
            VStack(spacing: 10) {
                if state.tool == .place {
                    labeledSlider("Soldiers", value: $state.formationCount, range: 1...600, format: "%.0f")
                    labeledSlider("Columns", value: $state.formationColumns, range: 1...120, format: "%.0f")
                } else {
                    labeledSlider("Radius", value: $state.eraseRadius, range: 2...40, format: "%.0f m")
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tile))
            Text(state.tool == .place ? "Click the ground to deploy. Drag to paint more blocks." : "Click or drag to remove soldiers.")
                .font(.system(size: 10.5)).foregroundColor(.secondary)
        }
    }

    private var battlefield: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(MapStyle.allCases) { m in
                    let on = state.mapStyle == m
                    Button(action: { state.mapStyle = m }) {
                        Text(m.name)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(on ? Color.white.opacity(0.9) : tile))
                            .foregroundColor(on ? .black : .secondary)
                    }
                    .buttonStyle(SoftButtonStyle())
                }
            }
            graphics
            Menu {
                ForEach(Scenario.allCases) { s in
                    Button(s.name) { state.load(s) }
                }
            } label: {
                Label("Load a scenario", systemImage: "sparkles")
            }
            .menuStyle(BorderlessButtonMenuStyle())
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tile))
        }
    }

    private var graphics: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Graphics").font(.system(size: 11, weight: .medium))
                Spacer()
                Text(state.autoQuality ? "Auto · \(state.quality.name)" : state.quality.name)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(accent)
            }
            HStack(spacing: 4) {
                qualityPill("Auto", on: state.autoQuality) { state.setQuality(nil) }
                ForEach(GraphicsQuality.allCases) { q in
                    qualityPill(q.name, on: !state.autoQuality && state.quality == q) { state.setQuality(q) }
                }
            }
            .help("Auto lowers detail when the frame rate drops and raises it again when there's room")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tile))
    }

    private func qualityPill(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Capsule().fill(on ? accent : Color.white.opacity(0.06)))
                .foregroundColor(on ? Color.black.opacity(0.82) : .secondary)
        }
        .buttonStyle(SoftButtonStyle())
    }

    private func section<C: View>(_ title: String, symbol: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundColor(accent)
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(.secondary)
            }
            content()
        }
    }

    private func labeledSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: String) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.system(size: 11, weight: .medium))
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(accent)
            }
            Slider(value: value, in: range, step: 1)
                .accentColor(accent)
        }
    }
}

struct UnitRow: View {
    let unit: UnitType
    let selected: Bool
    let team: Int
    @State private var hover = false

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
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(teamGradient(team))
                Image(systemName: roleSymbol).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            }
            .frame(width: 34, height: 34)
            .shadow(color: teamColor(team).opacity(selected ? 0.6 : 0), radius: 6)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(unit.name).font(.system(size: 13, weight: .semibold, design: .rounded))
                    Spacer()
                    Text(unit.role.rawValue.capitalized)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                        .foregroundColor(.secondary)
                }
                Text(unit.blurb).font(.system(size: 10.5)).foregroundColor(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    stat("heart.fill", Int(unit.stats.hp), color: Color(red: 0.95, green: 0.4, blue: 0.45))
                    stat("bolt.fill", Int(unit.stats.damage), color: accent)
                    stat("shield.lefthalf.fill", Int(unit.stats.armor * 100), suffix: "%", color: Color(red: 0.6, green: 0.75, blue: 0.95))
                    if unit.stats.projectile != nil { stat("scope", Int(unit.stats.range), suffix: "m", color: Color(red: 0.6, green: 0.9, blue: 0.6)) }
                    stat("hare.fill", Int(unit.stats.speed.rounded()), color: Color.white.opacity(0.6))
                }
                .padding(.top, 2)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(selected ? accent.opacity(0.14) : (hover ? tileHover : tile))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(selected ? accent.opacity(0.85) : Color.clear, lineWidth: 1.2)
        )
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }

    private func stat(_ symbol: String, _ v: Int, suffix: String = "", color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 8.5, weight: .bold)).foregroundColor(color)
            Text("\(v)\(suffix)").font(.system(size: 10.5, weight: .medium, design: .rounded)).fixedSize()
                .foregroundColor(Color.white.opacity(0.75))
        }
    }
}

// MARK: - Overlay on the 3D view

struct Overlay: View {
    @ObservedObject var state: AppState
    @ObservedObject var hud: HudModel

    var body: some View {
        ZStack {
            VStack(spacing: 10) {
                scoreBar
                if !state.started {
                    HStack(spacing: 8) {
                        Circle().fill(accent).frame(width: 7, height: 7)
                        Text("Deployment").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundColor(accent)
                        Text("Place your armies, then press Space or Start")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .glassPanel(14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                Spacer()
                VStack(alignment: .leading, spacing: 10) {
                    if state.showHelp { help }
                    ZStack {
                        transport
                        HStack {
                            Button(action: { withAnimation(.easeOut(duration: 0.18)) { state.showHelp.toggle() } }) {
                                Image(systemName: "keyboard")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(state.showHelp ? accent : .white)
                                    .frame(width: 36, height: 36)
                                    .glassPanel(12)
                            }
                            .buttonStyle(SoftButtonStyle())
                            .help(state.showHelp ? "Hide controls" : "Show controls")
                            Spacer()
                            Button(action: { withAnimation(.easeOut(duration: 0.18)) { state.showRoster.toggle() } }) {
                                Image(systemName: "chart.bar.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(state.showRoster ? accent : .white)
                                    .frame(width: 36, height: 36)
                                    .glassPanel(12)
                            }
                            .buttonStyle(SoftButtonStyle())
                            .help(state.showRoster ? "Hide troop chart" : "Show troop chart")
                            HStack(spacing: 10) {
                                Label("\(hud.fps)", systemImage: "speedometer")
                                Label("\(hud.redAlive + hud.blueAlive)", systemImage: "person.3.fill")
                            }
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .glassPanel(12)
                            .help("Frames per second · soldiers alive")
                        }
                    }
                }
            }
            .padding(.top, 14).padding(.trailing, 14).padding(.bottom, 14)
            .animation(.easeOut(duration: 0.2), value: state.started)

            if state.showRoster && !hud.roster.isEmpty {
                VStack {
                    HStack {
                        Spacer()
                        RosterPanel(hud: hud, onClose: { withAnimation(.easeOut(duration: 0.18)) { state.showRoster = false } })
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, state.started ? 84 : 120)
                .padding(.trailing, 14)
                .padding(.bottom, 70)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            if let w = state.winner, !state.replaying {
                victory(w)
            }

            if let shot = state.lastScreenshot {
                VStack {
                    Spacer()
                    ScreenshotToast(state: state, url: shot)
                        .padding(.bottom, 74)
                }
                .frame(maxWidth: .infinity)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if let err = state.rendererError {
                Text(err).padding().glassPanel(12).foregroundColor(red)
            }
        }
    }

    // Floating playback controls (or the replay scrubber while a replay is showing)
    private var transport: some View {
        Group {
            if state.replaying { ReplayBar(state: state) } else { liveTransport }
        }
    }

    private var liveTransport: some View {
        HStack(spacing: 10) {
            Button(action: { state.toggleRun() }) {
                HStack(spacing: 7) {
                    Image(systemName: state.running ? "pause.fill" : "play.fill")
                    Text(state.running ? "Pause" : (state.started ? "Resume" : "Start Battle"))
                }
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(.black.opacity(0.85))
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(
                    Capsule().fill(state.running
                        ? LinearGradient(gradient: Gradient(colors: [Color.white, Color(white: 0.82)]), startPoint: .top, endPoint: .bottom)
                        : accentGradient)
                )
                .shadow(color: (state.running ? Color.white : accentDeep).opacity(0.4), radius: 10, x: 0, y: 3)
            }
            .buttonStyle(SoftButtonStyle())
            .help("Start or pause (Space)")

            iconButton("arrow.counterclockwise", help: "Return every soldier to the deployment you set up") { state.reset() }
            iconButton("trash", help: "Remove every soldier") { state.clear() }
            if state.started {
                iconButton("clock.arrow.circlepath", help: "Watch a replay of this battle so far") { state.startReplay() }
            }
            iconButton("camera.fill", help: "Save a screenshot of the battlefield to Pictures › Warhost") { state.takeScreenshot() }

            Rectangle().fill(hairline).frame(width: 1, height: 24)

            HStack(spacing: 2) {
                ForEach([0.25, 0.5, 1.0, 2.0, 4.0], id: \.self) { s in
                    let on = state.speed == s
                    Button(action: { withAnimation(.easeOut(duration: 0.12)) { state.speed = s } }) {
                        Text(speedLabel(s))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .frame(width: 32, height: 26)
                            .background(Capsule().fill(on ? Color.white.opacity(0.18) : Color.clear))
                            .foregroundColor(on ? .white : .secondary)
                    }
                    .buttonStyle(SoftButtonStyle())
                }
            }
            .help("Simulation speed")
        }
        .padding(6)
        .padding(.trailing, 4)
        .background(Glass().clipShape(Capsule()))
        .background(Capsule().fill(Color.black.opacity(0.2)))
        .overlay(Capsule().stroke(hairline, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.35), radius: 18, x: 0, y: 8)
    }

    private func speedLabel(_ s: Double) -> String {
        switch s { case 0.25: return "¼×"; case 0.5: return "½×"; default: return "\(Int(s))×" }
    }

    private func iconButton(_ symbol: String, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Hoverable { hover in
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(hover ? tileHover : tile))
                    .contentShape(Circle())
            }
        }
        .buttonStyle(SoftButtonStyle())
        .help(help)
    }

    private var scoreBar: some View {
        let total = max(hud.redAlive + hud.blueAlive, 1)
        let frac = CGFloat(hud.redAlive) / CGFloat(total)
        return HStack(spacing: 14) {
            teamLabel(0, alive: hud.redAlive, start: hud.redStart, kills: hud.redKills)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(teamGradient(1))
                    Capsule().fill(teamGradient(0))
                        .frame(width: max(8, g.size.width * frac))
                    Rectangle().fill(Color.white)
                        .frame(width: 2, height: 14)
                        .offset(x: max(8, g.size.width * frac) - 1)
                        .shadow(color: .white, radius: 3)
                }
                .frame(height: 8)
                .frame(maxHeight: .infinity)
                .animation(.easeOut(duration: 0.25), value: frac)
            }
            .frame(height: 20)
            teamLabel(1, alive: hud.blueAlive, start: hud.blueStart, kills: hud.blueKills)
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .glassPanel(20)
        .frame(maxWidth: 620)
    }

    private func teamLabel(_ t: Int, alive: Int, start: Int, kills: Int) -> some View {
        VStack(alignment: t == 0 ? .leading : .trailing, spacing: 0) {
            Text("\(alive)")
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundColor(teamColor(t))
            Text(state.started ? "of \(start) · \(kills) kills" : (t == 0 ? "Red Army" : "Blue Army"))
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.6))
        }
        .frame(width: 104, alignment: t == 0 ? .leading : .trailing)
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Controls").font(.system(size: 12, weight: .bold, design: .rounded))
                Spacer()
                Button(action: { withAnimation { state.showHelp = false } }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(tile))
                }
                .buttonStyle(SoftButtonStyle())
            }
            Group {
                helpRow("Click / drag", "Deploy or erase")
                helpRow("Right-drag", "Rotate camera")
                helpRow("⌥-drag · 2 fingers", "Pan")
                helpRow("W A S D", "Move")
                helpRow("Q E · R F", "Turn · tilt")
                helpRow("Scroll · pinch", "Zoom")
                helpRow("Space", "Start / pause")
                helpRow("1 · 2", "Pick army")
                helpRow("C", "Cinematic camera")
            }
        }
        .foregroundColor(.white.opacity(0.9))
        .padding(14)
        .frame(width: 250)
        .glassPanel(16)
        .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .bottomLeading)))
    }

    private func helpRow(_ key: String, _ what: String) -> some View {
        HStack {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.1)))
            Spacer()
            Text(what).font(.system(size: 10.5)).foregroundColor(.secondary)
        }
    }

    private func victory(_ w: Int) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "crown.fill")
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(accent)
                .shadow(color: accent.opacity(0.6), radius: 10)
            Text(w == 0 ? "Red Army wins" : "Blue Army wins")
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
            HStack(spacing: 18) {
                Label("\(w == 0 ? hud.redAlive : hud.blueAlive) survivors", systemImage: "person.3.fill")
                Label("\(w == 0 ? hud.redKills : hud.blueKills) kills", systemImage: "bolt.fill")
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundColor(.white.opacity(0.8))
            HStack(spacing: 10) {
                Button(action: { state.winner = -1; state.startReplay() }) {
                    Label("Watch replay", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.black.opacity(0.85))
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Capsule().fill(accentGradient))
                }
                .buttonStyle(SoftButtonStyle())
                Button(action: { state.reset() }) {
                    Label("Fight again", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.black.opacity(0.85))
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Capsule().fill(accentGradient))
                }
                .buttonStyle(SoftButtonStyle())
                Button(action: { state.winner = -1 }) {
                    Text("Keep watching")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(SoftButtonStyle())
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 36).padding(.vertical, 28)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(gradient: Gradient(colors: [teamColor(w).opacity(0.45), Color.clear]), startPoint: .top, endPoint: .bottom))
        )
        .glassPanel(26)
        .opacity(w < 0 ? 0 : 1)
        .allowsHitTesting(w >= 0)
    }
}

// MARK: - Troop chart

/// Two-sided bar chart: red survivors grow to the left, blue to the right.
/// The faint bar behind each shows how many that army started with.
struct RosterPanel: View {
    @ObservedObject var hud: HudModel
    let onClose: () -> Void

    var body: some View {
        let peak = max(1, hud.roster.map { max($0.start[0], $0.start[1]) }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.fill").font(.system(size: 10, weight: .semibold)).foregroundColor(accent)
                Text("Troops remaining").font(.system(size: 12, weight: .bold, design: .rounded))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(tile))
                }
                .buttonStyle(SoftButtonStyle())
            }
            HStack {
                legend(0); Spacer(); legend(1)
            }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 9) {
                    ForEach(hud.roster) { r in
                        RosterRow(entry: r, peak: peak)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .frame(width: 262)
        .fixedSize(horizontal: false, vertical: true)
        .glassPanel(18)
    }

    private func legend(_ t: Int) -> some View {
        HStack(spacing: 5) {
            if t == 1 { Spacer(minLength: 0) }
            Circle().fill(teamColor(t)).frame(width: 7, height: 7)
            Text(t == 0 ? "Red" : "Blue")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(.secondary)
        }
    }
}

private struct RosterRow: View {
    let entry: RosterEntry
    let peak: Int

    var body: some View {
        let unit = UnitCatalog.all[entry.id]
        return VStack(spacing: 4) {
            HStack(spacing: 5) {
                Text("\(entry.alive[0])")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(entry.start[0] > 0 ? red : .secondary)
                    .frame(width: 40, alignment: .leading)
                Spacer(minLength: 0)
                Text(unit.name)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(entry.alive[1])")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(entry.start[1] > 0 ? blue : .secondary)
                    .frame(width: 40, alignment: .trailing)
            }
            GeometryReader { g in
                let half = (g.size.width - 2) / 2
                HStack(spacing: 2) {
                    bar(team: 0, width: half)
                    bar(team: 1, width: half)
                }
            }
            .frame(height: 7)
        }
        .animation(.easeOut(duration: 0.25), value: entry)
        .help(rowHelp(unit.name))
    }

    private func bar(team t: Int, width: CGFloat) -> some View {
        let startW = width * CGFloat(entry.start[t]) / CGFloat(peak)
        let aliveW = width * CGFloat(entry.alive[t]) / CGFloat(peak)
        return ZStack(alignment: t == 0 ? .trailing : .leading) {
            Capsule().fill(Color.white.opacity(0.04))
            Capsule().fill(teamColor(t).opacity(0.22)).frame(width: startW)
            Capsule().fill(teamGradient(t)).frame(width: aliveW)
                .shadow(color: teamColor(t).opacity(0.5), radius: 3)
        }
        .frame(width: width)
    }

    private func rowHelp(_ name: String) -> String {
        "\(name): Red \(entry.alive[0]) of \(entry.start[0]) · Blue \(entry.alive[1]) of \(entry.start[1])"
    }
}
