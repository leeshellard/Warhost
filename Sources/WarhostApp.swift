import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct WarhostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView(state: state)
                .frame(minWidth: 1100, minHeight: 700)
        }
        .windowStyle(HiddenTitleBarWindowStyle())
        .commands {
            CommandMenu("Battle") {
                Button(state.running ? "Pause" : "Start") { state.toggleRun() }
                    .keyboardShortcut(.return, modifiers: .command)
                Button("Reset to Deployment") { state.reset() }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Clear Field") { state.clear() }
                    .keyboardShortcut(.delete, modifiers: .command)
                Divider()
                Button(state.replaying ? "Back to Battle" : "Watch Replay") { state.replaying ? state.stopReplay() : state.startReplay() }
                    .keyboardShortcut("y", modifiers: .command)
                Button("Save Screenshot") { state.takeScreenshot() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Design a New Unit…") { state.newCustomUnit() }
                    .keyboardShortcut("u", modifiers: .command)
                Divider()
                ForEach(Scenario.allCases) { s in
                    Button(s.name) { state.load(s) }
                }
            }
        }
    }
}
