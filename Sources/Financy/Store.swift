import Foundation
import AppKit
import SwiftUI
import Observation
import FinanceCore

/// Owns the data file, recomputes the projection on every change and saves shortly after.
@MainActor @Observable
final class Store {
    var data: AppData {
        didSet {
            now.dataChanged(); recompute(); scheduleSave()
            // Something else changed the data since the banner's change: the words stay, without the Undo.
            if let last = lastChange, !last.undo.isSafe(on: data) { message = last.text }
            // A switch turned on some other way answers the app's question about it.
            if let settled = assistantAsking.settled(data.settings) { assistantAsking = settled }
        }
    }
    /// Counts changes to the data and to the banner, to tell whether anything else came between two of a run's changes.
    @ObservationIgnored private var now = RunMark()
    /// One assistant's changes while its banner is still up and nothing else has touched the data: Undo takes back the
    /// whole run, so several in a row (three bills marked paid) aren't left half undone.
    @ObservationIgnored private var assistantRun: (before: AppData, count: Int, mark: RunMark, who: String?)?
    /// Typing in Settings › Categories' Monthly budget field while nothing else touches the data (`planFromThisMonth`).
    @ObservationIgnored private var settingsPlanRun: PlanTyping?
    private(set) var projection: Projection
    /// How up to date each account's statements are, oldest first.
    private(set) var freshness: [AccountFreshness]
    /// What the menu bar shows: Budget's figure until payday.
    private(set) var safeToSpend: SafeToSpend
    /// Overview's payday check-in, until it's done for the latest payday.
    private(set) var checkIn: PaydayCheckIn?
    /// The latest payday whose check-in is done. Kept on this Mac for each profile, not in the data file; a test copy
    /// shares this Mac's settings, so it keeps it in memory only.
    var checkInHandled: Day? {
        didSet {
            if !Store.isTestCopy { UserDefaults.standard.set(checkInHandled?.description, forKey: checkInKey) }
            checkIn = PaydayCheckIn.now(data, projection: projection, today: today, handled: checkInHandled)
        }
    }
    private var checkInKey: String { "checkIn.handledPayDate.\(profile?.id ?? "default")" }
    private(set) var today: Day
    var message: String? {
        didSet { undoAction = nil; lastChange = nil; now.bannerSet(shown: message != nil, wasShown: oldValue != nil) }
    }
    /// Offered as Undo in the banner, for the change the message describes.
    private(set) var undoAction: (() -> Void)?
    /// The change in the banner when its Undo puts all the data back, and what the banner says without that Undo.
    @ObservationIgnored private var lastChange: (undo: DataUndo, text: String)?

    /// `undo` must take back only its own change, whatever has happened since. One that puts all the data back goes
    /// through `notify(_:undoingTo:)`.
    func notify(_ text: String, undo: (() -> Void)? = nil) {
        message = text
        undoAction = undo
    }

    /// Says what a change that's just been made did, with an Undo that puts the data back as it was `before`. Undo is
    /// offered only until something else changes the data, by the person or not, so it never takes that back too.
    /// `undoNote` is shown under the text for as long as Undo is.
    func notify(_ text: String, undoingTo before: AppData, undoNote: String? = nil, alsoUndo: (() -> Void)? = nil) {
        notify(undoNote.map { "\(text)\n\($0)" } ?? text) { [weak self] in
            self?.data = before
            alsoUndo?()
            self?.message = nil
        }
        lastChange = (DataUndo(before: before, after: data), text)
    }

    /// Changes the days off (the province, a holiday's boxes) so that payments already dealt with keep up with the
    /// dates they move (#147), and says what moved, with Undo.
    func changeDaysOff(_ change: (inout FinanceCore.Settings) -> Void) {
        let before = data
        let moves = data.changeDaysOff(today: today, change)
        if let text = data.text(for: moves) { notify(text, undoingTo: before) }
    }
    var lastImport: ImportOutcome?
    /// Files dropped or chosen whose amounts' direction you're asked about, one at a time, the first one showing.
    var signQuestions: [SignQuestion] = []
    /// What assistants looked at and changed, oldest first. Saved in the data file (`savedData`) but kept out of `data`,
    /// so putting the data back, as Undo does, never takes the history back with it.
    private(set) var assistantActivity: [AssistantActivity] = [] {
        didSet { if assistantActivity != oldValue { scheduleSave() } }
    }
    /// `data` as last read from or written to the file. A save while it's still the same changes only the history, so
    /// it leaves the backup as the version before the last real change.
    @ObservationIgnored private var lastSavedData: AppData?
    /// What's written to the data file and to copies of it: `data` with the assistant history.
    var savedData: AppData {
        var d = data
        d.assistantActivity = assistantActivity.isEmpty ? nil : assistantActivity
        return d
    }

    /// Empties the assistant history, with Undo putting it back.
    func clearAssistantActivity() {
        let cleared = assistantActivity
        guard !cleared.isEmpty else { return }
        assistantActivity = []
        notify("Cleared the assistant history.") { [weak self] in
            guard let self else { return }
            assistantActivity = assistantActivity.restoring(cleared: cleared)
            message = nil
        }
    }
    /// Which assistants' connectors have reached the app lately (`AssistantPresence`).
    var assistantPresence = AssistantPresence()
    /// What the app is asking the person after an assistant was refused for want of a switch (`AssistantAsking`).
    var assistantAsking = AssistantAsking()
    /// Deletes an assistant asked for, waiting for the person to say Delete or Keep (`AssistantConfirm`).
    var assistantConfirms: [AssistantConfirm] = []
    /// Wealthsimple sign-in and sync.
    @ObservationIgnored let wealthsimple: WealthsimpleModel
    /// The profile that's open; a test copy (FINANCES_DATA) has none.
    @ObservationIgnored let profile: Profile?
    /// A test copy showing the made-up household, which it opens in place of its own file.
    var sampleInTestCopy = false
    /// The made-up household is on screen: it says so on every screen.
    var showingSample: Bool { profile?.demo == true || sampleInTestCopy }

    // Navigation, shared so any screen can send you somewhere specific.
    var screen: Screen = .overview
    /// Account shown in Cash flow; nil means the main chequing account.
    var cashFlowAccount: UUID?
    /// Cash flow shows what's recorded in every account together, rather than one account.
    var cashFlowAll = false
    /// Rule to select when Recurring opens.
    var focusRule: UUID?
    /// The job to show when Pay opens, by its deposit item.
    var focusJob: UUID?
    var showImporter = false
    /// Account to expand when Settings opens.
    var focusAccount: UUID?
    /// The Settings group on screen, and the one Settings opens on next time. Stored on this Mac only.
    var settingsGroup = SettingsGroup(saved: Store.isTestCopy ? nil : UserDefaults.standard.string(forKey: Store.settingsGroupKey)) {
        didSet { if !Store.isTestCopy { UserDefaults.standard.set(settingsGroup.rawValue, forKey: Store.settingsGroupKey) } }
    }
    static let settingsGroupKey = "settingsGroup"
    /// The section of Settings to bring into view when it next shows.
    var focusSettings: SettingsPlace?
    /// Open Build my budget when the Budget screen next shows: the first-run setup was left that way.
    var buildBudget = false
    /// The month the Budget screen opens on when it first shows, for a test copy opened with FINANCES_MONTH.
    var budgetMonth: Day?
    /// Open the Budget on Until payday when it first shows, for a test copy opened with FINANCES_BUDGET=payday.
    var budgetUntilPayday = false
    /// The category to open when Settings › Categories shows.
    var focusCategory: UUID?
    /// Put the keyboard in Import's To review queue when it next shows: Overview's card was used.
    var focusReview = false

    /// The day Calendar shows (today when nil), and whether it shows that day, its week or its month.
    var snapshotDay: Day?
    var snapshotSpan = CalendarSpan.day

    /// Opens Calendar on a day: by itself, or in its week or month.
    func openDay(_ d: Day, span: CalendarSpan? = nil) {
        snapshotDay = d
        if let span { snapshotSpan = span }
        screen = .day
    }

    /// The first day of the week on this Mac, 1 for Monday through 7 for Sunday.
    var firstWeekday: Int { let f = Calendar.current.firstWeekday; return f == 1 ? 7 : f - 1 }

    /// A day, week or month at a glance. The regular forecast covers the next year; past that the long one is used.
    func snapshot(from start: Day, through end: Day) -> PeriodSnapshot {
        SnapshotEngine.snapshot(data, end <= projection.through ? projection : longRange, from: start, through: end)
    }
    /// The last day there's a forecast for.
    var forecastEnd: Day { projection.today.adding(months: longRangeMonths) }
    /// How far the long forecast runs: to the end of your retirement plan when there is one, and at least twenty years.
    /// One forecast, so the calendar, Long term and Retirement all read the same one.
    var longRangeMonths: Int {
        let least = Store.longRangeYears * 12
        return data.resolvedRetirement.map { max(least, data.retirementProjectionMonths($0, today: today)) } ?? least
    }

    func openAccountSettings(_ account: UUID) {
        focusAccount = account
        openSettings(.accountRate)
        // The account's own row is what comes into view, not the top of the list.
        focusSettings = nil
    }

    /// Opens Settings on the section a link is for. `open(.settings)` opens it on the group last looked at.
    func openSettings(_ link: LinkToSettings) { showSettings(link.place) }

    private func showSettings(_ place: SettingsPlace) {
        settingsGroup = place.group
        focusSettings = place
        screen = .settings
    }
    /// The transaction sheet, when open.
    var entry: EntryDraft?
    /// What's typed in the search for a transaction (⌘F) while it's open; nil when it's closed.
    var findQuery: String?
    /// A sheet is up over the window, which the search would open underneath, out of reach.
    var sheetUp: Bool { entry != nil || moving != nil || balanceFor != nil || downloadPageFor != nil }

    /// Opens the search for a transaction, unless the window has a sheet up (also one a screen opened itself).
    func openFind() {
        guard !screensAway, !sheetUp, NSApp.keyWindow?.attachedSheet == nil else { return }
        findQuery = findQuery ?? ""
    }
    /// The scheduled payment being moved to another day, when its sheet is open.
    var moving: ProjectedItem?
    /// The balance sheet, when open.
    var balanceFor: BalanceRequest?
    /// The sheet asking for an account's download page, when open.
    var downloadPageFor: DownloadPageRequest?

    /// Keeps an account's download page (an https link, from `Account.checkDownloadPage`), or clears it.
    func setDownloadPage(_ id: UUID, to url: URL?) {
        guard let i = data.accounts.firstIndex(where: { $0.id == id }), data.accounts[i].downloadPage != url?.absoluteString else { return }
        data.accounts[i].downloadPage = url?.absoluteString
    }

    /// Opens an account's download page in the browser. Financy never fetches it itself.
    func openDownloadPage(_ id: UUID) {
        guard let url = data.account(id)?.downloadURL else { return }
        NSWorkspace.shared.open(url)
    }

    func open(_ s: Screen, account: UUID? = nil, rule: UUID? = nil) {
        if let account { cashFlowAccount = account } else if s == .cashFlow { cashFlowAccount = nil }
        if s == .cashFlow { cashFlowAll = false }
        if s == .pay { focusJob = rule } else if let rule { focusRule = rule }
        screen = s
    }

    /// System, light or dark. Stored on this Mac only.
    var appearance: Appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system {
        didSet {
            if !Store.isTestCopy { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") }
            appearance.apply()
        }
    }

    /// Picking a category for an imported transaction makes a rule for its payee (`AppData.learnRules`). On unless
    /// turned off on Import; stored on this Mac only, so the data file stays as it is.
    var learnsRules: Bool = UserDefaults.standard.object(forKey: "learnRules") as? Bool ?? true {
        didSet { if !Store.isTestCopy { UserDefaults.standard.set(learnsRules, forKey: "learnRules") } }
    }

    /// Whether the menu bar shows what's safe to spend. On unless turned off in Settings; stored on this Mac only. A
    /// test copy shares this Mac's setting, so it never changes it and shows the figure only when FINANCES_MENU_BAR=1.
    var showsMenuBar: Bool = UserDefaults.standard.object(forKey: Store.menuBarKey) as? Bool ?? true {
        didSet { if !Store.isTestCopy { UserDefaults.standard.set(showsMenuBar, forKey: Store.menuBarKey) } }
    }
    static let menuBarKey = "showMenuBarFigure"

    /// The sidebar's screens in the order picked, and the hidden ones. Stored on this Mac only. A test copy starts
    /// from FINANCES_SCREEN_ORDER and FINANCES_SCREENS_HIDDEN (ids, comma-separated) and never saves.
    var screenOrder: ScreenOrder = Store.savedScreenOrder() {
        didSet {
            guard !Store.isTestCopy else { return }
            UserDefaults.standard.set(screenOrder.order, forKey: Store.screenOrderKey)
            UserDefaults.standard.set(screenOrder.hiddenInOrder, forKey: Store.screensHiddenKey)
        }
    }
    static let screenOrderKey = "sidebarScreenOrder"
    static let screensHiddenKey = "sidebarScreensHidden"
    private static func savedScreenOrder() -> ScreenOrder {
        let env = ProcessInfo.processInfo.environment
        let defaults = UserDefaults.standard
        let usual = Screen.movable.map(\.rawValue)
        // A saved order fits new screens in beside their neighbours; a test copy's list goes first, the rest after it.
        let order = isTestCopy ? env["FINANCES_SCREEN_ORDER"].map { ScreenOrder.leading(ScreenOrder.ids($0), usual: usual) }
            : defaults.stringArray(forKey: screenOrderKey)
        let hidden = isTestCopy ? env["FINANCES_SCREENS_HIDDEN"].map(ScreenOrder.ids) : defaults.stringArray(forKey: screensHiddenKey)
        return ScreenOrder(usual: usual, saved: order ?? [], hidden: hidden ?? [])
    }
    /// The sidebar's screens above Settings, in order.
    var sidebarScreens: [Screen] { screenOrder.shown.compactMap(Screen.init(rawValue:)) }
    /// The View menu's screens: the sidebar's, then the hidden ones.
    var menuScreens: [Screen] { screenOrder.menu.compactMap(Screen.init(rawValue:)) }
    /// Brings back the sidebar's usual order, every hidden screen, and the account groups open in their usual order
    /// (Settings › Sidebar).
    func resetSidebar() { screenOrder.reset(); groupLayout = .usual }
    /// Nothing in the sidebar moved, hidden or folded, so there's nothing to reset.
    var sidebarIsUsual: Bool { screenOrder.isUsual && groupLayout.isUsual }
    /// The menu bar item is up: the setting, or for a test copy only FINANCES_MENU_BAR=1; never while the data file
    /// is refused or being set up, when there's no figure to show.
    var menuBarShown: Bool { Store.menuBarWanted(showsMenuBar) && !screensAway }
    static func menuBarWanted(_ setting: Bool) -> Bool {
        !Store.isTestCopy ? setting : ProcessInfo.processInfo.environment["FINANCES_MENU_BAR"] == "1"
    }
    /// The Mac's setting as saved, for the app to stay open with no window while the menu bar item is up.
    static var menuBarWantedSaved: Bool {
        menuBarWanted(UserDefaults.standard.object(forKey: menuBarKey) as? Bool ?? true)
    }

    /// How the sidebar's account groups are arranged: their order, and which are folded. Kept on this Mac only, so
    /// the data file stays as it is. A test copy never saves it, and starts from FINANCES_GROUPS and FINANCES_FOLDED.
    var groupLayout: AccountGroupLayout = Store.savedGroupLayout {
        didSet {
            guard !Store.isTestCopy else { return }
            UserDefaults.standard.set(groupLayout.savedOrder, forKey: Store.groupOrderKey)
            UserDefaults.standard.set(groupLayout.savedFolded, forKey: Store.groupsFoldedKey)
        }
    }
    static let groupOrderKey = "sidebarGroupOrder"
    static let groupsFoldedKey = "sidebarGroupsFolded"
    static var savedGroupLayout: AccountGroupLayout {
        guard !isTestCopy else {
            let env = ProcessInfo.processInfo.environment
            func names(_ key: String) -> [String] { (env[key] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            return AccountGroupLayout(saved: names("FINANCES_GROUPS"), folded: names("FINANCES_FOLDED"))
        }
        return AccountGroupLayout(saved: UserDefaults.standard.stringArray(forKey: groupOrderKey) ?? [],
                                  folded: UserDefaults.standard.stringArray(forKey: groupsFoldedKey) ?? [])
    }

    /// Rules offered after a payee was renamed, newest first, under Suggested rules on Import. Kept in memory only, so
    /// they're gone when the app quits; the data file stays as it is.
    var renameSuggestions: [RenameSuggestion] = []

    /// For test copies: renames the newest imported transaction with this payee through the sheet's own save.
    private func rename(_ payee: String, to name: String) {
        guard let t = data.transactions.filter({ $0.payee == payee && !$0.isManual }).max(by: { $0.date < $1.date }),
              let o = Manual.opened(t.id, in: data) else { return }
        var draft = EntryDraft(mode: .edit(t), opened: o)
        draft.payee = name
        save(draft)
    }

    /// Makes a suggested rule and renames the transactions picked, with Undo. The suggestion is kept: it no longer fits
    /// once the rule is there, so it shows again only when Undo takes the rule away.
    func apply(_ s: RenameSuggestion, renaming picked: Set<UUID>) {
        let before = data
        var copy = data
        let naming = copy.ruleToName(s) != nil
        guard let renamed = copy.apply(s, renaming: picked) else { return }
        data = copy
        let others = renamed == 0 ? "" : " Renamed \(renamed) more transaction\(renamed == 1 ? "" : "s") too."
        notify("“\(s.bankWords)” will be called \(s.name) on every import"
               + (naming ? ", by the rule that already files it." : ".") + others, undoingTo: before)
    }

    /// What the banner adds when filing made rules: that those payees file themselves from now on.
    func learnedNote(_ l: LearnedRules, payee: String?) -> String {
        guard !l.isEmpty else { return "" }
        let n = l.rules.count
        var s = n > 1 ? " \(n) of these payees will go there on their own from now on."
            : " \(payee ?? "One of these payees") will go there on its own from now on."
        if l.filed > 0 { s += " \(l.filed) more waiting went there too." }
        return s
    }

    /// A profile that's just been made is waiting for the first-run setup, which is shown in place of the app.
    var settingUp: Bool { data.settings.setupPending == true }
    /// For a test copy that opens on the setup: the files to drop into it (FINANCES_IMPORT) and the step to open
    /// on (FINANCES_SETUP=accounts, regular, forecast…).
    @ObservationIgnored private(set) var setupLaunch: (files: [URL], step: String?) = ([], nil)

    @ObservationIgnored private let file: DataFile
    /// Where the data file would be on this Mac: the documents, the Inbox and the assistant's socket are beside it,
    /// also when the file itself is kept in a folder the person picked.
    @ObservationIgnored let home: URL
    /// Why the data file wasn't read, when it wasn't: the app then shows only that (`RefusedFileView`), saves nothing
    /// to the file (`DataFile` refuses it too), and doesn't start the Inbox, the Wealthsimple sync or recording due
    /// items. An assistant's tool calls are answered with the reason. Set later too, when the file is opened again and
    /// someone else left it in a state this app can't read.
    private(set) var refusal: DataFileRefusal?
    /// The app's screens are away: the first-run setup or the refused file is shown in their place.
    var screensAway: Bool { settingUp || refusal != nil }
    @ObservationIgnored private var socket: Int32?
    /// Inbox files that couldn't be moved out after importing, so they aren't imported again.
    @ObservationIgnored private var inboxHandled: Set<String> = []
    /// The Downloads files looked at while `importFromDownloads` is on.
    @ObservationIgnored private lazy var downloadsWatch = DownloadsWatch(
        undone: Set(undoneDownloadsKey.flatMap { UserDefaults.standard.stringArray(forKey: $0) } ?? []))
    @ObservationIgnored var documents: BillDocuments { BillDocuments(dataFile: home) }
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// A change here that isn't in the file yet: the file isn't opened again on its own while there is one.
    @ObservationIgnored private var unsaved = false
    /// The data is being set from the file, so there's nothing to save.
    @ObservationIgnored private var openingFile = false

    /// For trying the app out: FINANCES_DATA points at another data file and FINANCES_TODAY (yyyy-mm-dd) sets the date.
    static let testFile: URL? = ProcessInfo.processInfo.environment["FINANCES_DATA"].map { URL(fileURLWithPath: $0) }
    /// A test copy: on its own data file, or on its own profiles folder (FINANCES_PROFILES, for trying where a
    /// household's file is kept). Either way it leaves your settings, sign-ins and Wealthsimple alone.
    static let isTestCopy = testFile != nil || ProcessInfo.processInfo.environment["FINANCES_PROFILES"] != nil
    static func currentDay() -> Day {
        ProcessInfo.processInfo.environment["FINANCES_TODAY"].flatMap { Day(iso: $0) } ?? Day.today()
    }

    init(file: DataFile? = nil) {
        let profile = Store.testFile == nil ? ProfileStore.standard.current : nil
        let file = file ?? Store.testFile.map { DataFile(url: $0) }
            ?? profile.map { ProfileStore.standard.dataFile($0.id) } ?? DataFile()
        self.file = file
        self.home = Store.testFile ?? profile.map { ProfileStore.standard.localDataURL($0.id) } ?? file.url
        self.profile = profile
        // A test copy on its own profiles (FINANCES_PROFILES) never reaches your Wealthsimple sign-in.
        wealthsimple = WealthsimpleModel(keychainAccount: ProfileStore.keychainAccount(Store.isTestCopy ? "test" : profile?.id ?? "test"))
        let today = Store.currentDay()
        self.today = today
        var loaded: AppData
        var refusal: DataFileRefusal?
        // Read even when there's no file, so a file made somewhere else before the first save isn't saved over.
        do { loaded = try file.load() } catch let refused as DataFileRefusal {
            // Nothing of it is shown or kept: the app says why and saves nothing (`RefusedFileView`).
            loaded = Store.startingData(profile, today: today)
            refusal = refused
        } catch {
            // No file (`load` refuses any file that's there and can't be read).
            loaded = Store.startingData(profile, today: today)
            // Someone's first time in this profile: it's set up from their statements before anything else.
            // (A test copy can go straight in with FINANCES_SETUP=skip.)
            if profile?.demo != true, ProcessInfo.processInfo.environment["FINANCES_SETUP"] != "skip" {
                loaded.awaitSetup(timeZone: TimeZone.current.identifier)
            }
        }
        // Bill estimates are worked out again and an older file is brought up to date. It's saved straight away,
        // so anything the migration created keeps the same id next time; the original is kept as the backup.
        if refusal == nil, loaded.bringUpToDate(today: today), file.exists { try? file.save(loaded) }
        self.refusal = refusal
        self.assistantActivity = loaded.assistantActivity ?? []
        loaded.assistantActivity = nil
        self.data = loaded
        self.lastSavedData = loaded
        let projection = ProjectionEngine.project(loaded, today: today)
        let freshness = loaded.freshness(today: today)
        self.projection = projection
        self.freshness = freshness
        self.safeToSpend = SafeToSpend.now(loaded, projection: projection, freshness: freshness, today: today)
        let handled = !Store.isTestCopy
            ? UserDefaults.standard.string(forKey: "checkIn.handledPayDate.\(profile?.id ?? "default")").flatMap { Day(iso: $0) } : nil
        self.checkInHandled = handled
        self.checkIn = PaydayCheckIn.now(loaded, projection: projection, today: today, handled: handled)
        if !file.exists { try? file.save(loaded) }
        // Test copies can open on a screen and account: FINANCES_SCREEN=settings FINANCES_ACCOUNT="EQ".
        let env = ProcessInfo.processInfo.environment
        if Store.isTestCopy, let s = env["FINANCES_SCREEN"].flatMap(Screen.init(rawValue:)) {
            let account = loaded.accounts.first { $0.name == env["FINANCES_ACCOUNT"] }?.id
            screen = s
            if s == .settings { focusAccount = account } else { cashFlowAccount = account }
            // FINANCES_ACCOUNT=all is every account together on Cash flow.
            cashFlowAll = s == .cashFlow && env["FINANCES_ACCOUNT"] == "all"
        }
        // …and Settings on one of its sections: FINANCES_SETTINGS=holidays.
        if Store.isTestCopy, screen == .settings, let p = env["FINANCES_SETTINGS"].flatMap(SettingsPlace.init(rawValue:)) {
            showSettings(p)
        }
        // …and Scheduled on one item, by name: FINANCES_RULE="Gym membership".
        if Store.isTestCopy, let name = env["FINANCES_RULE"] { focusRule = loaded.rules.first { $0.name == name }?.id }
        // …and the Budget on another month: FINANCES_MONTH=2026-09.
        if Store.isTestCopy, let m = env["FINANCES_MONTH"].flatMap({ Day(iso: $0 + "-01") }) { budgetMonth = m }
        // …and the Budget on Until payday: FINANCES_BUDGET=payday.
        if Store.isTestCopy, env["FINANCES_BUDGET"] == "payday" { budgetUntilPayday = true }
        // …and import files at launch: FINANCES_IMPORT=/path/a.json:/path/b.csv.
        // While the setup is waiting they're dropped into it instead.
        let dropped = !Store.isTestCopy ? [] : (env["FINANCES_IMPORT"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        if settingUp {
            if Store.isTestCopy { setupLaunch = (dropped, env["FINANCES_SETUP"]) }
        } else if !dropped.isEmpty, refusal == nil {
            importFiles(dropped)
        }
        // …and have its data file saved somewhere else first, as a phone on the same file would, with the file at this
        // path: FINANCES_ELSEWHERE=/path/other.json. The app's next save then finds it changed.
        if Store.isTestCopy, refusal == nil, let other = env["FINANCES_ELSEWHERE"].map({ URL(fileURLWithPath: $0) }),
           let bytes = try? Data(contentsOf: other) { try? bytes.write(to: file.url, options: [.atomic]) }
        // …and have the transaction sheet open on the newest transaction with this payee: FINANCES_ENTRY="Costco".
        if Store.isTestCopy, refusal == nil, let payee = env["FINANCES_ENTRY"],
           let t = data.transactions.filter({ $0.payee == payee }).max(by: { $0.date < $1.date }) { edit(t.id) }
        // …and have the search for a transaction open with this typed in: FINANCES_FIND="cafe".
        if Store.isTestCopy, refusal == nil, let q = env["FINANCES_FIND"] { findQuery = q }
        // …and rename the newest imported payee with that name, as the transaction sheet does:
        // FINANCES_RENAME="Real Canadian Superstore=Superstore".
        if Store.isTestCopy, refusal == nil, let pair = env["FINANCES_RENAME"]?.split(separator: "=", maxSplits: 1),
           pair.count == 2 { rename(String(pair[0]), to: String(pair[1])) }
        appearance.apply()
        // An assistant still reaches the app on a refused file, to be told why it can't help.
        startAssistantSocket()
        guard refusal == nil else { return }
        autoRecordDue()
        // Files wait in the Inbox folder until the app opens a file it can read.
        startInbox()
        startDownloads()
        watchFile()
        saveOnQuit()
        // Wealthsimple balances and activity, if you're signed in and it's been a while. Not for test copies.
        if !Store.isTestCopy { Task { await wealthsimple.syncIfDue(self) } }
        // Record items when a new day starts, or when the Mac wakes on a later day.
        for name in [Notification.Name.NSCalendarDayChanged, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    // Something else may have changed the data on the new day first, and moved `today` on with it.
                    let day = Store.currentDay()
                    guard let self, day != self.today || (self.data.autoRecordedThrough.map { $0 < day } ?? false) else { return }
                    self.recompute()
                    self.autoRecordDue()
                }
            }
        }
    }

    @ObservationIgnored private var autoRecording = false

    /// Records the scheduled items you've set to record themselves, once they're due, and what came due while the app
    /// wasn't open.
    func autoRecordDue() {
        guard !autoRecording, refusal == nil else { return }
        autoRecording = true
        defer { autoRecording = false }
        var copy = data
        let done = Manual.recordDue(in: &copy, today: today)
        // Kept even when nothing was due: it's how the app knows next time when it was last open.
        guard !done.isEmpty || copy.autoRecordedThrough != data.autoRecordedThrough else { return }
        data = copy
        guard !done.isEmpty else { return }
        let list = done.prefix(3).map { "\($0.name) \(Money.format($0.amount, sign: true))" }.joined(separator: ", ")
        notify("Recorded automatically: \(list)\(done.count > 3 ? " and \(done.count - 3) more" : ""). You can edit or delete them in Cash flow.")
    }

    var dataFileURL: URL { file.url }
    /// The folder picked for this household's file; nil when it's kept on this Mac (`FileFolderRow`).
    var keptIn: URL? { profile?.fileFolder.map { URL(fileURLWithPath: $0, isDirectory: true) } }

    /// Goes up every time the data changes, for views that keep something worked out from it.
    @ObservationIgnored private(set) var revision = 0

    func recompute() {
        revision += 1
        today = Store.currentDay()
        projection = ProjectionEngine.project(data, today: today)
        freshness = data.freshness(today: today)
        safeToSpend = SafeToSpend.now(data, projection: projection, freshness: freshness, today: today)
        checkIn = PaydayCheckIn.now(data, projection: projection, today: today, handled: checkInHandled)
        longRangeCache = nil
        rangeCache = [:]
        retirementCache = [:]
    }

    /// Which rates the forecast uses for interest and growth, kept with the data.
    var rateScenario: RateScenario {
        get { data.settings.rateScenario ?? .expected }
        set { data.settings.rateScenario = newValue == .expected ? nil : newValue }
    }

    /// The long-range forecast in another scenario, for showing the range.
    @ObservationIgnored private var rangeCache: [RateScenario: Projection] = [:]
    func longRange(_ s: RateScenario) -> Projection {
        if s == rateScenario { return longRange }
        if let p = rangeCache[s] { return p }
        let p = ProjectionEngine.project(data, today: today, months: longRangeMonths, scenario: s)
        rangeCache[s] = p
        return p
    }

    /// The forecast for the Retirement screen: the same as Long term's, run to a year past the day you'd retire.
    @ObservationIgnored private var retirementCache: [String: Projection] = [:]
    func retirementProjection(_ plan: RetirementPlan, _ s: RateScenario) -> Projection {
        _ = projection.today // so views reading this update when the data changes
        let months = data.retirementProjectionMonths(plan, today: today)
        // The same forecast as everywhere else, when it runs as far.
        if months == longRangeMonths, plan == data.resolvedRetirement { return longRange(s) }
        let key = "\(s.rawValue)|\(months)"
        if let p = retirementCache[key] { return p }
        let p = ProjectionEngine.project(data, today: today, months: months, scenario: s)
        retirementCache[key] = p
        return p
    }

    // MARK: Trying a change to the retirement plan

    /// Changes to the retirement plan you're trying out: what the plan and every recurring item's dates were before,
    /// to put back, and what was changed. The changes themselves are already in `data` (and saved), so nothing's lost
    /// if you leave it; this only keeps the way back.
    struct RetirementTrial {
        var plan: RetirementPlan?
        /// Every item as it was, so putting it back restores amounts and anything deleted too.
        var rules: [RecurringRule] = []
        /// Every transaction's tie to an item, so the ties a change cleared come back with the items.
        var links: [UUID: RuleLink] = [:]
        var changes: [String]
        /// Things that moved along with a change of yours, by name.
        var moved: [String]
    }
    private(set) var retirementTrial: RetirementTrial?
    @ObservationIgnored private var trialBefore: [RateScenario: RetirementForecast] = [:]

    /// Makes a change to the retirement plan (or to recurring items' dates) as something you're trying: the screen
    /// shows before and after, with Keep it and Put it back. `change` returns the names of anything it moved along.
    func tryRetirement(_ what: String, _ change: (inout AppData) -> [String]) {
        var copy = data
        let moved = change(&copy)
        guard copy.retirement != data.retirement || copy.rules != data.rules else { return }
        if retirementTrial == nil {
            trialBefore = [:]
            retirementTrial = RetirementTrial(plan: data.retirement, rules: data.rules, links: data.ruleLinks, changes: [], moved: [])
        }
        if retirementTrial?.changes.last != what { retirementTrial?.changes.append(what) }
        for name in moved where !(retirementTrial?.moved.contains(name) ?? true) { retirementTrial?.moved.append(name) }
        data = copy
    }

    func keepRetirementTrial() {
        retirementTrial = nil
        trialBefore = [:]
    }

    func undoRetirementTrial() {
        guard let t = retirementTrial else { return }
        retirementTrial = nil
        trialBefore = [:]
        data = restored(t)
    }

    private func restored(_ t: RetirementTrial) -> AppData {
        var copy = data
        copy.retirement = t.plan
        // Items added while trying go, items changed or deleted come back as they were, with their payments' ties.
        copy.replaceRules(t.rules, restoring: t.links)
        return copy
    }

    /// How the plan came out before the changes you're trying, in a scenario.
    func retirementBefore(_ s: RateScenario) -> RetirementForecast? {
        guard let t = retirementTrial else { return nil }
        if let f = trialBefore[s] { return f }
        let was = restored(t)
        guard let plan = was.resolvedRetirement else { return nil }
        let p = ProjectionEngine.project(was, today: today, months: was.retirementProjectionMonths(plan, today: today), scenario: s)
        let f = was.retirementForecast(plan, today: today, projection: p, scenario: s)
        trialBefore[s] = f
        return f
    }

    /// Which of the two retirement helpers is working something out ("spend" or "stop"), and what the last one found.
    private(set) var retirementHelper: String?
    var retirementHelperNote: String?

    /// Finds how much more you could spend with the money still lasting, and adds it as an expense you're trying.
    func findMostICanSpend() {
        guard retirementHelper == nil, let plan = data.resolvedRetirement else { return }
        let snapshot = data, day = today, s = rateScenario
        let to = plan.lifeExpectancy, returns = s.label.lowercased()
        retirementHelper = "spend"
        retirementHelperNote = nil
        Task {
            let room = await Task.detached(priority: .userInitiated) { snapshot.roomToSpend(today: day, scenario: s) }.value
            retirementHelper = nil
            // Something changed while it was working: the answer's for a plan that's gone.
            guard data.retirement == snapshot.retirement, data.rules == snapshot.rules else { return }
            guard let room else {
                retirementHelperNote = "As things are, your money doesn't last to \(to) with \(returns) returns, so there's no room to spend more. Something going out would have to end sooner, or more come in."
                return
            }
            guard room > 0, let rule = snapshot.extraSpending(room, plan: plan, today: day) else {
                retirementHelperNote = "You're at the most you can spend already: $50 a month more and the money runs out before \(to), with \(returns) returns."
                return
            }
            tryRetirement("what you spend") { d in d.rules.append(rule); return [] }
            retirementHelperNote = "You could spend \(Money.format(room, decimals: false)) a month more from \(rule.schedule.start.medium), in today's dollars, with the money lasting to \(to) on \(returns) returns. It's added as an Extra spending item for you to try: keep it or put it back."
        }
    }

    /// Finds the earliest age every job can end with the money still lasting, and sets it as a change you're trying.
    func findEarliestStop() {
        guard retirementHelper == nil, let plan = data.resolvedRetirement, !data.jobRuleIDs.isEmpty else { return }
        let snapshot = data, day = today, s = rateScenario
        let to = plan.lifeExpectancy, returns = s.label.lowercased()
        let current = data.lastDayOfWork.map { plan.endAge(of: $0) }
        retirementHelper = "stop"
        retirementHelperNote = nil
        Task {
            let age = await Task.detached(priority: .userInitiated) { snapshot.earliestStop(today: day, scenario: s) }.value
            retirementHelper = nil
            guard data.retirement == snapshot.retirement, data.rules == snapshot.rules else { return }
            guard let age else {
                retirementHelperNote = "Even with your jobs running to 75, your money doesn't last to \(to) with \(returns) returns. Something going out would have to come down first."
                return
            }
            if age == current {
                retirementHelperNote = "\(age) is the earliest your jobs can end already: a year sooner and the money runs out before \(to), with \(returns) returns."
                return
            }
            tryRetirement("when your jobs end") { $0.endJobs(byAge: age) }
            retirementHelperNote = "The earliest your jobs can end is \(age) (last day \(plan.lastDay(before: age).medium)), with the money lasting to \(to) on \(returns) returns. It's set for you to try: keep it or put it back."
        }
    }

    /// Twenty years ahead, worked out only when the Long term screen asks for it.
    @ObservationIgnored private var longRangeCache: Projection?
    static let longRangeYears = 20
    var longRange: Projection {
        _ = projection.today // so views reading this update when the data changes
        if let p = longRangeCache { return p }
        let p = ProjectionEngine.project(data, today: today, months: longRangeMonths)
        longRangeCache = p
        return p
    }

    private func scheduleSave() {
        guard !openingFile else { return }
        saveTask?.cancel()
        guard refusal == nil else { return }
        unsaved = true
        let snapshot = savedData, written = data, keepBackup = data == lastSavedData
        let file = self.file
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do { try file.save(snapshot, keepBackup: keepBackup); self?.unsaved = false; self?.lastSavedData = written }
            catch { self?.saveFailed(error) }
        }
    }

    /// A save that didn't go to the file. One refused because the file was changed somewhere else opens those changes
    /// and says where what was done here is kept. An open transaction sheet is closed: it was started on the older data.
    private func saveFailed(_ error: Error) {
        guard let changed = error as? ChangedElsewhere else { message = "Couldn't save: \(error.localizedDescription)"; return }
        unsaved = false
        let sheetOpen = entry != nil
        // Gone since: what's here stays shown, and so does the sheet. Refused: the file's screen takes their place.
        let opened = openFile(), closed = sheetOpen && entry == nil
        if opened { notify(changed.notice(closedTransaction: closed)) }
        else { message = changed.notice(opened: false, closedTransaction: closed) }
    }

    /// Opens the data file again, as saved somewhere else, in place of what's shown; false when it couldn't. Undo is
    /// dropped and a transaction sheet closed unsaved: both were started on what was here, and would go over those changes.
    @discardableResult
    private func openFile() -> Bool {
        saveTask?.cancel()
        do {
            var loaded = try file.load()
            let migrated = loaded.bringUpToDate(today: today)
            openingFile = true
            // The file's assistant history, when it has one, takes the place of this one's (`assistantActivity`).
            if let a = loaded.assistantActivity { assistantActivity = a }
            loaded.assistantActivity = nil
            entry = nil
            data = loaded
            // A migrated file is saved below with its backup: it isn't what the file holds.
            lastSavedData = migrated ? nil : loaded
            openingFile = false
            undoAction = nil; lastChange = nil; assistantRun = nil; settingsPlanRun = nil
            retirementTrial = nil; trialBefore = [:]
            if migrated { saveNow() }
            return true
        } catch let refused as DataFileRefusal {
            entry = nil
            refusal = refused
        } catch {
            // Gone since: it's made again from what's here on the next save.
        }
        return false
    }

    /// Writes a save still waiting when the app quits: a change, or an assistant's look or a Clear made just before.
    private func saveOnQuit() {
        let quit = NSApplication.willTerminateNotification
        NotificationCenter.default.addObserver(forName: quit, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.unsaved == true { self?.saveNow() } }
        }
    }

    /// Opens the file again when it was saved somewhere else and nothing here is waiting to be saved: when the app
    /// comes to the front, and every few seconds while it's there.
    private func watchFile() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openFileIfChanged() }
        }
        Timer.scheduledTimer(withTimeInterval: Store.fileCheckSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if NSApp.isActive { self?.openFileIfChanged() } }
        }
    }

    /// Not while something is being edited in a sheet, a dialog or a text field: what's typed there was started on the
    /// data shown, and a field puts its text back when it's left.
    private func openFileIfChanged() {
        let editing = entry != nil || NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
            || NSApp.keyWindow?.firstResponder is NSText
        guard !unsaved, !editing, refusal == nil, file.changedElsewhere else { return }
        openFile()
    }
    static let fileCheckSeconds: TimeInterval = 5

    /// What a profile starts from: a demo the demo household, any other an empty file.
    static func startingData(_ p: Profile?, today: Day) -> AppData {
        p?.demo == true ? Demo.make(today: today) : Seed.blank(today: today)
    }
    func startingData() -> AppData { Store.startingData(profile, today: today) }

    /// Saves now. False when the file was changed somewhere else and was opened in place of this data, which is kept in
    /// a copy: a banner or Undo for the change would then be about data that's no longer shown.
    @discardableResult
    /// `strict`: false on any failure, for a step that reads the file from disk next (moving it), not only when it was
    /// changed somewhere else.
    func saveNow(strict: Bool = false) -> Bool {
        saveTask?.cancel()
        guard refusal == nil else { return true }
        do { try file.save(savedData, keepBackup: data == lastSavedData); unsaved = false; lastSavedData = data } catch {
            saveFailed(error)
            return !strict && !(error is ChangedElsewhere)
        }
        return true
    }

    // MARK: Import

    func importFiles(_ urls: [URL]) {
        var notes: [String] = []
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            notes.append(importFile(url, asking: true).note)
        }
        message = notes.joined(separator: "\n")
    }

    /// A statement file waiting for you to say which way its amounts go (`ImportError.whichWayIn`).
    struct SignQuestion: Identifiable {
        let id = UUID()
        let fileName: String
        let text: String
    }

    /// Imports a file `signQuestions` asked about, its positive amounts read as money in or as money out; nil leaves
    /// it unread. Either way the next question shows.
    func answerSign(_ q: SignQuestion, moneyIn: Bool?) {
        signQuestions.removeAll { $0.id == q.id }
        guard let moneyIn else { message = "\(q.fileName) wasn't read."; return }
        do {
            message = try importStatementText(q.text, fileName: q.fileName, positiveIsMoneyIn: moneyIn)
        } catch {
            data.imports.insert(ImportRecord(fileName: q.fileName, problem: error.localizedDescription), at: 0)
            message = "\(q.fileName): \(error.localizedDescription)"
        }
    }

    /// Imports one statement, receipt or bill file. Returns whether it worked and what happened. `asking`: a file that
    /// doesn't say which way its amounts go waits in `signQuestions` for you to say, rather than being refused.
    func importFile(_ url: URL, asking: Bool = false) -> (ok: Bool, note: String) {
        do {
            let raw = try Data(contentsOf: url)
            if Receipts.isReceipt(raw) {
                let r = try Receipts.read(raw)
                var copy = data
                let outcome = copy.addReceipt(r, fileName: url.lastPathComponent)
                data = copy
                let what = "\(url.lastPathComponent): receipt from \(r.store), \(Money.format(r.totalCents)) on \(r.date.medium)"
                switch outcome {
                case .matched(let id): return (true, "\(what), matched to \(data.transactions.first { $0.id == id }.map { "\($0.payee) on \($0.date.medium)" } ?? "a transaction") and split into \(r.lines.count) lines")
                case .waiting: return (true, "\(what). It's waiting for the statement with that purchase.")
                case .updated: return (true, "\(what), read before: updated.")
                }
            }
            if BillFiles.isBill(raw) {
                let b = try BillFiles.read(raw)
                var copy = data
                let f = try copy.fileBill(b)
                data = copy
                var s = "\(url.lastPathComponent): \(f.ruleName) bill of \(Money.format(b.totalCents)) dated \(b.date.medium)\(f.replaced ? ", replacing the copy with that date" : "")"
                if !f.unlinked.isEmpty { s += ". Not on the template: \(f.unlinked.joined(separator: ", "))" }
                return (true, s)
            }
            guard let text = BankFormats.text(from: raw) else {
                throw ImportError.unrecognized("It isn't a text file.")
            }
            do {
                return (true, try importStatementText(text, fileName: url.lastPathComponent))
            } catch ImportError.whichWayIn where asking {
                signQuestions.append(SignQuestion(fileName: url.lastPathComponent, text: text))
                return (false, "\(url.lastPathComponent): waiting for you to say which way its amounts go.")
            }
        } catch {
            data.imports.insert(ImportRecord(fileName: url.lastPathComponent, problem: error.localizedDescription), at: 0)
            return (false, "\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// Imports a bank statement's text and says what happened.
    private func importStatementText(_ text: String, fileName: String, positiveIsMoneyIn: Bool? = nil) throws -> String {
        var copy = data
        let taken = try copy.importStatement(text, fileName: fileName, today: today, positiveIsMoneyIn: positiveIsMoneyIn)
        data = copy
        lastImport = taken.outcome
        return Store.note(fileName: fileName, taken)
    }

    /// What a bank file's import did, as the banner says it.
    static func note(fileName: String, _ taken: StatementImport) -> String {
        let outcome = taken.outcome, made = taken.made
        var s = "\(fileName) (\(taken.format)): \(outcome.record.added) added"
        if !taken.into.isEmpty { s += " to \(taken.into.joined(separator: " and "))" }
        if !made.isEmpty { s += ", in the new account\(made.count == 1 ? "" : "s") \(made.joined(separator: " and "))" }
        if outcome.record.duplicates > 0 { s += ", \(outcome.record.duplicates) already here" }
        if outcome.record.matched > 0 { s += ", \(outcome.record.matched) matched scheduled items" }
        if outcome.record.needsReview > 0 { s += ", \(outcome.record.needsReview) need a look" }
        if let n = outcome.record.receiptsMatched { s += ", \(n) receipt\(n == 1 ? "" : "s") matched" }
        if !outcome.unknownAccounts.isEmpty { s += ". No account for: \(outcome.unknownAccounts.joined(separator: ", "))" }
        return s
    }

    // MARK: AI assistants

    /// Listens for financy-mcp, which relays an AI assistant's tool calls to the app (`AssistantSocket`).
    func startAssistantSocket() {
        let path = AssistantSocket.path(dataFile: home)
        do {
            socket = try AssistantSocket.listen(path) { [weak self] line in
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated { self?.answerAssistant(line) ?? Store.answer(false, "The Financy app is closing.") }
                }
            }
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self, let fd = self.socket { AssistantSocket.stop(fd, path: path) }
                }
            }
        } catch {
            message = "AI assistants can't reach the app: \(error.localizedDescription)"
        }
    }

    static func answer(_ ok: Bool, _ text: String) -> Data { AssistantRelay.answer(ok, text) }

    /// Imports the inbox now, when the app comes to the front, and every few seconds while it's open (`Inbox`).
    func startInbox() {
        importInbox()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.importInbox() }
        }
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.importInbox() }
        }
    }

    /// Looks at the Downloads folder now, when the app comes to the front, and every few seconds while it's open.
    func startDownloads() {
        importDownloads()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.importDownloads() }
        }
        Timer.scheduledTimer(withTimeInterval: Store.downloadsInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.importDownloads() }
        }
    }

    static let downloadsInterval: TimeInterval = 5

    /// Imports the Downloads files that match an account (`DownloadsFolder`), leaving every file where it is. One banner
    /// for all of them, with Undo. With the setting off the folder isn't looked at, and a test copy never looks at the
    /// real Downloads.
    func importDownloads() {
        let real = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard refusal == nil, !settingUp,
              let folder = DownloadsFolder.watched(data.settings, testCopy: Store.isTestCopy,
                                                   environment: ProcessInfo.processInfo.environment, downloads: real) else {
            downloadsWatch = DownloadsWatch(undone: downloadsWatch.undone)
            return
        }
        guard let files = folder.files() else { return }
        let wasUndone = downloadsWatch.undone
        let ready = downloadsWatch.ready(files, now: Date())
        if downloadsWatch.undone != wasUndone { keepUndoneDownloads() }
        guard !ready.isEmpty else { return }
        let before = data
        var copy = data, notes: [String] = [], last: ImportOutcome?, imported: [DownloadsFolder.Seen] = []
        for f in ready {
            guard let raw = try? Data(contentsOf: f.url), raw.count <= DownloadsFolder.largestFile,
                  let text = BankFormats.text(from: raw) else { continue }
            guard let taken = copy.importFromDownloads(text, fileName: f.url.lastPathComponent, today: today) else {
                if copy.downloadMatch(text) != nil { downloadsWatch.alreadyHere(f) }
                continue
            }
            notes.append(Store.note(fileName: f.url.lastPathComponent, taken))
            last = taken.outcome
            imported.append(f)
        }
        guard !notes.isEmpty else { return }
        data = copy
        lastImport = last
        // The banner first, so a failed save's message takes its place rather than being hidden by it.
        // An undone file stays out, after a restart too, until it's saved again.
        notify("From Downloads: " + notes.joined(separator: "\n"), undoingTo: before) { [weak self] in
            self?.downloadsWatch.undo(imported)
            self?.keepUndoneDownloads()
        }
        saveNow()
    }

    /// Where the Downloads files whose import was undone are kept: on this Mac, for this profile. A test copy keeps
    /// them in memory only.
    private var undoneDownloadsKey: String? {
        !Store.isTestCopy ? "downloads.undone.\(profile?.id ?? "default")" : nil
    }

    private func keepUndoneDownloads() {
        guard let key = undoneDownloadsKey else { return }
        UserDefaults.standard.set(downloadsWatch.undone.sorted(), forKey: key)
    }

    /// Imports what's waiting in the inbox, moving each file to Done or Failed with a note. One banner for all of
    /// them, with Undo.
    func importInbox() {
        guard refusal == nil else { return }
        let inbox = Inbox(dataFile: home)
        let files = inbox.pending().filter { !inboxHandled.contains($0.path) }
        guard !files.isEmpty else { return }
        let before = data
        var notes: [String] = []
        for f in files {
            let r = importFile(f)
            if !inbox.finish(f, ok: r.ok, note: r.note) { inboxHandled.insert(f.path) }
            notes.append(r.note)
        }
        guard saveNow() else { return }
        notify("From the Inbox folder: " + notes.joined(separator: "\n"), undoingTo: before)
    }

    /// Runs one request from an assistant's connector: the tool list, or a tool call. Changes go in like your own,
    /// with Undo in the banner, which names the assistant by the name its app gave (`AssistantClient`).
    func answerAssistant(_ line: Data) -> Data {
        let tool: String, args: [String: Any], relay: Int, who: String?
        switch AssistantRelay.parse(line) {
        case nil: return Store.answer(false, "The request couldn't be read.")
        case .outdated?: return AssistantRelay.outdatedAnswer()
        case let .list(_, client)?:
            assistantPresence.hear(AssistantClient.name(client), at: Date())
            return AssistantRelay.listAnswer()
        case let .tool(name, arguments, r, client)?: (tool, args, relay, who) = (name, arguments, r, AssistantClient.name(client))
        }
        assistantPresence.hear(who, at: Date())
        if let refusal {
            return AssistantRelay.answer(false, "\(refusal.localizedDescription) Financy is showing why in its window, and isn't reading or changing anything until it's opened on a file it can read.", relay: relay)
        }
        let before = data
        var copy = data
        do {
            // The app's own forecasts, so the assistant's figures are the ones on screen. The long one is only worked out
            // when a question reaches past the usual one.
            let forecast = AssistantForecast(near: projection, far: { [self] in MainActor.assumeIsolated { self.longRange } },
                                             retirement: { [self] plan, s in MainActor.assumeIsolated { self.retirementProjection(plan, s) } })
            let r = try copy.runAssistantTool(tool, args, today: today, documents: documents, forecast: forecast, client: who,
                                             learnRules: learnsRules)
            let dataChanged = copy != before
            if AssistantTools.readOnly.contains(tool) {
                assistantActivity.record(tool, by: who, result: r, dataChanged: false, at: Date())
            }
            if let c = r.confirm {
                // Asked in the app's own window; nothing changes until the person answers. A newer ask for the same
                // transaction takes the place of the earlier one.
                assistantConfirms.removeAll { $0.transactionID == c.transactionID }
                assistantConfirms.append(c)
                if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
                return AssistantRelay.answer(true, r.text, relay: relay)
            }
            if !AssistantTools.readOnly.contains(tool) {
                let running = assistantRun.flatMap { $0.mark == now && $0.who == who ? $0 : nil }
                data = copy
                guard saveNow() else {
                    return AssistantRelay.answer(false, "Not done: this data file was just changed somewhere else, so Financy opened "
                                                 + "those changes instead. Ask again to make the change on them.", relay: relay)
                }
                // Only once it's saved: a change turned away because the file changed elsewhere didn't happen.
                assistantActivity.record(tool, by: who, result: r, dataChanged: dataChanged, at: Date())
                if let b = r.banner(by: who) {
                    let start = running?.before ?? before, count = (running?.count ?? 0) + 1
                    notify(b, undoingTo: start,
                           undoNote: count == 1 ? nil : "Undo takes back all \(count) changes \(AssistantClient.inSentence(who)) just made.")
                    assistantRun = (start, count, now, who)
                } else if var run = running {
                    // Nothing to announce (it was already so): the run carries on.
                    run.mark = now.keepingBanner(of: run.mark)
                    assistantRun = run
                }
            }
            return AssistantRelay.answer(true, r.text, relay: relay)
        } catch let off as AssistantSwitchOff {
            // Refused as ever, and the person is asked here whether to turn the switch on, unless they said Not now
            // lately. A Dock bounce says so when Financy is behind the assistant's window.
            let outcome = assistantAsking.refused(tool, needing: off.which, by: who, at: Date())
            if outcome == .asking, !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
            return AssistantRelay.answer(false, "\(off.message) \(outcome.note)", relay: relay)
        } catch {
            return AssistantRelay.answer(false, error.localizedDescription, relay: relay)
        }
    }

    /// The person's answer to an assistant's delete: Delete, with Undo, or Keep.
    func answer(_ c: AssistantConfirm, delete: Bool) {
        assistantConfirms.removeAll { $0.id == c.id }
        guard delete else { return }
        let before = data
        var copy = data
        let what: String
        switch copy.confirmDelete(c) {
        case .deleted(let w): what = w
        case .gone:
            notify("That transaction isn't there any more, so nothing was deleted.")
            return
        case .changed:
            notify("That transaction changed after \(c.who ?? "your assistant") asked, so nothing was deleted. It can ask again.")
            return
        }
        data = copy
        if saveNow() { assistantActivity.record("delete_transaction", by: c.who, changed: true, at: Date()) }
        notify("Deleted \(what), as \(c.who ?? "your assistant") asked.", undoingTo: before)
    }

    /// The person's answer to the app's question about a switch: Turn On, with Undo, or Not now.
    func answer(_ ask: AssistantAsk, allow: Bool) {
        assistantAsking.answer(ask.which, allow: allow, at: Date())
        guard allow else { return }
        data.settings.allow(ask.which, true)
        notify("Turned on “\(ask.which.name)”. Let \(ask.who ?? "your assistant") know, and it can try again.") { [weak self] in
            self?.data.settings.allow(ask.which, false)
            self?.message = nil
        }
    }

    // MARK: Lookups

    var cashAccounts: [Account] { data.accounts.filter(\.kind.isCash) }
    var investmentAccounts: [Account] { data.accounts.filter { $0.kind == .investment } }
    var invested: Cents { investmentAccounts.reduce(0) { $0 + currentBalance($1) } }
    var assetAccounts: [Account] { data.accounts.filter(\.kind.isAsset) }

    /// Starts a monthly transfer into an account and opens it in Recurring to set the amount.
    func addContribution(to account: Account) {
        guard let from = mainAccount else { return }
        let r = RecurringRule(name: "\(account.name) contribution", direction: .transfer, amount: .fixed(0),
                              schedule: Schedule(.monthly(.day(1)), start: today), accountID: from.id, toAccountID: account.id)
        data.rules.append(r)
        open(.recurring, rule: r.id)
    }
    var mainAccount: Account? { data.accounts.first { $0.kind == .chequing } }

    /// Moves an account within its sidebar group, by drag or by Move up and Move down, with Undo.
    func moveAccount(_ id: UUID, toIndexInGroup index: Int) {
        moveAccount(id) { $0.moveAccount(id, toIndexInGroup: index) }
    }

    func moveAccount(_ id: UUID, _ move: AccountMove) {
        moveAccount(id) { $0.moveAccount(id, move) }
    }

    private func moveAccount(_ id: UUID, by change: (inout AppData) -> Bool) {
        guard let account = data.account(id) else { return }
        let before = data
        var copy = data
        guard change(&copy) else { return }
        let mainBefore = mainAccount?.id
        data = copy
        // The first chequing account is the one Overview follows, so a move that changes it says so.
        let main = mainAccount.flatMap { $0.id == mainBefore ? nil : $0 }
        notify("Moved \(account.name) in \(AccountGroup(account.kind).title)."
               + (main.map { " Overview now follows \($0.name), your first chequing account." } ?? ""), undoingTo: before)
    }

    /// An account's balance today: the forecast's at the end of today (`AppData.balanceToday`).
    func freshness(of id: UUID) -> AccountFreshness? { freshness.first { $0.accountID == id } }
    func currentBalance(_ a: Account) -> Cents { data.balanceToday(a, projection, today: today) }

    /// Sum of what's owed on cards, as a positive number.
    var cardsOwed: Cents { data.cardsOwed(projection, today: today) }
    var cashOnHand: Cents { data.cashOnHand(projection, today: today) }

    /// A binding to one item of a list in the data, looked up by id on every read and write.
    /// A binding that holds an array index crashes when the item is deleted while a view still shows it.
    func binding<T: Identifiable>(_ list: ReferenceWritableKeyPath<Store, [T]>, id: T.ID, fallback: T) -> Binding<T> {
        Binding(get: { self[keyPath: list].first { $0.id == id } ?? fallback },
                set: { v in if let j = self[keyPath: list].firstIndex(where: { $0.id == id }) { self[keyPath: list][j] = v } })
    }

    func accountName(_ id: UUID?) -> String { data.account(id)?.name ?? "—" }
    func categoryName(_ id: UUID?) -> String { data.category(id)?.name ?? "Uncategorized" }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "Match system"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    @MainActor func apply() {
        guard let app = NSApp else { return }
        switch self {
        case .system: app.appearance = nil
        case .light: app.appearance = NSAppearance(named: .aqua)
        case .dark: app.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

// MARK: - Categories

/// A category you can pick, labelled with its place in the tree.
struct CategoryChoice: Identifiable, Hashable {
    var id: UUID
    var label: String
}

/// The choices under one top-level category, for a menu section.
struct CategorySection: Identifiable {
    var id: UUID
    var title: String
    var choices: [CategoryChoice]
}

extension Store {
    /// Changes categories and keeps the tree consistent, with Undo when `message` is given.
    func editCategories(_ message: String? = nil, _ change: (inout AppData) -> Void) {
        let before = data
        var copy = data
        change(&copy)
        copy.normalizeCategories()
        data = copy
        if let message { notify(message, undoingTo: before) }
    }

    /// Settings › Categories' Monthly budget field plans the way the Budget does: from this month on, months before it
    /// keeping their plans, and a day-to-day category staying day to day. The field passes on each keystroke, so while
    /// nothing else changes the data, each one plans again from where the typing started: Undo takes back the whole
    /// amount typed, not its last digit, and an amount passed on the way to it changes nothing.
    func planFromThisMonth(_ id: UUID, base: Cents) {
        guard let c = data.category(id),
              var typing = PlanTyping.next(after: settingsPlanRun, now: now, category: id, base: base, data: data, today: today,
                                           followsBudget: projection.budgetSpending != nil) else { return }
        if typing.after != data { data = typing.after }
        if typing.after == typing.before {
            message = nil
        } else {
            let note = forecastSwitchNote(self, after: typing.after, followedBudget: typing.followedBudget)
            notify("Planned \(dollars(typing.amount)) for \(c.name) a month from \(today.monthName).\(note)", undoingTo: typing.before)
        }
        typing.mark = now
        settingsPlanRun = typing
    }

    /// Plans the check-in's extra as a transfer today, with Undo, which also brings the check-in back.
    func moveExtra(_ c: PaydayCheckIn, to: Account) {
        let before = data, handled = checkInHandled
        data.planExtraMove(c.extra, from: c.account.id, to: to.id, on: c.moveDay(to))
        checkInHandled = c.payday
        notify(c.movedBanner(to), undoingTo: before) { [weak self] in self?.checkInHandled = handled }
    }

    /// Done with this payday's check-in without moving anything: "Leave it", or hidden until the next payday.
    func finishCheckIn(_ c: PaydayCheckIn, saying: Bool) {
        checkInHandled = c.payday
        if saying { notify(c.leftBanner) }
    }

    /// Opens Import with the keyboard in its To review queue.
    func openReview() {
        focusReview = true
        open(.importRules)
    }

    /// Takes transactions off the To review queue as chosen, and says so with Undo.
    func review(_ ids: Set<UUID>, as choice: ReviewChoice) {
        if choice == .splitWithReceipt { return splitWithReceipts(ids) }
        let before = data
        let payee = ids.count == 1 ? data.transactions.first { ids.contains($0.id) }?.payee : nil
        let waiting = data.transactions.filter { ids.contains($0.id) && $0.isToReview }
        let byRules = waiting.filter(\.isFiledByRuleToReview).count
        let (count, learned) = data.review(ids, as: choice, learning: learnsRules)
        guard count > 0 else { return }
        let what = count == 1 ? (payee ?? "1 transaction") : "\(count) transactions"
        let text: String
        switch choice {
        case .category(let id):
            text = "Filed \(what) as \(data.category(id)?.name ?? "that category")." + learnedNote(learned, payee: count == 1 ? payee : nil)
        case .transfer: text = "Filed \(what) as \(count == 1 ? "a transfer" : "transfers") between your accounts."
        case .leaveAsIs where byRules == waiting.count: text = "Kept \(what) as your rules filed \(count == 1 ? "it" : "them")."
        case .leaveAsIs where byRules > 0:
            text = "Took \(what) off the list to review. The ones your rules filed keep their category."
        case .leaveAsIs: text = "Left \(what) without a category. \(count == 1 ? "It's" : "They're") off the list to review."
        case .splitWithReceipt: return
        }
        notify(text, undoingTo: before)
    }

    /// Keeps everything on the queue that a payee rule filed as it was filed, with Undo.
    func keepFiledByRules() {
        review(Set(data.transactions.filter(\.isFiledByRuleToReview).map(\.id)), as: .leaveAsIs)
    }

    /// Splits these queue rows by their receipts, and says so with Undo, which puts the receipts back to waiting too.
    /// Rows without a receipt are left as they are; with none at all, nothing happens.
    func splitWithReceipts(_ ids: Set<UUID>) {
        let before = data
        guard let summary = data.splitWithReceipts(ids) else { return }
        notify(summary.banner, undoingTo: before)
    }

    /// Opens Settings on the categories, with this one open if given.
    func openCategories(_ id: UUID? = nil) {
        focusCategory = id
        openSettings(.editCategories)
    }

    /// Menu sections for picking a category: one per top-level category, with the ones inside it.
    /// Archived categories are left out, except `keeping` (the current choice) so it still shows.
    func categorySections(keeping: UUID? = nil) -> [CategorySection] {
        let d = data
        func visible(_ c: FinanceCore.Category) -> Bool { !c.isArchived || c.id == keeping }
        return d.topCategories.compactMap { top in
            let inside = d.descendants(of: top.id).filter(visible)
            guard visible(top) || !inside.isEmpty else { return nil }
            var choices: [CategoryChoice] = []
            if visible(top) { choices.append(CategoryChoice(id: top.id, label: inside.isEmpty ? top.name : "\(top.name), general")) }
            for c in inside {
                let label = c.parentID == top.id ? c.name : d.path(of: c.id).components(separatedBy: " › ").dropFirst().joined(separator: " › ")
                choices.append(CategoryChoice(id: c.id, label: label))
            }
            return CategorySection(id: top.id, title: top.name, choices: choices)
        }
    }
}
