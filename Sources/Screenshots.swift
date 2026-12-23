import AppKit
import SwiftUI

enum Screenshots {
    static var folder: URL {
        let pics = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory())
        return pics.appendingPathComponent("Warhost", isDirectory: true)
    }

    /// Writes a PNG to Pictures/Warhost and copies it to the clipboard.
    static func save(bgra: Data, width: Int, height: Int) -> URL? {
        guard let provider = CGDataProvider(data: bgra as CFData),
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let img = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: cs,
                                bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let rep = NSBitmapImageRep(cgImage: img)
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let url = folder.appendingPathComponent("Warhost \(f.string(from: Date())).png")
        do { try png.write(to: url) } catch { return nil }
        DispatchQueue.main.async {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([NSImage(data: png) ?? NSImage()])
        }
        return url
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
