import SwiftUI
import AppKit
import FinanceCore

@main
struct FinancyApp: App {
    /// The main window's size when it first opens, and a snapshot's.
    static let defaultWindowSize = CGSize(width: 1360, height: 900)
    /// The main window's id, for opening it again from the menu bar once it's closed.
    static let mainWindow = "main"
    private let storeState = State<Store>(initialValue: Store())
    private var store: Store { get { storeState.wrappedValue } nonmutating set { storeState.wrappedValue = newValue } }
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Financy", id: FinancyApp.mainWindow) {
            RootView()
                .environment(store)
                .frame(minWidth: 1080, minHeight: 700)
                .onAppear { store.appearance.apply() }
                .overlay(alignment: .topTrailing) {
                    if SafeToSpendMenu.previewInWindow {
                        SafeToSpendMenu().environment(store)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.bg))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line, lineWidth: 1))
                            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                            .padding(16)
                    }
                }
        }
        .defaultSize(FinancyApp.defaultWindowSize)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Financy") { AboutFinancy.show() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { store.open(.settings) }.keyboardShortcut(",", modifiers: [.command])
                    .disabled(store.screensAway)
                Button("AI Assistants…") { store.openSettings(.assistantsMenu) }
                    .disabled(store.screensAway)
            }
            CommandGroup(replacing: .newItem) {
                // None of these has anywhere to go while the first-run setup or a refused data file is up.
                Group {
                    Button("Record a Transaction…") { store.newEntry() }.keyboardShortcut("n", modifiers: [.command])
                    Button("Update Balance…") {
                        if let a = store.cashFlowAccount ?? store.mainAccount?.id { store.balanceFor = BalanceRequest(id: a) }
                    }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    Divider()
                    Button("Import Statements…") {
                        store.screen = .importRules
                        store.showImporter = true
                    }
                    .keyboardShortcut("i", modifiers: [.command])
                }
                .disabled(store.screensAway)
            }
            CommandGroup(before: .textEditing) {
                Button("Find a Transaction…") { store.openFind() }
                    .keyboardShortcut("f", modifiers: [.command])
                    .disabled(store.screensAway || store.sheetUp)
                Divider()
            }
            CommandGroup(before: .sidebar) {
                // The sidebar's order, ⌘1–⌘9 down it, then the hidden screens, which stay reachable here.
                let shown = store.screenOrder.shown.count
                ForEach(Array(store.menuScreens.enumerated()), id: \.element) { i, s in
                    if i == shown { Divider() }
                    Button(s.title) { store.open(s) }
                        .numberShortcut(store.screenOrder.shortcut(for: s.rawValue))
                        .disabled(store.screensAway)
                }
                Divider()
            }
            ProfileCommands(store: store)
        }
        MenuBarExtra(isInserted: Binding(get: { store.menuBarShown }, set: { store.showsMenuBar = $0 })) {
            SafeToSpendMenu().environment(store)
        } label: {
            SafeToSpendLabel().environment(store)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Running from a plain executable needs this to get a Dock icon and focus.
        NSApp.setActivationPolicy(.regular)
        if !Self.opensInBackground { NSApp.activate(ignoringOtherApps: true) }
        Snapshot.startIfAsked()
        TestKeys.startIfAsked()
    }
    /// A test copy opened with FINANCES_BACKGROUND=1 stays behind the app in front, so a check or a picture of a
    /// screen doesn't take it over. Only a copy on its own data file (FINANCES_DATA); the app itself always comes forward.
    @MainActor static var opensInBackground: Bool {
        Store.isTestCopy && ProcessInfo.processInfo.environment["FINANCES_BACKGROUND"] == "1"
    }
    /// Closing the window quits, unless the menu bar item is up: it stays, and opens the window again.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !Store.menuBarWantedSaved }
}

extension View {
    /// ⌘ and the number, or no shortcut when there's none.
    @ViewBuilder func numberShortcut(_ number: Int?) -> some View {
        if let number { keyboardShortcut(KeyEquivalent(Character(String(number))), modifiers: [.command]) } else { self }
    }
}
