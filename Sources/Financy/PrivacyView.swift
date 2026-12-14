import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore

/// Who can see your data, where it's kept, and how to take it out or delete it. Opened from Settings, and from the
/// welcome screen in a sheet, since Settings can't be reached during the setup.
struct PrivacyView: View {
    @Environment(Store.self) private var store
    /// Shown in a sheet from the welcome screen, which has its own Done button and no way back to Settings.
    var inSheet = false

    var body: some View {
        Page(maxWidth: 960, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if !inSheet {
                    LinkButton(title: "Settings", systemImage: "chevron.left") { store.open(.settings) }
                        .padding(.bottom, 4)
                }
                Text(PrivacyView.title).font(Typo.hero).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                Text("Only you, unless you connect an AI assistant or Wealthsimple. Both are off until you turn them on, and this " +
                    "page says what each can do.")
                    .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 12)
            SettingsSection(title: "Where it's kept",
                            detail: "On this Mac, in one file. Financy has no account or server of its own, and never sends your " +
                                "data anywhere.") {
                kept
            }
            SettingsSection(title: "AI assistants",
                            detail: "An assistant you've connected, like Claude, talks to Financy on this Mac. What it sees becomes " +
                                "part of your conversation with it, so it goes to the company that makes it.") {
                assistants
            }
            SettingsSection(title: "Wealthsimple",
                            detail: "When you've signed in, Financy reads your Wealthsimple accounts. It can't trade, move money or " +
                                "change anything there.") {
                wealthsimple
            }
            SettingsSection(title: "Nothing else",
                            detail: "No tracking, no update checks, no crash reports.") {
                Text("Bank statements come in only when you import them yourself. Financy never signs in to your bank.")
                    .font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
            SettingsSection(title: "Take it all out",
                            detail: "Files you save go where you choose, on this Mac. Nothing is sent anywhere.") {
                export
            }
            SettingsSection(title: "Delete it all", detail: "Four steps remove everything Financy keeps.", last: true) {
                delete
            }
        }
        .navigationTitle("Privacy")
        .navigationSubtitle("")
    }

    static let title = "Your data and who can see it"

    /// The data file's folder: where Financy keeps everything for this profile.
    var folder: URL { store.dataFileURL.deletingLastPathComponent() }
    /// What goes to the Trash to delete it all: the Finances folder, which holds every profile. A test copy's file can
    /// be anywhere, /tmp included, so only the file itself is shown.
    var everything: URL { store.profile == nil ? store.dataFileURL : ProfileStore.standard.root }

    // MARK: Where it's kept

    @ViewBuilder var kept: some View {
        VStack(alignment: .leading, spacing: 10) {
            PathBox(url: store.dataFileURL)
            Bullets(lines: [
                "Your accounts, transactions, budget, plan and settings are all in this one file.",
                "The version before your last change is kept beside it, as finances.backup.json.",
                "Bills and pay statements you've attached are in the Documents folder beside it.",
                "Your Wealthsimple sign-in, when you've signed in, is in your Mac's Keychain, not the file.",
                "Wealthsimple sign-ins and syncs are noted in \(WealthsimpleLog.url.lastPathComponent), for working out what went " +
                    "wrong. It holds no passwords, codes or account details.",
            ])
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.dataFileURL]) }
                .padding(.top, 4)
        }
    }

    // MARK: Assistants

    @ViewBuilder var assistants: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 10) {
            AssistantConnection()
            lastLook
            Text("Even with both switches off, it can see what's set up, and the receipts and bills you've added with their " +
                 "totals, but not your balances or your other transactions. It can also add what you hand it:")
                .font(Typo.secondary).foregroundStyle(Palette.mute).padding(.top, 6).fixedSize(horizontal: false, vertical: true)
            ToolList(reach: [.looks, .adds])
            Toggle(AssistantTools.readingSwitch, isOn: Binding(get: { store.data.settings.allows(.reading) },
                                                              set: { store.data.settings.allow(.reading, $0) }))
                .toggleStyle(.switch).font(Typo.body).padding(.top, 8)
            SwitchDetail(text: "Off until you turn it on. Then it can also, and looking changes nothing:")
            ToolList(reach: [.sees])
            Toggle(AssistantTools.actingSwitch, isOn: Binding(get: { store.data.settings.allows(.acting) },
                                                             set: { store.data.settings.allow(.acting, $0) }))
                .toggleStyle(.switch).font(Typo.body).padding(.top, 8)
            SwitchDetail(text: "Off until you turn it on. Then, when you ask, it can also do these, each with Undo here. Nothing is " +
                "ever paid or moved at your bank:")
            ToolList(reach: [.changes])
        }
    }

    /// What an assistant last looked at, which Financy knows only since it opened.
    @ViewBuilder var lastLook: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 2) {
                Text(PrivacyView.lastLook(read: store.lastAssistantRead, heard: store.assistantPresence.last, now: context.date))
                    .font(Typo.secondary).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                Text("Counts balances, the calendar, the budget and what repeats, not receipts or bills, and only until you quit Financy.")
                    .font(Typo.label).foregroundStyle(Palette.faint)
            }
        }
    }

    /// Counts only the tools that mark what they showed (`AssistantResult.looked`): balances, calendar, budget, what repeats.
    static func lastLook(read: (who: String?, what: String, date: Date)?, heard: (who: String?, date: Date)?, now: Date) -> String {
        func when(_ d: Date) -> String { now.timeIntervalSince(d) < 60 ? "just now" : d.formatted(.relative(presentation: .named)) }
        if let read { return "\(AssistantClient.subject(read.who)) last looked at \(read.what), \(when(read.date))." }
        if let heard {
            return "\(AssistantClient.subject(heard.who)) was here \(when(heard.date)). It hasn't looked at your balances, calendar " +
                "or budget since you opened Financy."
        }
        return "No assistant has used Financy since you opened it."
    }

    // MARK: Wealthsimple

    @ViewBuilder var wealthsimple: some View {
        let ws = store.wealthsimple
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: ws.isSignedIn ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(ws.isSignedIn ? Palette.acc : Palette.faint).accessibilityHidden(true)
                Text(ws.isSignedIn ? "Signed in." : "Not signed in.").font(Typo.bodyMedium).foregroundStyle(Palette.ink)
                Spacer()
                if ws.isSignedIn { Button("Sign out") { ws.signOut(store) } }
            }
            Text(lastSync).font(Typo.secondary).foregroundStyle(Palette.mute)
            SwitchDetail(text: "It reads balances, holdings and activity when Financy opens, if it hasn't in 4 hours, and when you " +
                "choose Sync now. Signing out removes the sign-in from this Mac and keeps what was already brought in.")
        }
    }

    var lastSync: String {
        guard let d = store.data.wealthsimple?.lastSync else { return "Never synced." }
        return "Last synced \(d.formatted(date: .abbreviated, time: .shortened))."
    }

    // MARK: Export and delete

    @ViewBuilder var export: some View {
        VStack(alignment: .leading, spacing: 14) {
            ExportRow(button: "Export transactions…",
                      detail: "Every transaction in every account, as a spreadsheet (CSV) that Numbers, Excel or Google Sheets " +
                          "opens. A split one has a row for each part.") {
                DataExport.transactions(store)
            }
            ExportRow(button: "Save a copy of everything…",
                      detail: "Financy's own file, exactly as it is: accounts, transactions, budget, plan and settings. Financy can " +
                          "open it again.") {
                DataExport.copy(store)
            }
            Text("Attached bills and pay statements stay in the Documents folder; Show in Finder above opens it.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder var delete: some View {
        VStack(alignment: .leading, spacing: 10) {
            Step(n: 1, text: store.profile == nil
                 ? "Sign out of Wealthsimple above, if you've signed in. That takes the sign-in out of your Mac's Keychain."
                 : "Sign out of Wealthsimple above, and in each other profile you've signed in with (switch in the Profile menu). " +
                   "Each profile's sign-in is kept in your Mac's Keychain, not in the folder.")
            Step(n: 2, text: "Remove Financy from your AI app's connectors or MCP servers, if you've connected one.")
            Step(n: 3, text: "Quit Financy.")
            Step(n: 4, text: store.profile == nil
                 ? "Move this file to the Trash, with finances.backup.json and the Documents folder beside it, " +
                   "then empty the Trash."
                 : "Move the Finances folder to the Trash, then empty the Trash. It holds every profile, the demo included.")
            PathBox(url: everything)
            Button(store.profile == nil ? "Show the file in Finder" : "Show the folder in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([everything])
            }
            Text("What an assistant has already seen stays with the company that makes it; ask them to delete it.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The privacy page in a sheet, for the welcome screen.
struct PrivacySheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            PrivacyView(inSheet: true)
            Hairline()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 900, height: 720)
    }
}

/// Saving what's in the app to files the person picks: the data file as it is, or the transactions as a spreadsheet.
@MainActor
enum DataExport {
    static func copy(_ store: Store) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Financy backup \(Day.today()).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try DataFile(url: url).save(store.data) } catch { store.message = "Couldn't save the copy: \(error.localizedDescription)" }
    }

    static func transactions(_ store: Store) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = TransactionsCSV.fileName(today: store.today)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(TransactionsCSV.text(store.data).utf8).write(to: url, options: .atomic)
            store.message = "Saved \(store.data.transactions.count) transactions to \(url.lastPathComponent)."
        } catch {
            store.message = "Couldn't save the transactions: \(error.localizedDescription)"
        }
    }
}

/// A file or folder's path, in a box it can be copied from.
struct PathBox: View {
    var url: URL
    var body: some View {
        Text(url.path)
            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.mute).textSelection(.enabled)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Palette.side))
    }
}

private struct Bullets: View {
    var lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(lines, id: \.self) { Bullet(text: $0) }
        }
    }
}

/// What assistants may do with the tools of some kinds, in two columns, from the same list Settings uses.
private struct ToolList: View {
    var reach: [AssistantReach]
    var body: some View {
        let words = reach.flatMap { AssistantTools.plainWords($0) }.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)],
                  alignment: .leading, spacing: 6) {
            ForEach(words, id: \.self) { Bullet(text: $0) }
        }
    }
}

private struct Bullet: View {
    var text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(Palette.faint)
            Text(text).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
        .font(Typo.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SwitchDetail: View {
    var text: String
    var body: some View {
        Text(text).font(Typo.secondary).foregroundStyle(Palette.mute).lineSpacing(2)
            .frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
}

private struct ExportRow: View {
    var button: String
    var detail: String
    var action: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(button, action: action)
            Text(detail).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct Step: View {
    var n: Int
    var text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n).").font(Typo.bodyMedium).foregroundStyle(Palette.mute).frame(width: 16, alignment: .trailing)
            Text(text).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
    }
}
