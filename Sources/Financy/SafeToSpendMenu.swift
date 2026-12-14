import SwiftUI
import AppKit
import FinanceCore

/// The menu bar's text: what's safe to spend until payday, as Budget works it out.
struct SafeToSpendLabel: View {
    @Environment(Store.self) private var store

    var body: some View {
        let s = store.safeToSpend
        Label(s.title, systemImage: s.isOver ? "exclamationmark.triangle" : "banknote")
            .labelStyle(.titleAndIcon)
            .accessibilityLabel(s.accessibilityLabel)
    }
}

/// What opens from the menu bar: the figure and the next pay, the main account's lowest point, each account's
/// statements and what waits to be reviewed. Every row opens the screen it comes from.
struct SafeToSpendMenu: View {
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow
    static let width: CGFloat = 320

    var body: some View {
        let s = store.safeToSpend
        VStack(alignment: .leading, spacing: 2) {
            Text(s.heading).font(Typo.secondary).foregroundStyle(Palette.mute).padding(.horizontal, 8).padding(.bottom, 2)
            MenuRow(text: s.figureLine, strong: true, warn: s.isOver) { open(.budget) }
            MenuRow(text: s.nextPayLine) { open(.budget) }
            if let low = s.lowestLine {
                Divider().padding(.vertical, 4)
                MenuRow(text: low, warn: s.lowestIsWarning) { open(.overview) }
            }
            if !s.statements.isEmpty {
                Divider().padding(.vertical, 4)
                Text("Statements").font(Typo.secondary).foregroundStyle(Palette.mute).padding(.horizontal, 8)
                ForEach(s.statements) { f in
                    if let a = store.data.account(f.accountID) {
                        MenuRow(text: s.statementLine(f, accountName: a.name), warn: f.isLate) { open(.importRules) }
                    }
                }
            }
            if let review = s.reviewLine {
                Divider().padding(.vertical, 4)
                MenuRow(text: review) { bringForward(); store.openReview() }
            }
            Divider().padding(.vertical, 4)
            MenuRow(text: "Open Financy") { bringForward() }
        }
        .padding(8)
        .frame(width: SafeToSpendMenu.width, alignment: .leading)
    }

    func open(_ screen: Screen) {
        bringForward()
        store.open(screen)
    }

    /// Brings the app and its main window to the front, out of the Dock if it was minimised, or opens it again if
    /// it was closed.
    func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) else {
            return openWindow(id: FinancyApp.mainWindow)
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// A test copy draws the menu over its window, for a picture of it: FINANCES_MENU_PREVIEW=1.
    @MainActor static var previewInWindow: Bool {
        Store.testFile != nil && ProcessInfo.processInfo.environment["FINANCES_MENU_PREVIEW"] == "1"
    }
}

/// One line of the menu, lit while the pointer is on it, that opens somewhere in the app.
private struct MenuRow: View {
    var text: String
    var strong = false
    var warn = false
    var action: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if warn {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Palette.warn)
                }
                Text(text).font(strong ? Typo.bodySemibold : Typo.body).foregroundStyle(warn ? Palette.warn : Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
