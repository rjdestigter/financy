import SwiftUI
import FinanceCore

/// Each account that gets statements, with the last day they cover, oldest first. Late ones are amber, with a dot.
struct StatementsList: View {
    @Environment(Store.self) private var store
    var title: String
    var subtitle: String? = nil

    var body: some View {
        let list = store.freshness
        if !list.isEmpty {
            PageSection(title: title, subtitle: subtitle) {
                if list.contains(where: \.isLate) { LinkButton(title: "Import") { store.showImporter = true } }
            } content: {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, f in
                        row(f).separated(i > 0)
                    }
                }
            }
        }
    }

    func row(_ f: AccountFreshness) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(store.accountName(f.accountID)).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 8)
                if f.isLate { LateDot() }
                Text(f.phrase(today: store.today))
                    .font(Typo.secondary).monospacedDigit().lineLimit(1).fixedSize()
                    .foregroundStyle(f.isLate ? Palette.warn : f.through == nil ? Palette.faint : Palette.mute)
            }
            .help(f.isLate ? lateHelp(f) : f.isQuiet ? AccountFreshness.quietReason : "")
            .accessibilityElement(children: .combine)
            // Out of date: one click to the bank's download page, or a way to add it.
            if f.isLate, let a = store.data.account(f.accountID) { DownloadPageButton(account: a) }
        }
        .padding(.vertical, 8)
    }

    func lateHelp(_ f: AccountFreshness) -> String {
        "Its statements usually come every \(f.cycleDays) days. Download the latest one from your bank and import it."
    }
}

/// An amber dot beside a sidebar account whose statements are out of date.
struct LateDot: View {
    var body: some View {
        Circle().fill(Palette.warn).frame(width: 6, height: 6).accessibilityLabel("Out of date")
    }

    /// "Statements through Dec 4", "Statements through Oct 28, out of date", "Updated Dec 7", "No statements yet",
    /// and for a quiet card, why that's fine.
    static func help(_ f: AccountFreshness, today: Day) -> String {
        guard let day = f.day(today: today) else { return "No statements yet" }
        if f.state == .downloaded { return "Updated \(day)" }
        return "Statements through \(day)" + (f.isLate ? ", out of date" : f.isQuiet ? ". " + AccountFreshness.quietReason : "")
    }
}

/// Under the Overview headline: the figure rests on statements that are out of date.
struct LateHeadlineNote: View {
    @Environment(Store.self) private var store
    var account: Account

    var body: some View {
        let late = store.data.lateBehind(account.id, in: store.freshness)
        if !late.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "clock.badge.exclamationmark").font(.system(size: 11)).foregroundStyle(Palette.warn)
                Text(sentence(late)).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                LinkButton(title: "Import statements") { store.showImporter = true }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.warnSoft))
        }
    }

    /// "This may be off: Rewards Visa only has statements up to Oct 28."
    func sentence(_ late: [AccountFreshness]) -> String {
        let names = late.map { store.accountName($0.accountID) }
        if late.count == 1, let day = late[0].day(today: store.today) {
            return "This may be off: \(names[0]) only has statements up to \(day)."
        }
        return "This may be off: \(names.formatted(.list(type: .and))) are missing recent statements."
    }
}

/// Which account the "Add the download page" sheet is for.
struct DownloadPageRequest: Identifiable { let id: UUID }

/// On an out-of-date account: "Download from example.com", which opens the account's saved page in the browser, or
/// "Add the download page…" when it has none.
struct DownloadPageButton: View {
    @Environment(Store.self) private var store
    var account: Account

    var body: some View {
        if let site = account.downloadSite {
            LinkButton(title: "Download from \(site)", systemImage: "arrow.up.forward.square") { store.openDownloadPage(account.id) }
                .help("Opens \(account.downloadURL?.absoluteString ?? site) in your browser")
        } else {
            LinkButton(title: "Add the download page…") { store.downloadPageFor = DownloadPageRequest(id: account.id) }
                .help("The page at your bank where you download \(account.name)'s statements")
        }
    }
}

/// The same two choices in an account's menu, with a way to change a page that's set.
struct DownloadPageMenuItems: View {
    @Environment(Store.self) private var store
    var account: Account

    var body: some View {
        if let site = account.downloadSite {
            Button("Download from \(site)") { store.openDownloadPage(account.id) }
            Button("Change the download page…") { store.downloadPageFor = DownloadPageRequest(id: account.id) }
        } else {
            Button("Add the download page…") { store.downloadPageFor = DownloadPageRequest(id: account.id) }
        }
    }
}

/// Asks for the page at the person's bank where an account's statements are downloaded. Only https links are kept.
struct DownloadPageSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var accountID: UUID
    private let textState: State<String>
    private var text: String { get { textState.wrappedValue } nonmutating set { textState.wrappedValue = newValue } }

    init(accountID: UUID, current: String?) {
        self.accountID = accountID
        textState = State(initialValue: current ?? "")
    }

    var body: some View {
        let name = store.accountName(accountID)
        let typed = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let checked = Account.checkDownloadPage(text)
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Download page for \(name)").font(Typo.section).foregroundStyle(Palette.ink)
                Text("Paste the address of the page at your bank where you download \(name)'s statements. When they're out "
                     + "of date, one click opens it.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            Field(label: "Page", hint: typed ? DownloadPageField.problem(checked) : nil) {
                Input(placeholder: "https://", text: textState.projectedValue)
            }
            Text("Financy only opens this page in your browser. It never signs in or downloads anything itself.")
                .font(Typo.label).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard case .success(let url) = checked else { return }
                    store.setDownloadPage(accountID, to: url)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .disabled((try? checked.get()) == nil)
            }
        }
        .padding(28)
        .frame(width: 440)
        .background(Palette.bg)
        .controlSize(.large)
    }
}

/// Settings › Accounts: the account's download page. What's typed is a draft, kept on Return or Save once it's an https
/// link (emptied, it clears the page), so a half-typed address is never saved.
struct DownloadPageField: View {
    @Environment(Store.self) private var store
    var account: Account
    private let textState: State<String>
    private var text: String { get { textState.wrappedValue } nonmutating set { textState.wrappedValue = newValue } }

    init(account: Account) {
        self.account = account
        textState = State(initialValue: account.downloadPage ?? "")
    }

    var body: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let checked = Account.checkDownloadPage(text)
        let draft: String? = empty ? nil : (try? checked.get())?.absoluteString
        let changed = empty ? account.downloadPage != nil : draft != account.downloadPage
        Field(label: "Download page", hint: empty ? "The page at your bank where you download its statements, starting with https://"
                : DownloadPageField.problem(checked)
                ?? "Opened in your browser when its statements are out of date. Financy never signs in or downloads anything.") {
            HStack(spacing: 8) {
                Input(placeholder: "https://", text: textState.projectedValue)
                    .onSubmit { save() }
                if changed {
                    Button(empty ? "Clear" : "Save") { save() }.disabled(!empty && draft == nil)
                }
            }
        }
        // Changed elsewhere (the sheet): show the saved page, unless the draft already stands for it.
        .onChange(of: account.downloadPage) { _, saved in
            if Account.downloadURL(from: text)?.absoluteString != saved { text = saved ?? "" }
        }
    }

    /// Keeps the draft when it's an https link, clears the page when it's empty, and otherwise leaves the page as it was.
    func save() {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store.setDownloadPage(account.id, to: nil)
        } else if let url = Account.downloadURL(from: text) {
            store.setDownloadPage(account.id, to: url)
        }
    }

    /// What's wrong with the typed page, or nil when it will be kept.
    static func problem(_ checked: Result<URL, Account.DownloadPageProblem>) -> String? {
        if case .failure(let p) = checked { return p.message }
        return nil
    }
}
