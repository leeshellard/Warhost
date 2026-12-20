import SwiftUI

/// The custom unit maker: pick a body, weapon, armour and stats.
struct UnitMakerView: View {
    @ObservedObject var state: AppState
    @State var spec: CustomUnitSpec
    let isNew: Bool

    private var ranged: Bool { CustomOptions.isRanged(spec.weapon) }
    private var preview: UnitType { spec.makeType(id: 0) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(hairline).frame(height: 1)
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 16) {
                    group("Look", symbol: "paintbrush.fill") { lookSection }
                    group("Size and numbers", symbol: "arrow.up.left.and.arrow.down.right") { sizeSection }
                }
                .frame(width: 300)
                VStack(alignment: .leading, spacing: 16) {
                    group("Battle stats", symbol: "bolt.fill") { statsSection }
                    summary
                }
                .frame(width: 300)
            }
            .padding(18)
            Rectangle().fill(hairline).frame(height: 1)
            footer
        }
        .frame(width: 660)
        .background(Color(red: 0.11, green: 0.115, blue: 0.13))
        .preferredColorScheme(.dark)
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accentGradient)
                Image(systemName: "hammer.fill").font(.system(size: 16, weight: .bold)).foregroundColor(.black.opacity(0.75))
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(isNew ? "Design a unit" : "Edit unit").font(.system(size: 17, weight: .bold, design: .rounded))
                Text("Your soldiers appear under My Units, ready to deploy.").font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer()
            TextField("Unit name", text: $spec.name)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .frame(width: 210)
        }
        .padding(18)
    }

    private var lookSection: some View {
        VStack(spacing: 10) {
            menu("Body", selection: $spec.body, options: CustomOptions.bodies.map { $0.name })
            menu("Weapon", selection: $spec.weapon, options: CustomOptions.weapons.map { $0.0 })
            menu("Headgear", selection: $spec.head, options: CustomOptions.heads.map { $0.0 })
            menu("Shield", selection: $spec.shield, options: CustomOptions.shields.map { $0.0 })
            HStack {
                colorWell("Armour", $spec.armorColor)
                Spacer()
                colorWell(spec.body == "Soldier" || spec.body.hasSuffix("rider") ? "Skin" : "Hide", $spec.skinColor)
            }
            HStack {
                Toggle("Heavy armour", isOn: $spec.heavyArmour)
                Spacer()
                Toggle("Cape", isOn: $spec.cape)
            }
            .font(.system(size: 11.5, weight: .medium))
        }
    }

    private var sizeSection: some View {
        VStack(spacing: 10) {
            slider("Size", value: $spec.size, range: 0.6...4, step: 0.1, format: "%.1f×")
            slider("Default squad", value: Binding(get: { Float(spec.count) }, set: { spec.count = Int($0) }), range: 1...400, step: 1, format: "%.0f")
            Text(spec.size >= 2 ? "Giants smash through crowds and knock soldiers flying." : "Bigger units are heavier and harder to push around.")
                .font(.system(size: 10.5)).foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var statsSection: some View {
        VStack(spacing: 10) {
            slider("Health", value: $spec.hp, range: 20...5000, step: 10, format: "%.0f")
            slider("Damage", value: $spec.damage, range: 1...200, step: 1, format: "%.0f")
            slider("Armour", value: Binding(get: { spec.armour * 100 }, set: { spec.armour = $0 / 100 }), range: 0...80, step: 1, format: "%.0f%%")
            slider("Speed", value: $spec.speed, range: 1...14, step: 0.1, format: "%.1f m/s")
            slider("Attacks per second", value: $spec.attacksPerSecond, range: 0.1...5, step: 0.1, format: "%.1f")
            if ranged {
                slider("Range", value: $spec.range, range: 10...160, step: 1, format: "%.0f m")
            }
        }
    }

    private var summary: some View {
        let t = preview
        let dps = t.stats.damage / t.stats.cooldown
        let toughness = t.stats.hp / max(0.2, 1 - t.stats.armor)
        let power = Int((dps * toughness).squareRoot())
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t.role.rawValue).font(.system(size: 10, weight: .bold, design: .rounded))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(accent.opacity(0.22)))
                    .foregroundColor(accent)
                Spacer()
                Text("Power \(power)").font(.system(size: 12, weight: .bold, design: .rounded))
            }
            Text(t.blurb).font(.system(size: 11)).foregroundColor(.secondary)
            HStack(spacing: 14) {
                metric("Damage / s", String(format: "%.0f", dps))
                metric("Effective HP", String(format: "%.0f", toughness))
                if t.stats.splash > 0 { metric("Splash", String(format: "%.1f m", t.stats.splash)) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tile))
    }

    private var footer: some View {
        HStack {
            if !isNew {
                Button(action: { state.deleteCustom(spec) }) {
                    Label("Delete", systemImage: "trash").foregroundColor(Color(red: 1, green: 0.45, blue: 0.4))
                }
                .buttonStyle(SoftButtonStyle())
            }
            Spacer()
            Button("Cancel") { state.editingUnit = nil }
                .keyboardShortcut(.cancelAction)
            Button(action: { state.saveCustom(spec) }) {
                Text(isNew ? "Create unit" : "Save changes").font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Capsule().fill(accentGradient))
                    .foregroundColor(.black.opacity(0.8))
            }
            .buttonStyle(SoftButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    // MARK: Helpers

    private func group<C: View>(_ title: String, symbol: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(.secondary)
            content()
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tile))
        }
    }

    private func menu(_ title: String, selection: Binding<String>, options: [String]) -> some View {
        HStack {
            Text(title).font(.system(size: 11.5, weight: .medium))
            Spacer()
            Picker("", selection: selection) {
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 160)
        }
    }

    private func slider(_ title: String, value: Binding<Float>, range: ClosedRange<Float>, step: Float, format: String) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title).font(.system(size: 11, weight: .medium))
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(accent)
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Float($0) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step))
                .accentColor(accent)
        }
    }

    private func colorWell(_ title: String, _ rgb: Binding<[Float]>) -> some View {
        let binding = Binding<Color>(
            get: { let c = rgb.wrappedValue; return Color(.sRGB, red: Double(c[0]), green: Double(c[1]), blue: Double(c[2]), opacity: 1) },
            set: { col in
                if let ns = NSColor(col).usingColorSpace(.sRGB) {
                    rgb.wrappedValue = [Float(ns.redComponent), Float(ns.greenComponent), Float(ns.blueComponent)]
                }
            })
        return ColorPicker(title, selection: binding, supportsOpacity: false)
            .font(.system(size: 11.5, weight: .medium))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 13, weight: .bold, design: .rounded))
            Text(title).font(.system(size: 9.5)).foregroundColor(.secondary)
        }
    }
}

/// Mute and volume sliders for effects and music.
struct SoundControls: View {
    @State private var muted = SoundEngine.shared.muted
    @State private var sfx = Double(SoundEngine.shared.effectsVolume)
    @State private var music = Double(SoundEngine.shared.musicVolume)

    var body: some View {
        VStack(spacing: 10) {
            Toggle(isOn: Binding(get: { !muted }, set: { muted = !$0; SoundEngine.shared.muted = muted })) {
                Text("Sound on").font(.system(size: 11.5, weight: .medium))
            }
            .toggleStyle(SwitchToggleStyle(tint: accent))
            row("Effects", symbol: "burst.fill", value: Binding(get: { sfx }, set: { sfx = $0; SoundEngine.shared.effectsVolume = Float($0) }))
            row("Music", symbol: "music.note", value: Binding(get: { music }, set: { music = $0; SoundEngine.shared.musicVolume = Float($0) }))
        }
        .disabled(false)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tile))
    }

    private func row(_ title: String, symbol: String, value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundColor(.secondary).frame(width: 16)
            Text(title).font(.system(size: 11, weight: .medium)).frame(width: 46, alignment: .leading)
            Slider(value: value, in: 0...1).accentColor(accent)
        }
        .opacity(muted ? 0.4 : 1)
    }
}

/// Scrubber shown in place of the playback controls while watching a replay.
struct ReplayBar: View {
    @ObservedObject var state: AppState
    @State private var time: Double = 0
    @State private var playing = true
    @State private var scrubbing = false
    private let tick = Timer.publish(every: 1.0 / 15, on: .main, in: .common).autoconnect()

    private var game: Game { state.game }

    var body: some View {
        let duration = Double(max(game.recorder.duration, 0.1))
        return HStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 7, height: 7)
                Text("REPLAY").font(.system(size: 10.5, weight: .heavy, design: .rounded)).foregroundColor(.secondary)
            }
            Button(action: {
                if !game.replayPlaying && game.replayTime >= game.recorder.duration - 0.01 { game.replayTime = 0 }
                game.replayPlaying.toggle(); playing = game.replayPlaying
            }) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.black.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(accentGradient))
            }
            .buttonStyle(SoftButtonStyle())
            Text(clock(time)).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).frame(width: 44)
            Slider(value: Binding(get: { time }, set: { v in
                time = v; game.replayTime = Float(v)
            }), in: 0...duration, onEditingChanged: { editing in
                scrubbing = editing
                if editing { game.replayPlaying = false; playing = false }
            })
            .accentColor(accent)
            .frame(width: 300)
            Text(clock(duration)).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundColor(.secondary).frame(width: 44)
            HStack(spacing: 2) {
                ForEach([0.25, 0.5, 1.0, 2.0, 4.0], id: \.self) { s in
                    let on = Double(game.replaySpeed) == s
                    Button(action: { game.replaySpeed = Float(s); state.objectWillChange.send() }) {
                        Text(s == 0.25 ? "¼×" : (s == 0.5 ? "½×" : "\(Int(s))×"))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .frame(width: 30, height: 26)
                            .background(Capsule().fill(on ? Color.white.opacity(0.18) : Color.clear))
                            .foregroundColor(on ? .white : .secondary)
                    }
                    .buttonStyle(SoftButtonStyle())
                }
            }
            Button(action: { state.stopReplay() }) {
                Label("Back to battle", systemImage: "xmark")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(SoftButtonStyle())
        }
        .padding(6)
        .padding(.horizontal, 6)
        .background(Glass().clipShape(Capsule()))
        .background(Capsule().fill(Color.black.opacity(0.2)))
        .overlay(Capsule().stroke(hairline, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.35), radius: 18, x: 0, y: 8)
        .onReceive(tick) { _ in
            if !scrubbing { time = Double(game.replayTime) }
            playing = game.replayPlaying
        }
    }

    private func clock(_ t: Double) -> String {
        let s = Int(t.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// "Screenshot saved" note with buttons to show or share the picture.
struct ScreenshotToast: View {
    @ObservedObject var state: AppState
    let url: URL

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "camera.fill").foregroundColor(accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Screenshot saved").font(.system(size: 12.5, weight: .bold, design: .rounded))
                Text("Pictures › Warhost · also copied to the clipboard").font(.system(size: 10.5)).foregroundColor(.secondary)
            }
            Button("Show") { state.revealScreenshot() }.buttonStyle(SoftButtonStyle())
                .padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(Color.white.opacity(0.12)))
            Button(action: { state.shareScreenshot() }) {
                Label("Share…", systemImage: "square.and.arrow.up").font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(.black.opacity(0.85))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(accentGradient))
            }
            .buttonStyle(SoftButtonStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Glass().clipShape(Capsule()))
        .overlay(Capsule().stroke(hairline, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.35), radius: 14, x: 0, y: 6)
    }
}
