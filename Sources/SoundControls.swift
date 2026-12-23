import SwiftUI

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
