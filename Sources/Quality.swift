import Foundation

/// Graphics quality presets. Each one trades picture quality for speed.
enum GraphicsQuality: Int, CaseIterable, Identifiable {
    case low, medium, high, ultra
    var id: Int { rawValue }

    var name: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .ultra: return "Ultra"
        }
    }

    /// Fraction of the screen's resolution the 3D scene is drawn at (then smoothly upscaled).
    var renderScale: Double {
        switch self {
        case .low: return 0.55
        case .medium: return 0.7
        case .high: return 0.85
        case .ultra: return 1.0
        }
    }

    /// Anti-aliasing samples per pixel.
    var msaa: Int {
        switch self {
        case .low, .medium: return 2
        case .high, .ultra: return 4
        }
    }

    /// Soft-shadow samples per pixel.
    var shadowTaps: Int {
        switch self {
        case .low: return 4
        case .medium: return 6
        case .high: return 8
        case .ultra: return 12
        }
    }

    var shadowMapSize: Int {
        switch self {
        case .low, .medium: return 2048
        case .high, .ultra: return 4096
        }
    }

    /// Grass blades are drawn on an n × n grid around the camera.
    var grassGrid: Int {
        switch self {
        case .low: return 150
        case .medium: return 230
        case .high: return 290
        case .ultra: return 340
        }
    }

    /// Soldiers farther than this (in metres) use the simpler model.
    var lodDistance: Float {
        switch self {
        case .low: return 30
        case .medium: return 50
        case .high: return 75
        case .ultra: return 120
        }
    }

    /// Light-shaft samples per pixel (0 = off).
    var shaftSamples: Int {
        switch self {
        case .low: return 0
        case .medium: return 20
        case .high: return 32
        case .ultra: return 48
        }
    }

    /// How much ambient dust and smoke gets emitted.
    var effectScale: Float {
        switch self {
        case .low: return 0.4
        case .medium: return 0.7
        case .high: return 1.0
        case .ultra: return 1.3
        }
    }
}
