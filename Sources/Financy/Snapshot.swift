import AppKit
import Foundation

/// A picture of a test copy's window, drawn offscreen so it works with the screen locked or the window behind others:
/// FINANCES_SNAPSHOT=<path.png> with FINANCES_DATA, and FINANCES_SNAPSHOT_QUIT=1 to quit once it's written.
/// FINANCES_SNAPSHOT_SIZE=1080x1600 draws it at that size in points instead of the default, and
/// FINANCES_SNAPSHOT_SCROLL=800 scrolls the screen that far down first, for what's below the window, and
/// FINANCES_SNAPSHOT_SIDEBAR=320 holds the sidebar at that width, and FINANCES_SNAPSHOT_SHEET=1 draws the open sheet.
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
        guard Store.isTestCopy, let path = env["FINANCES_SNAPSHOT"], !path.isEmpty else { return }
        let quit = env["FINANCES_SNAPSHOT_QUIT"] == "1"
        let size = env["FINANCES_SNAPSHOT_SIZE"].flatMap(size(from:)) ?? FinancyApp.defaultWindowSize
        scroll = env["FINANCES_SNAPSHOT_SCROLL"].flatMap(Double.init).map { CGFloat($0) }
        sheet = env["FINANCES_SNAPSHOT_SHEET"] == "1"
        waitForWindow(URL(fileURLWithPath: path), size: size, quit: quit, waited: 0)
    }

    /// How far down to scroll the screen before drawing it, in points.
    private static var scroll: CGFloat?
    /// Draws the sheet open over the window instead of the window, when there is one: FINANCES_SNAPSHOT_SHEET=1.
    private static var sheet = false

    /// The sidebar's narrowest, usual and widest width in points; people drag it between the two ends.
    static let sidebarWidths: (min: CGFloat, ideal: CGFloat, max: CGFloat) = (230, 250, 320)
    /// A test copy's sidebar held at one width (FINANCES_SNAPSHOT_SIDEBAR=320, kept within the range above),
    /// so a picture can show the screen as narrow as a dragged-out sidebar leaves it.
    static let sidebarWidth: CGFloat? = {
        guard Store.isTestCopy, let w = ProcessInfo.processInfo.environment["FINANCES_SNAPSHOT_SIDEBAR"].flatMap(Double.init)
        else { return nil }
        return min(max(CGFloat(w), sidebarWidths.min), sidebarWidths.max)
    }()

    /// Scrolls the screen, the widest scrolling view in the window (the sidebar is narrower), `scroll` points down.
    private static func scrollScreen(in view: NSView) {
        guard let y = scroll else { return }
        func all(_ v: NSView) -> [NSScrollView] {
            if let s = v as? NSScrollView { return [s] }
            return v.subviews.flatMap(all)
        }
        guard let page = all(view).max(by: { $0.frame.width < $1.frame.width }) else { return }
        page.contentView.scroll(to: NSPoint(x: 0, y: y))
        page.reflectScrolledClipView(page.contentView)
    }

    /// "1080x1600" as a size in points; nil when it isn't two positive whole numbers.
    static func size(from text: String) -> CGSize? {
        let parts = text.lowercased().split(separator: "x").compactMap { Int($0) }
        guard parts.count == 2, parts.allSatisfy({ $0 > 0 }) else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }

    private static func waitForWindow(_ url: URL, size: CGSize, quit: Bool, waited: TimeInterval) {
        let main = NSApp.windows.first { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) && !$0.isSheet }
        if let window = main, let view = window.contentView {
            // At the default size (or the one asked for), every time; the size isn't kept, so the app's own window opens as it did.
            window.setFrameAutosaveName("")
            window.setContentSize(size)
            // Keys typed into the copy (FINANCES_KEYS) are all in first.
            DispatchQueue.main.asyncAfter(deadline: .now() + settleSeconds + TestKeys.seconds) {
                let open = sheet ? window.attachedSheet?.contentView : nil
                finish(open ?? view, to: url, quit: quit, background: open == nil ? nil : .windowBackgroundColor)
            }
        } else if waited < giveUpSeconds {
            DispatchQueue.main.asyncAfter(deadline: .now() + pollSeconds) {
                waitForWindow(url, size: size, quit: quit, waited: waited + pollSeconds)
            }
        } else {
            FileHandle.standardError.write(Data("Snapshot: no window after \(Int(giveUpSeconds)) s\n".utf8))
            if quit { NSApp.terminate(nil) }
        }
    }

    private static func finish(_ view: NSView, to url: URL, quit: Bool, background: NSColor? = nil) {
        // Scrolled, the screen gets a moment to draw what came into view.
        if scroll != nil {
            scrollScreen(in: view)
            scroll = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + pollSeconds * 2) { finish(view, to: url, quit: quit, background: background) }
            return
        }
        do { try write(view, to: url, background: background) } catch {
            FileHandle.standardError.write(Data("Snapshot: \(error.localizedDescription)\n".utf8))
        }
        if quit { NSApp.terminate(nil) }
    }

    /// Draws the view at its own size and `scale`, and writes it as a PNG.
    static func write(_ view: NSView, to url: URL, background: NSColor? = nil) throws {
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
        guard var rep else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in: bounds, to: rep)
        // A sheet's content has no background of its own: its window draws it, so it's laid under the picture here.
        if let back = background, let under = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: rep.pixelsWide,
            pixelsHigh: rep.pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            under.size = bounds.size
            var fill: CGColor?
            view.effectiveAppearance.performAsCurrentDrawingAppearance { fill = back.usingColorSpace(.deviceRGB)?.cgColor }
            guard let context = NSGraphicsContext(bitmapImageRep: under), let fill else { throw CocoaError(.fileWriteUnknown) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.setFillColor(fill)
            context.cgContext.fill(CGRect(origin: .zero, size: bounds.size))
            rep.draw(in: CGRect(origin: .zero, size: bounds.size), from: .zero, operation: .sourceOver, fraction: 1,
                     respectFlipped: false, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            rep = under
        }
        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url, options: .atomic)
    }
}
