import Foundation
import Observation
import FinanceCore

/// The first-run setup while it's on screen: which step, the statements dropped in, and what's been worked out
/// from them. Nothing is kept in the data until "Open Financy": the household is worked out again from the
/// statements on every change (`SetupDraft`), so a file can be taken out or an account renamed at any step.
@MainActor @Observable
final class SetupModel {
    enum Step: Int, CaseIterable, Comparable {
        case welcome, province, accounts, regular, forecast, sharper
        static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }
        /// What a test copy calls it in FINANCES_SETUP.
        init?(name: String) {
            guard let step = Step.allCases.first(where: { "\($0)" == name }) else { return nil }
            self = step
        }
    }

    var step: Step = .welcome
    /// "Look around first" was chosen: the last screen says goodbye to the demo instead of showing a forecast.
    var demo = false
    private(set) var draft = SetupDraft()
    private(set) var built: SetupDraft.Built?
    /// What repeats in the statements, and whether that's still being worked out.
    private(set) var found: [RegularItem] = []
    private(set) var finding = false
    private(set) var forecast: FirstForecast?
    /// The regular items the person ticked or unticked themselves. The rest go by `RegularItem.isSure`.
    private var chosen: [String: Bool] = [:]

    @ObservationIgnored private weak var store: Store?
    /// The account a new profile starts with. It's left out while statements make the real ones, and kept if
    /// none do.
    @ObservationIgnored private var starter: [Account] = []
    @ObservationIgnored private var generation = 0

    func start(_ store: Store) {
        guard self.store == nil else { return }
        self.store = store
        let used = Set(store.data.transactions.map(\.accountID))
        starter = store.data.accounts.filter { $0.balance == 0 && !used.contains($0.id) }
        if let name = store.setupLaunch.step, let step = Step(name: name) { self.step = step }
        if !store.setupLaunch.files.isEmpty { add(store.setupLaunch.files) }
    }

    // MARK: Where you live

    var province: Province {
        get { store?.data.settings.home ?? .alberta }
        set {
            guard let store, store.data.settings.home != newValue else { return }
            store.data.settings.home = newValue
            if built != nil { rebuild() }
        }
    }

    /// The Mac's time zone says which province this is, so the one that's picked started as a guess.
    let guessed = Province.guess(timeZone: TimeZone.current.identifier) != nil

    // MARK: Your accounts

    var accounts: [SetupDraft.Made] { built?.accounts ?? [] }
    var files: [SetupDraft.File] { built?.files ?? [] }
    func edit(_ account: SetupDraft.Made) -> SetupDraft.Edit { draft.edits[account.key] ?? SetupDraft.Edit() }
    func balanceWasTyped(_ account: SetupDraft.Made) -> Bool { draft.balanceWasTyped(account) }

    func add(_ urls: [URL]) {
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let text = (try? Data(contentsOf: url)).flatMap { Self.isText($0) ? BankFormats.text(from: $0) : nil }
            // The same file dropped twice is one file.
            if text != nil, draft.drops.contains(where: { $0.fileName == url.lastPathComponent && $0.text == text }) { continue }
            draft.drops.append(SetupDraft.Drop(fileName: url.lastPathComponent, text: text))
        }
        rebuild()
    }

    /// A PDF or a picture isn't a statement that can be read here, though its bytes would pass for text in an
    /// old encoding. Text has no zero bytes, unless it's UTF-16, which says so at the start.
    static func isText(_ data: Data) -> Bool {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return true }
        return !data.starts(with: Array("%PDF".utf8)) && !data.prefix(4096).contains(0)
    }

    func remove(file id: UUID) {
        draft.drops.removeAll { $0.id == id }
        rebuild()
    }

    /// Takes an account out: the one added by hand, or the files a statement account was read from.
    func remove(_ account: SetupDraft.Made) {
        draft.byHand.removeAll { $0.id == account.id }
        let from = Set(files.filter { $0.accounts.contains(account.id) }.map(\.id))
        draft.drops.removeAll { from.contains($0.id) }
        draft.edits[account.key] = nil
        rebuild()
    }

    func setApart(_ apart: Bool, file id: UUID) {
        guard let i = draft.drops.firstIndex(where: { $0.id == id }), draft.drops[i].apart != apart else { return }
        draft.drops[i].apart = apart
        rebuild()
    }

    func change(_ account: SetupDraft.Made, _ change: (inout SetupDraft.Edit) -> Void) {
        var edit = self.edit(account)
        change(&edit)
        guard edit != draft.edits[account.key] else { return }
        draft.edits[account.key] = edit
        rebuild()
    }

    func addByHand(name: String, kind: AccountKind, amount: Cents) {
        let name = name.trimmingCharacters(in: .whitespaces)
        draft.byHand.append(SetupDraft.ByHand(name: name.isEmpty ? kind.label : name, kind: kind, amount: amount))
        rebuild()
    }

    // MARK: What repeats

    func isOn(_ item: RegularItem) -> Bool { chosen[item.id] ?? item.isSure }
    var kept: [RegularItem] { found.filter(isOn) }

    func toggle(_ item: RegularItem) {
        chosen[item.id] = !isOn(item)
        refreshForecast()
    }

    // MARK: Working it out

    /// A new profile's own data, without the account it starts with.
    private func base(_ store: Store) -> AppData {
        var data = store.data
        let ids = Set(starter.map(\.id))
        data.accounts.removeAll { ids.contains($0.id) }
        return data
    }

    private func rebuild() {
        guard let store else { return }
        let result = draft.build(on: base(store), today: store.today)
        built = result
        generation += 1
        let mine = generation
        guard !result.data.transactions.isEmpty else {
            found = []
            finding = false
            refreshForecast()
            return
        }
        // Looking for what repeats takes a moment with a year of statements, so it's done off to the side.
        finding = true
        let data = result.data
        Task.detached(priority: .userInitiated) {
            // Not on every keystroke of a name or a balance: only once things have stopped changing.
            try? await Task.sleep(for: .milliseconds(200))
            guard await self.generation == mine else { return }
            let items = RegularItems.find(in: data)
            await MainActor.run {
                guard self.generation == mine else { return }
                self.found = items
                self.finding = false
                self.refreshForecast()
            }
        }
    }

    private func refreshForecast() {
        guard let store, let built else { forecast = nil; return }
        forecast = FirstForecast.make(SetupDraft.finish(built, keeping: kept, starter: []), today: store.today)
    }

    // MARK: Leaving

    /// Keeps what was set up and opens the app on a screen.
    func finish(opening screen: Screen = .overview) {
        guard let store, !finding else { return }
        if demo { openDemo(); return }
        // Worked out once more, on the data as it is now.
        let result = draft.build(on: base(store), today: store.today)
        store.data = SetupDraft.finish(result, keeping: kept, starter: starter)
        store.open(screen)
        if screen == .settings { store.focusAssistants = true }
    }

    /// The made-up household: its own profile, or in a test copy, which has no profiles, this file.
    private func openDemo() {
        guard let store else { return }
        if store.profile == nil {
            store.data = Demo.make(today: store.today)
            store.open(.overview)
        } else {
            ProfileActions.openDemo(from: store)
        }
    }
}
