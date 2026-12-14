import AppKit
import Foundation

/// A picture of a test copy's window, drawn offscreen so it works with the screen locked or the window behind others:
/// FINANCES_SNAPSHOT=<path.png> with FINANCES_DATA, and FINANCES_SNAPSHOT_QUIT=1 to quit once it's written.
/// FINANCES_SNAPSHOT_SIZE=1080x1600 draws it at that size in points instead of the default.
@MainActor
enum Snapshot {
    /// How long the screen gets to draw, charts and all, once its window is up.
    static let settleSeconds: TimeInterval = 2
    /// How often the window is looked for until it's up.
    static let pollSeconds: TimeInterval = 0.25
    /// How long the window is looked for before giving up.
    static let giveUpSeconds: TimeInterval = 30
    /// Pixels per point in the picture, as on a Retina screen.
    static let scale = 2

    /// Starts waiting for the window when a test copy was asked for a picture; does nothing otherwise.
    static func startIfAsked(environment env: [String: String] = ProcessInfo.processInfo.environment) {
        guard Store.testFile != nil, let path = env["FINANCES_SNAPSHOT"], !path.isEmpty else { return }
        let quit = env["FINANCES_SNAPSHOT_QUIT"] == "1"
        let size = env["FINANCES_SNAPSHOT_SIZE"].flatMap(size(from:)) ?? FinancyApp.defaultWindowSize
        waitForWindow(URL(fileURLWithPath: path), size: size, quit: quit, waited: 0)
    }

    /// "1080x1600" as a size in points; nil when it isn't two positive whole numbers.
    static func size(from text: String) -> CGSize? {
        let parts = text.lowercased().split(separator: "x").compactMap { Int($0) }
        guard parts.count == 2, parts.allSatisfy({ $0 > 0 }) else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }

    private static func waitForWindow(_ url: URL, size: CGSize, quit: Bool, waited: TimeInterval) {
        let main = NSApp.windows.first { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) }
        if let window = main, let view = window.contentView {
            // At the default size (or the one asked for), every time; the size isn't kept, so the app's own window opens as it did.
            window.setFrameAutosaveName("")
            window.setContentSize(size)
            // Keys typed into the copy (FINANCES_KEYS) are all in first.
            DispatchQueue.main.asyncAfter(deadline: .now() + settleSeconds + TestKeys.seconds) { finish(view, to: url, quit: quit) }
        } else if waited < giveUpSeconds {
            DispatchQueue.main.asyncAfter(deadline: .now() + pollSeconds) {
                waitForWindow(url, size: size, quit: quit, waited: waited + pollSeconds)
            }
        } else {
            FileHandle.standardError.write(Data("Snapshot: no window after \(Int(giveUpSeconds)) s\n".utf8))
            if quit { NSApp.terminate(nil) }
        }
    }

    private static func finish(_ view: NSView, to url: URL, quit: Bool) {
        do { try write(view, to: url) } catch {
            FileHandle.standardError.write(Data("Snapshot: \(error.localizedDescription)\n".utf8))
        }
        if quit { NSApp.terminate(nil) }
    }

    /// Draws the view at its own size and `scale`, and writes it as a PNG.
    static func write(_ view: NSView, to url: URL) throws {
        let bounds = view.bounds
        view.layoutSubtreeIfNeeded()
        // The view's own rep is at the window's scale; a locked or other screen may not be Retina, so 2x is made here.
        var rep = view.bitmapImageRepForCachingDisplay(in: bounds)
        if rep?.pixelsWide != Int(bounds.width) * scale {
            rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * scale, pixelsHigh: Int(bounds.height) * scale,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            rep?.size = bounds.size
        }
        guard let rep else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url, options: .atomic)
    }
}
