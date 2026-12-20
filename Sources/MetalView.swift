import QuartzCore
import SwiftUI
import MetalKit

final class BattleMTKView: MTKView {
    weak var state: AppState?
    var renderer: Renderer?
    private enum DragMode { case none, place, orbit, pan }
    private var dragMode: DragMode = .none
    private var tracking: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    private var game: Game? { state?.game }
    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func mouseMoved(with event: NSEvent) {
        game?.hoverPoint = game?.pick(viewPoint: point(event))
    }

    override func mouseExited(with event: NSEvent) {
        game?.hoverPoint = nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.modifierFlags.contains(.control) {
            dragMode = .orbit
        } else if event.modifierFlags.contains(.option) {
            dragMode = .pan
        } else {
            dragMode = .place
            game?.mouseDown(at: point(event))
        }
        state?.mouseInsideIsOrbiting = dragMode != .place
    }

    override func mouseDragged(with event: NSEvent) {
        switch dragMode {
        case .orbit: game?.orbit(dx: Float(event.deltaX), dy: Float(event.deltaY))
        case .pan: game?.pan(dx: Float(event.deltaX), dy: Float(event.deltaY))
        case .place: game?.mouseDragged(to: point(event))
        case .none: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragMode = .none
        state?.mouseInsideIsOrbiting = false
        game?.mouseUp()
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        state?.mouseInsideIsOrbiting = true
    }
    override func rightMouseDragged(with event: NSEvent) {
        game?.orbit(dx: Float(event.deltaX), dy: Float(event.deltaY))
    }
    override func rightMouseUp(with event: NSEvent) { state?.mouseInsideIsOrbiting = false }

    override func otherMouseDragged(with event: NSEvent) {
        game?.pan(dx: Float(event.deltaX), dy: Float(event.deltaY))
    }

    override func scrollWheel(with event: NSEvent) {
        guard let g = game else { return }
        if event.hasPreciseScrollingDeltas {
            // trackpad: two-finger scroll pans, hold ⌘ to zoom instead
            if event.modifierFlags.contains(.command) {
                g.zoom(Float(event.scrollingDeltaY) * 0.01)
            } else {
                g.pan(dx: Float(event.scrollingDeltaX), dy: Float(event.scrollingDeltaY))
            }
        } else {
            g.zoom(Float(event.scrollingDeltaY) * 0.12)
        }
    }

    override func magnify(with event: NSEvent) {
        game?.zoom(Float(event.magnification) * 2.0)
    }

    override func rotate(with event: NSEvent) {
        game?.orbit(dx: Float(event.rotation) * 4, dy: 0)
    }

    override func keyDown(with event: NSEvent) {
        guard let g = game else { return }
        switch event.keyCode {
        case 49: if !event.isARepeat { state?.toggleRun() }        // space
        case 8: if !event.isARepeat { g.toggleCinematic() }         // C
        case 6: g.zoom(0.08)                                        // Z
        case 7: g.zoom(-0.08)                                       // X
        case 17: if !event.isARepeat { state?.tool = .place }       // T
        case 51, 117: if !event.isARepeat { state?.tool = .erase }  // delete
        case 18, 19:                                                // 1 / 2 choose team
            state?.selectedTeam = event.keyCode == 18 ? 0 : 1
        default: g.keys.insert(event.keyCode)
        }
    }

    override func keyUp(with event: NSEvent) {
        game?.keys.remove(event.keyCode)
    }

    override func resignFirstResponder() -> Bool {
        game?.keys.removeAll()
        return super.resignFirstResponder()
    }
}

struct BattleViewport: NSViewRepresentable {
    let state: AppState

    func makeNSView(context: Context) -> BattleMTKView {
        let v = BattleMTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.state = state
        if let r = Renderer(view: v, game: state.game) {
            v.renderer = r
            state.renderer = r
            v.delegate = r
        } else {
            DispatchQueue.main.async { state.rendererError = "Could not start the Metal renderer." }
        }
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        if ProcessInfo.processInfo.environment["WARHOST_BENCH"] != nil {
            // Benchmark: draw on a timer, unsynced, so it runs even when the window is covered.
            v.isPaused = true
            v.enableSetNeedsDisplay = false
            (v.layer as? CAMetalLayer)?.displaySyncEnabled = false
            Timer.scheduledTimer(withTimeInterval: 0.001, repeats: true) { _ in v.draw() }
        }
        return v
    }

    func updateNSView(_ nsView: BattleMTKView, context: Context) {}
}
