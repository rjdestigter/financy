import Foundation
import Observation
import FinanceCore

/// The first-run setup while it's on screen: which step, the statements dropped in, and what's been worked out
/// from them. Nothing is kept in the data until "Open Financy": the household is worked out again from the
/// statements on every change (`SetupDraft`), so a file can be taken out or an account renamed at any step.
@MainActor @Observable
final class SetupModel {
    enum Step: Int, CaseIterable, Comparable {
        case welcome, accounts, regular, forecast
        /// The other way in: an assistant does the setup, and this lists what it's done. Not one of the numbered steps.
        case assistant
        static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }
        /// What a test copy calls it in FINANCES_SETUP.
        init?(name: String) {
            guard let step = Step.allCases.first(where: { "\($0)" == name }) else { return nil }
            self = step
        }
    }

    var step: Step = .welcome {
        didSet {
            // What repeats is in front of the person on that step, once it's been found.
            if step == .regular || oldValue == .regular, !finding { review.see(found) }
            if step == .assistant { viaAssistant = true }
        }
    }
    /// "Set up with my AI assistant" was chosen: the steps it sends the person to for a look lead back to it.
    var viaAssistant = false
    private(set) var draft = SetupDraft()
    private(set) var built: SetupDraft.Built?
    /// What repeats in the statements, and whether that's still being worked out.
    private(set) var found: [RegularItem] = []
    private(set) var finding = false
    private(set) var forecast: FirstForecast?
    /// The regular items the person ticked or unticked themselves. The rest go by `RegularItem.isSure`.
    /// It also says which of them they've been shown: one found since they looked isn't scheduled unseen.
    private var review = SetupDraft.Review()

    @ObservationIgnored private weak var store: Store?
    /// The account a new profile starts with. It's left out while statements make the real ones, and kept if
    /// none do, or if something has come to use it meanwhile (`unusedStarter`).
    @ObservationIgnored private var starter = Set<UUID>()
    @ObservationIgnored private var generation = 0
    /// `Store.revision` when `built` was worked out: anything else changing the data since makes it stale.
    @ObservationIgnored private var builtOn = -1
    @ObservationIgnored private var forecastTask: Task<Void, Never>?

    func start(_ store: Store) {
        guard self.store == nil else { return }
        self.store = store
        // An empty account made on purpose (an assistant's add_account) isn't one, even if setup is reopened.
        starter = Set(store.data.accounts.map(\.id).filter { store.data.isUnusedStarter($0) })
        if let name = store.setupLaunch.step, let step = Step(name: name) { self.step = step }
        if !store.setupLaunch.files.isEmpty { add(store.setupLaunch.files) }
        // Something may be here already: an assistant got to work before the setup was opened.
        else if !base(store).accounts.isEmpty { rebuild() }
        watch()
    }

    /// An assistant, or the inbox, changes the data while the setup is on screen. What's been worked out here is
    /// worked out again on the data as it is now, so every step shows what's really there.
    private func watch() {
        guard let store, store.settingUp else { return }
        withObservationTracking { _ = store.data } onChange: { [weak self] in
            // Told as the change is about to happen: a moment later it has.
            Task { @MainActor in
                self?.sync()
                self?.watch()
            }
        }
    }

    private func sync() {
        guard let store, store.settingUp, builtOn != store.revision else { return }
        rebuild()
    }

    /// Where Back leads from the step that's on screen.
    func back() {
        if step == .assistant { viaAssistant = false; step = .welcome }
        else if viaAssistant, [.accounts, .regular].contains(step) { step = .assistant }
        else if let before = Step(rawValue: step.rawValue - 1) { step = before }
    }

    // MARK: With an assistant

    /// What an assistant has filled in so far, and what's waiting for the person.
    var checklist: SetupChecklist? {
        guard let store else { return nil }
        return store.data.setupChecklist(today: store.today, found: finding ? nil : found.count)
    }

    // MARK: Where you live

    /// Started from the Mac's time zone when the profile was made, and shown with the forecast to be changed.
    var province: Province {
        get { store?.data.settings.home ?? .alberta }
        set {
            guard let store, store.data.settings.home != newValue else { return }
            store.changeDaysOff { $0.home = newValue }
            if built != nil { rebuild() }
        }
    }

    // MARK: Your accounts

    var accounts: [SetupDraft.Made] { built?.accounts ?? [] }
    /// Accounts that were here before any statement was dropped into this setup: an assistant made them from the
    /// statements it read, or the inbox did.
    var alreadyHere: [Account] {
        guard let built else { return [] }
        let made = Set(built.accounts.map(\.id))
        return built.data.accounts.filter { !made.contains($0.id) }
    }
    /// Every account there'll be: the ones made here and the ones already there.
    var accountCount: Int { built?.data.accounts.count ?? 0 }
    func accountName(_ id: UUID) -> String? { built?.data.account(id)?.name }
    var hasTransactions: Bool { !(built?.data.transactions.isEmpty ?? true) }
    /// Regular items scheduled already, before any is ticked here.
    var alreadyScheduled: Int { built?.data.rules.count ?? 0 }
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

    /// The answer for a file that asks whether its positive amounts are money in: it's read by that.
    func setMoneyIn(_ moneyIn: Bool, file id: UUID) {
        guard let i = draft.drops.firstIndex(where: { $0.id == id }), draft.drops[i].positiveIsMoneyIn != moneyIn else { return }
        draft.drops[i].positiveIsMoneyIn = moneyIn
        rebuild()
    }

    func setApart(_ apart: Bool, file id: UUID) {
        guard let i = draft.drops.firstIndex(where: { $0.id == id }), draft.drops[i].apart != apart else { return }
        draft.drops[i].apart = apart
        rebuild()
    }

    /// A new name changes nothing else, so it's taken as it is: no statement is read again for a keystroke.
    func rename(_ account: SetupDraft.Made, to name: String) {
        guard var result = built, name != account.name else { return }
        draft.rename(account, to: name, in: &result)
        built = result
        forecastSoon()
    }

    /// A balance typed for an account no statement gave one for. Nil takes it back.
    func setBalance(_ account: SetupDraft.Made, to balance: Cents?) {
        guard let store, var result = built else { return }
        if let balance, draft.setBalance(account, to: balance, in: &result, today: store.today) {
            built = result
            forecastSoon()
        } else {
            // Taken back, the account goes by its statements again, which means reading them.
            change(account) { $0.balance = balance }
        }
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

    // MARK: How cards are paid

    /// The cards made here: each is asked how it's paid, with the likely answer picked.
    var cards: [SetupDraft.Made] { accounts.filter { $0.kind == .creditCard } }
    /// The bank accounts a card can be paid from.
    var payers: [Account] { built?.data.accounts.filter(\.kind.isCash) ?? [] }

    /// The day a card is likely paid in full on, going by its statements.
    func likelyDay(_ card: SetupDraft.Made) -> Int {
        guard let data = built?.data, case .inFull(let day) = SetupDraft.CardPayment.likely(for: card.id, in: data) else { return 15 }
        return day
    }

    /// Nothing is read again: only when the card's spending leaves the bank changes, and so the forecast.
    func pay(_ card: SetupDraft.Made, _ payment: SetupDraft.CardPayment, from: UUID?) {
        guard var result = built else { return }
        draft.pay(card, payment, from: from, in: &result)
        built = result
        refreshForecast()
    }

    // MARK: What repeats

    func isOn(_ item: RegularItem) -> Bool { review.isOn(item) }
    var kept: [RegularItem] { found.filter(isOn) }
    /// Found and not yet shown on "What repeats": an assistant added a statement after the person had been there,
    /// or they went past the step. The setup doesn't finish until they've looked.
    var unseen: [RegularItem] { review.unseen(among: found) }
    var needsReview: Bool { !unseen.isEmpty }

    func toggle(_ item: RegularItem) {
        review.toggle(item)
        refreshForecast()
    }

    // MARK: A budget

    /// Build my budget has something to go on: the statements have spending in the months before this one, and
    /// there'll be regular items scheduled, so bills plan themselves and only day to day is left to check.
    var canBuildBudget: Bool {
        guard let store, let data = built?.data, kept.count + alreadyScheduled > 0 else { return false }
        let from = store.today.firstOfMonth.adding(months: -3), to = store.today.firstOfMonth
        return data.transactions.contains { $0.date >= from && $0.date < to && $0.amount < 0 && !$0.isTransfer }
    }

    // MARK: Working it out

    /// The starting account, while nothing uses it. The assistant and the inbox keep working during setup, and
    /// one of them may have hung a bill on it: then it stays.
    private func unusedStarter(_ store: Store) -> [Account] {
        store.data.accounts.filter { starter.contains($0.id) && store.data.isUnusedStarter($0.id) }
    }

    /// A new profile's own data, without the account it starts with.
    private func base(_ store: Store) -> AppData {
        var data = store.data
        let unused = Set(unusedStarter(store).map(\.id))
        data.accounts.removeAll { unused.contains($0.id) }
        return data
    }

    private func rebuild() {
        guard let store else { return }
        forecastTask?.cancel()
        let result = draft.build(on: base(store), today: store.today)
        built = result
        builtOn = store.revision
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
                // A tick follows its item, not its id: an id can pass to another item when the data changes.
                self.review = self.review.carried(from: self.found, to: items, in: data)
                self.found = items
                if self.step == .regular { self.review.see(items) }
                self.finding = false
                self.refreshForecast()
            }
        }
    }

    private func refreshForecast() {
        guard let store, let built else { forecast = nil; return }
        // While what repeats is being looked for again, it's refreshed when that's done.
        guard !finding else { return }
        forecast = FirstForecast.make(SetupDraft.finish(built, keeping: kept, starter: []), today: store.today)
    }

    /// The forecast, once typing has stopped for a moment.
    private func forecastSoon() {
        forecastTask?.cancel()
        forecastTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.refreshForecast()
        }
    }

    // MARK: Leaving

    /// Keeps what was set up and opens the app on a screen; with `buildBudget`, on the Budget screen with Build my
    /// budget open over it.
    func finish(opening screen: Screen = .overview, buildBudget: Bool = false) {
        guard let store, !finding else { return }
        // Nothing found is scheduled before the person has seen it.
        if needsReview { step = .regular; return }
        forecastTask?.cancel()
        // What's on screen is what's kept. Only when something else has changed the data since (an assistant, the
        // inbox, a new day) is it worked out once more on the data as it is now; `finish` then looks the kept
        // items up again, since that makes its transactions afresh.
        var result = built
        if result == nil || builtOn != store.revision { result = draft.build(on: base(store), today: store.today) }
        guard let result else { return }
        let data = SetupDraft.finish(result, keeping: kept, starter: unusedStarter(store))
        store.data = data
        store.buildBudget = buildBudget
        store.open(buildBudget ? .budget : screen)
        if screen == .settings { store.focusAssistants = true }
    }

    /// "Try a sample household": the made-up household opens straight away, as a profile of its own (in a test
    /// copy, which has no profiles, in this file). This setup waits in the person's own profile.
    func openDemo() {
        guard let store else { return }
        if store.profile == nil {
            store.sampleInTestCopy = true
            store.data = Demo.make(today: store.today)
            store.open(.overview)
        } else {
            ProfileActions.openDemo(from: store)
        }
    }
}
