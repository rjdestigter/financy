import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore

/// Opening, adding and closing profiles. The app opens one profile at a time: switching saves, quits and opens
/// again on the other one, so its data file, documents, assistant socket and Wealthsimple sign-in are never mixed.
@MainActor
enum ProfileActions {
    static var profiles: ProfileStore { .standard }

    static func open(_ id: String, from store: Store) {
        guard id != store.profile?.id else { return }
        // From one's own profile to a demo, by whichever way: "Set up my own" on the demo leads back here.
        if !Store.isTestCopy, let here = store.profile, !here.demo, profiles.load().profiles.first(where: { $0.id == id })?.demo == true {
            UserDefaults.standard.set(here.id, forKey: returnKey)
        }
        // Changed somewhere else: the app stays, to say so.
        guard store.saveNow() else { return }
        do { try profiles.setCurrent(id) } catch { store.message = "Couldn't switch profiles: \(error.localizedDescription)"; return }
        relaunch()
    }

    static func newProfile(from store: Store) {
        guard let name = ask("New profile", detail: "It opens on a short setup that makes its accounts from bank statements. Your current profile isn't changed.",
                             value: "", button: "Create and Open") else { return }
        var data = Seed.blank(today: store.today)
        data.awaitSetup(timeZone: TimeZone.current.identifier)
        create(name, data: data, demo: false, from: store)
    }

    /// The demo profile, made if there isn't one yet. For "Try a sample household" in the setup.
    static func openDemo(from store: Store) {
        if let existing = profiles.load().profiles.first(where: \.demo) { open(existing.id, from: store); return }
        create(Demo.profileName, data: Demo.make(today: store.today), demo: true, from: store)
    }

    /// Where "Set up my own" on the demo leads: the profile the demo was opened from, where the setup waits.
    private static let returnKey = "demoOpenedFrom"

    /// From the demo, the person's own profile: the one it was opened from, failing that the first one. A test
    /// copy, which has no profiles, starts the setup again on an empty file instead.
    static func openOwn(from store: Store) {
        guard store.profile != nil else {
            var data = Seed.blank(today: store.today)
            data.awaitSetup(timeZone: TimeZone.current.identifier)
            store.sampleInTestCopy = false
            store.data = data
            return
        }
        let list = profiles.load().profiles
        let back = UserDefaults.standard.string(forKey: returnKey)
        guard let own = list.first(where: { $0.id == back && !$0.demo }) ?? list.first(where: { !$0.demo }) else { return }
        open(own.id, from: store)
    }

    static func newDemo(from store: Store) {
        if let existing = profiles.load().profiles.first(where: \.demo) {
            let a = NSAlert()
            a.messageText = "Open “\(existing.name)”?"
            a.informativeText = "There's already a demo profile. To make its data again with today's dates, open it and choose Profile ▸ Rebuild Demo Data."
            a.addButton(withTitle: "Open")
            a.addButton(withTitle: "Make Another")
            a.addButton(withTitle: "Cancel")
            switch a.runModal() {
            case .alertFirstButtonReturn: open(existing.id, from: store); return
            case .alertSecondButtonReturn: break
            default: return
            }
        }
        create(Demo.profileName, data: Demo.make(today: store.today), demo: true, from: store)
    }

    /// Opens someone's exported data file (a shared demo, say) as a new profile.
    static func importFile(from store: Store) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Choose a Financy data file (exported with Profile ▸ Export a Copy)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data: AppData
        do { data = try DataFile(url: url).load() }
        catch { store.message = error.localizedDescription; return }
        guard let name = ask("Name the profile", detail: "The file is copied into the new profile; the original isn't changed.",
                             value: url.deletingPathExtension().lastPathComponent, button: "Create and Open") else { return }
        create(name, data: data, demo: false, from: store)
    }

    static func exportCopy(from store: Store) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Financy – \(store.profile?.name ?? "copy") \(store.today).json"
        if store.profile?.demo != true {
            panel.message = "This is your own data: keep it private. To share the app with people, export the demo profile instead."
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try DataFile(url: url).save(store.savedData); store.notify("Exported a copy to \(url.lastPathComponent).") }
        catch { store.message = "Couldn't export: \(error.localizedDescription)" }
    }

    static func rename(from store: Store) {
        guard let p = store.profile,
              let name = ask("Rename “\(p.name)”", detail: "", value: p.name, button: "Rename") else { return }
        do { try profiles.rename(p.id, to: name); relaunchAfterSave(store) }
        catch { store.message = "Couldn't rename: \(error.localizedDescription)" }
    }

    static func rebuildDemo(from store: Store) {
        guard store.profile?.demo == true else { return }
        let a = NSAlert()
        a.messageText = "Make the demo data again?"
        a.informativeText = "It's made up again with today's dates. Changes you made in this profile are replaced."
        a.addButton(withTitle: "Rebuild")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        store.data = Demo.make(today: store.today)
        store.notify("Rebuilt the demo data up to today.")
    }

    static func close(from store: Store) {
        guard let p = store.profile, !p.isDefault else { return }
        let a = NSAlert()
        a.messageText = "Delete the profile “\(p.name)”?"
        a.informativeText = "Its folder, with its data and documents, goes to the Trash, and the app opens your own profile."
            + (store.keptIn.map { " Its file in “\($0.lastPathComponent)” stays where it is." } ?? "")
        a.alertStyle = .warning
        a.addButton(withTitle: "Move to Trash")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        // Changed somewhere else: the app stays, to say so.
        guard store.saveNow() else { return }
        if !Store.isTestCopy { WealthsimpleKeychain.delete(account: ProfileStore.keychainAccount(p.id)) }
        do { try profiles.remove(p.id) } catch { store.message = "Couldn't delete the profile: \(error.localizedDescription)"; return }
        relaunch()
    }

    static func showInFinder(_ store: Store) {
        guard let p = store.profile else { return }
        NSWorkspace.shared.activateFileViewerSelecting([profiles.dataURL(p.id)])
    }

    // MARK: Helpers

    private static func create(_ name: String, data: AppData, demo: Bool, from store: Store) {
        do {
            let p = try profiles.create(name: name, data: data, isDemo: demo)
            open(p.id, from: store)
        } catch { store.message = "Couldn't make the profile: \(error.localizedDescription)" }
    }

    private static func relaunchAfterSave(_ store: Store) {
        // Changed somewhere else: the app stays, to say so.
        guard store.saveNow() else { return }
        relaunch()
    }

    /// What a test copy opens again with, so it comes back as the same test copy, never as the app on your own profiles.
    static let keptForTestCopy = ["FINANCES_DATA", "FINANCES_PROFILES", "FINANCES_TODAY", "FINANCES_SETUP", "FINANCES_BACKGROUND"]

    /// Quits, and opens the app again once this copy has gone.
    static func relaunch() {
        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" {
            let env = ProcessInfo.processInfo.environment
            let test = Store.isTestCopy ? ["-n", "-g"] + keptForTestCopy.flatMap { k in env[k].map { ["--env", "\(k)=\($0)"] } ?? [] } : []
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$@\"", "relaunch"]
                + test + [bundle.path]
            try? p.run()
        }
        NSApp.terminate(nil)
    }

    private static func ask(_ title: String, detail: String, value: String, button: String) -> String? {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = detail
        let field = NSTextField(string: value)
        field.placeholderString = "Name"
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        a.accessoryView = field
        a.addButton(withTitle: button)
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

/// The Profile menu.
struct ProfileCommands: Commands {
    var store: Store

    var body: some Commands {
        CommandMenu("Profile") {
            if store.profile == nil {
                Text("A test copy: profiles are off")
            } else {
                let list = ProfileStore.standard.load()
                ForEach(list.profiles) { p in
                    Toggle(p.name + (p.demo ? " (demo)" : ""), isOn: Binding(get: { p.id == store.profile?.id },
                                                                              set: { if $0 { ProfileActions.open(p.id, from: store) } }))
                }
                Divider()
                Button("New Profile…") { ProfileActions.newProfile(from: store) }
                Button("New Demo Profile") { ProfileActions.newDemo(from: store) }
                Button("Open a Data File as a Profile…") { ProfileActions.importFile(from: store) }
                Divider()
                // A data file the app couldn't read has nothing to export or rebuild: what's held is the starting data.
                Button("Export a Copy…") { ProfileActions.exportCopy(from: store) }.disabled(store.refusal != nil)
                Button("Show in Finder") { ProfileActions.showInFinder(store) }
                Button("Rename Profile…") { ProfileActions.rename(from: store) }
                if store.profile?.demo == true {
                    Button("Rebuild Demo Data…") { ProfileActions.rebuildDemo(from: store) }.disabled(store.refusal != nil)
                }
                if store.profile?.isDefault == false {
                    Divider()
                    Button("Delete This Profile…") { ProfileActions.close(from: store) }
                }
            }
        }
    }
}
