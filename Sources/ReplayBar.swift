import SwiftUI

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
            .frame(minWidth: 70, maxWidth: 300)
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
                    .fixedSize()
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
