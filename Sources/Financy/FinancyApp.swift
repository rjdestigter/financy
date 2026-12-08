import SwiftUI
import AppKit
import FinanceCore

@main
struct FinancyApp: App {
    private let storeState = State<Store>(initialValue: Store())
    private var store: Store { get { storeState.wrappedValue } nonmutating set { storeState.wrappedValue = newValue } }
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Financy") {
            RootView()
                .environment(store)
                .frame(minWidth: 1080, minHeight: 700)
                .onAppear { store.appearance.apply() }
        }
        .defaultSize(width: 1360, height: 900)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Financy") { AboutFinancy.show() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { store.open(.settings) }.keyboardShortcut(",", modifiers: [.command])
                    .disabled(store.settingUp)
            }
            CommandGroup(replacing: .newItem) {
                // None of these has anywhere to go while the first-run setup is up.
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
                .disabled(store.settingUp)
            }
            CommandGroup(before: .sidebar) {
                ForEach(Screen.allCases.filter { $0 != .settings }) { s in
                    Button(s.title) { store.open(s) }.keyboardShortcut(s.shortcut, modifiers: [.command])
                        .disabled(store.settingUp)
                }
                Divider()
            }
            ProfileCommands(store: store)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Running from a plain executable needs this to get a Dock icon and focus.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
