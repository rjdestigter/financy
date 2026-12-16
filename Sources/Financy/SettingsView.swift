import SwiftUI
import AppKit
import FinanceCore

/// Whether an AI app's connector is reaching the app, kept current as time passes: a connector checks in every
/// half minute, and counts as gone once it has missed two (`AssistantPresence`).
struct AssistantConnection: View {
    @Environment(Store.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let presence = store.assistantPresence
            let line = presence.line(at: context.date)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: line != nil ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(line != nil ? Palette.acc : Palette.faint).accessibilityHidden(true)
                Text(line ?? Self.gone(presence.last, now: context.date))
                    .font(Typo.secondary).foregroundStyle(line != nil ? Palette.ink : Palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    static func gone(_ last: (who: String?, date: Date)?, now: Date) -> String {
        guard let last else { return "No assistant is connected." }
        return "No assistant is connected. \(AssistantClient.subject(last.who)) was, \(last.date.formatted(.relative(presentation: .named)))."
    }
}

struct SettingsView: View {
    @Environment(Store.self) private var store
    private let yearState = State<Int>(initialValue: Day.today().year)
    private var year: Int { get { yearState.wrappedValue } nonmutating set { yearState.wrappedValue = newValue } }
    private let confirmResetState = State<Bool>(initialValue: false)
    private var confirmReset: Bool { get { confirmResetState.wrappedValue } nonmutating set { confirmResetState.wrappedValue = newValue } }

    var body: some View {
        @Bindable var store = store
        ScrollViewReader { proxy in
        Page(maxWidth: 960, spacing: 0) {
            SettingsSection(title: "Appearance", detail: "Match your Mac, or keep Financy light or dark.") {
                Picker("Appearance", selection: $store.appearance) {
                    ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            SettingsSection(title: "Menu bar",
                            detail: "What's yours to spend until payday, as Budget works it out, at the top of your screen. Anyone nearby can see it.") {
                Toggle("Show what's safe to spend in the menu bar", isOn: $store.showsMenuBar).toggleStyle(.checkbox).font(Typo.body)
            }
            SettingsSection(title: "Sidebar",
                            detail: "Drag a screen up or down the sidebar to move it, or right-click it to move or hide it. "
                                + "Hidden screens stay in the View menu. Drag a group of accounts by its heading to move it, "
                                + "or click the heading to fold it. Kept on this Mac only.") {
                SidebarSettings()
            }
            SettingsSection(title: "Province",
                            detail: "Where you live. It decides which days are holidays, and so when your pay and payments move, the provincial tax on your pay and in the retirement plan, and the province's benefit for seniors where it's built. Quebec's tax isn't built yet.") {
                province
            }
            SettingsSection(title: "Accounts",
                            detail: "Each balance is as of a date. Importing a statement keeps it current, so you rarely need to edit these.") {
                AccountsEditor()
            }
            SettingsSection(title: "Wealthsimple",
                            detail: "Keeps your Wealthsimple accounts' values and activity up to date, read-only, and gives the tax estimate your RRSP deposits and investment income.") {
                WealthsimpleSettings()
            }
            SettingsSection(title: "Categories",
                            detail: "How spending and income are filed and budgeted. Up to three levels, like Utilities › Electricity › Usage. Archive one you no longer use to keep its history.") {
                CategoriesEditor()
            }
            .id("categories")
            SettingsSection(title: "Alerts and projection",
                            detail: "Overview warns you when an account is projected to drop below its alert.") {
                alerts
            }
            SettingsSection(title: "Holidays",
                            detail: "The days off in \(store.data.settings.home.nameInASentence), statutory and federal. Banks decide when bills and mortgage payments move; payroll decides when your pay moves. Tick or untick a day to match your bank or employer.") {
                holidays
            }
            SettingsSection(title: AssistantTools.settingsSection,
                            detail: "An AI assistant you've connected (Claude, or any other that supports MCP) can add the receipts, bills and pay statements you give it. Seeing your money and making other changes are separate, and each is off until you turn it on. Both apply to every assistant you connect.") {
                assistants
            }
            .id("assistants")
            SettingsSection(title: "Your data", detail: (store.keptIn == nil ? "Stored only on this Mac. " : "Stored in a folder you chose. ") +
                            "Bank statements you import yourself; only Wealthsimple is read directly, when you've signed in.") {
                dataSection
            }
            SettingsSection(title: "About Financy", detail: "What its figures are, and aren't.", last: true) {
                about
            }
        }
        .onAppear { scrollToCategories(proxy); scrollToAssistants(proxy) }
        .onChange(of: store.focusCategories) { _, _ in scrollToCategories(proxy) }
        .onChange(of: store.focusAssistants) { _, _ in scrollToAssistants(proxy) }
        }
        .navigationTitle("Settings")
        .navigationSubtitle("")
    }

    func scrollToAssistants(_ proxy: ScrollViewProxy) {
        guard store.focusAssistants else { return }
        store.focusAssistants = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { withAnimation { proxy.scrollTo("assistants", anchor: .top) } }
    }

    func scrollToCategories(_ proxy: ScrollViewProxy) {
        guard store.focusCategories else { return }
        store.focusCategories = false
        // Wait for the page to lay out, or there's nothing to scroll to yet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { withAnimation { proxy.scrollTo("categories", anchor: .top) } }
    }

    // MARK: Alerts

    @ViewBuilder var alerts: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(store.data.accounts.enumerated()), id: \.element.id) { i, a in
                if a.kind == .chequing || a.kind == .savings {
                    let b = store.binding(\.data.accounts, id: a.id, fallback: a)
                    HStack(spacing: 12) {
                        Toggle(a.name, isOn: Binding(
                            get: { b.wrappedValue.lowBalanceAlert != nil },
                            set: { b.wrappedValue.lowBalanceAlert = $0 ? 25_000 : nil }))
                            .toggleStyle(.checkbox).font(Typo.body)
                        Spacer()
                        if a.lowBalanceAlert != nil {
                            Text("Warn below").font(Typo.secondary).foregroundStyle(Palette.mute)
                            CentsField(title: "Alert for \(a.name)", cents: Binding(get: { b.wrappedValue.lowBalanceAlert ?? 0 },
                                                                                   set: { b.wrappedValue.lowBalanceAlert = $0 }))
                                .frame(width: 120)
                        }
                    }
                    .frame(minHeight: 40)
                }
            }
            Hairline().padding(.vertical, 12)
            StepperRow(label: "Look ahead for tight stretches", value: "\(store.data.settings.lookAheadDays) days",
                       binding: Binding(get: { store.data.settings.lookAheadDays }, set: { store.data.settings.lookAheadDays = $0 }),
                       range: 14...180, step: 7)
            StepperRow(label: "Project balances ahead", value: "\(store.data.settings.projectionMonths) months",
                       binding: Binding(get: { store.data.settings.projectionMonths }, set: { store.data.settings.projectionMonths = $0 }),
                       range: 3...36, step: 1)
        }
    }

    // MARK: Province

    @ViewBuilder var province: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Province or territory", selection: Binding(get: { store.data.settings.home },
                                                               set: { p in store.changeDaysOff { $0.home = p } })) {
                ForEach(Province.allCases) { Text($0.name).tag($0) }
            }
            .menuField(width: 280)
            if let notice = store.data.settings.home.notices {
                Text(notice).font(Typo.secondary).foregroundStyle(Palette.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Holidays

    @ViewBuilder var holidays: some View {
        let list = Holidays.holidays(year, province: store.data.settings.home, overrides: store.data.settings.holidayOverrides)
        VStack(alignment: .leading, spacing: 12) {
            Picker("Year", selection: yearState.projectedValue) {
                ForEach((Day.today().year - 1)...(Day.today().year + 3), id: \.self) { Text(String($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    ColumnHeader(text: "Holiday")
                    ColumnHeader(text: "Date").frame(width: 130)
                    ColumnHeader(text: "Banks closed", alignment: .center).frame(width: 90)
                    ColumnHeader(text: "No payroll", alignment: .center).frame(width: 80)
                }
                .padding(.bottom, 8)
                .overlay(alignment: .bottom) { Hairline() }
                ForEach(Array(list.enumerated()), id: \.element.id) { i, h in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.name).font(Typo.body).foregroundStyle(Palette.ink)
                            if !h.note.isEmpty { Text(h.note).font(Typo.label).foregroundStyle(Palette.faint) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.date.short).font(Typo.secondary).foregroundStyle(Palette.ink)
                            if h.observed != h.date { Text(h.payrollDay == nil ? "Banks only: \(h.observed.short)" : "Observed \(h.observed.short)").font(Typo.label).foregroundStyle(Palette.acc) }
                        }
                        .frame(width: 130, alignment: .leading)
                        Toggle("Banks closed on \(h.name)", isOn: Binding(get: { h.bankClosed }, set: { setOverride(h.id, bank: $0) }))
                            .labelsHidden().toggleStyle(.checkbox).frame(width: 90)
                        Toggle("No payroll on \(h.name)", isOn: Binding(get: { h.noPayroll }, set: { setOverride(h.id, payroll: $0) }))
                            .labelsHidden().toggleStyle(.checkbox).frame(width: 80)
                    }
                    .frame(minHeight: 40)
                    .separated(i > 0)
                }
            }
        }
    }

    func setOverride(_ id: String, bank: Bool? = nil, payroll: Bool? = nil) {
        store.changeDaysOff { s in
            var o = s.holidayOverrides[id] ?? HolidayOverride()
            if let bank { o.bank = bank }
            if let payroll { o.payroll = payroll }
            s.holidayOverrides[id] = o
        }
    }

    // MARK: Data

    @ViewBuilder var assistants: some View {
        VStack(alignment: .leading, spacing: 10) {
            AssistantConnection()
            ConnectButton().padding(.bottom, 8)
            Toggle(AssistantTools.readingSwitch,
                   isOn: Binding(get: { store.data.settings.claudeReads == true },
                                 set: { store.data.settings.claudeReads = $0 ? true : nil }))
                .toggleStyle(.switch).font(Typo.body)
            Text("When this is on, an assistant can ask the app for your accounts' balances, what happened or is expected on any day or week, and a month's budget. What it's given becomes part of your conversation with that assistant, so it goes wherever that conversation goes, usually off this Mac. Looking changes nothing.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).lineSpacing(2)
                .frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Toggle(AssistantTools.actingSwitch,
                   isOn: Binding(get: { store.data.settings.claudeActs == true },
                                 set: { store.data.settings.claudeActs = $0 ? true : nil }))
                .toggleStyle(.switch).font(Typo.body).padding(.top, 14)
            Text("When this is on, an assistant can \(AssistantTools.sentence(.changes)), when you ask it to. " +
                 "Each change shows in the app with Undo. These change what the app has recorded; nothing is paid or moved at your bank. " +
                 "Adding receipts, bills and pay statements doesn't need this.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).lineSpacing(2)
                .frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            AssistantActivityHeading().padding(.top, 14)
            AssistantActivityList(limit: 3, linksToPrivacy: true).frame(maxWidth: 520, alignment: .leading)
        }
    }

    @ViewBuilder var dataSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.dataFileURL.path)
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.mute).textSelection(.enabled)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.side))
            Text("The previous version is kept as finances.backup.json next to it.").font(Typo.secondary).foregroundStyle(Palette.faint)
            FileFolderRow()
            LinkButton(title: "Who can see your data, and how to take it out or delete it", systemImage: "lock") { store.open(.privacy) }
            HStack(spacing: 8) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.dataFileURL]) }
                Button("Save a copy…") { DataExport.copy(store) }
                Button("Export transactions…") { DataExport.transactions(store) }
                Spacer()
                Button("Reset to starting data…", role: .destructive) { confirmReset = true }
            }
            .padding(.top, 4)
        }
        .confirmationDialog("Replace everything with the starting data?", isPresented: confirmResetState.projectedValue) {
            Button("Reset", role: .destructive) { store.data = store.startingData() }
        } message: {
            Text("Imported transactions, edits and rules will be replaced: a demo profile gets its made-up household back, any other starts empty. The current file is kept as the backup copy until the next save.")
        }
    }

    @ViewBuilder var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let version = AboutFinancy.version {
                Text("Version \(version)").font(Typo.bodyMedium).foregroundStyle(Palette.ink)
            }
            Text(Disclaimer.estimate).font(Typo.body).foregroundStyle(Palette.mute).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}

/// The app's version, and its About window with the notice about its figures in it.
enum AboutFinancy {
    /// Nil when run as a bare executable, outside the app bundle.
    static var version: String? { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String }

    @MainActor static func show() {
        let notice = NSAttributedString(string: Disclaimer.estimate, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: notice])
    }
}

/// A settings group: title and explanation on the left, controls on the right.
struct SettingsSection<Content: View>: View {
    var title: String
    var detail: String
    var last = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 40) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(Typo.section).foregroundStyle(Palette.ink)
                    Text(detail).font(Typo.secondary).foregroundStyle(Palette.mute).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 230, alignment: .leading)
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 28)
            if !last { Hairline() }
        }
    }
}

/// The screens hidden from the sidebar, each with Show, and the button that brings back the usual sidebar.
struct SidebarSettings: View {
    @Environment(Store.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(store.screenOrder.hiddenInOrder.compactMap(Screen.init(rawValue:))) { s in
                HStack(spacing: 10) {
                    Image(systemName: s.icon).foregroundStyle(Palette.mute).frame(width: 20).accessibilityHidden(true)
                    Text("\(s.title) is hidden").font(Typo.body).foregroundStyle(Palette.ink)
                    Button("Show") { withAnimation { store.screenOrder.show(s.rawValue) } }
                        .accessibilityLabel("Show \(s.title) in the sidebar")
                }
            }
            Button("Reset to the usual order") { withAnimation { store.resetSidebar() } }
                .disabled(store.sidebarIsUsual)
        }
    }
}

struct StepperRow: View {
    var label: String
    var value: String
    var binding: Binding<Int>
    var range: ClosedRange<Int>
    var step: Int
    var body: some View {
        HStack {
            Text(label).font(Typo.body).foregroundStyle(Palette.ink)
            Spacer()
            Text(value).font(Typo.bodyMedium).monospacedDigit().foregroundStyle(Palette.ink)
            Stepper(label, value: binding, in: range, step: step).labelsHidden()
        }
        .frame(minHeight: 36)
    }
}

struct AccountsEditor: View {
    @Environment(Store.self) private var store
    private let openState = State<UUID?>(initialValue: nil)
    private var open: UUID? { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(store.data.accounts(inGroupOrder: store.groupLayout.order).enumerated()), id: \.element.id) { i, a in
                let b = store.binding(\.data.accounts, id: a.id, fallback: a)
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { open = open == a.id ? nil : a.id }
                    } label: {
                        HStack(spacing: 10) {
                            Text(a.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink)
                            Tag(text: a.kind.label)
                            if let reg = a.registration, a.kind.earns { Tag(text: reg.label) }
                            if let r = a.interestRate, r != 0, a.kind.hasRate {
                                Tag(text: "\((r * 100).formatted(.number.precision(.fractionLength(0...3))))%", tone: .accent)
                            }
                            Spacer()
                            // Cards and loans show what's owed, as a positive amount.
                            let now = store.currentBalance(a)
                            MoneyText(cents: a.kind.isDebt ? -now : now, weight: .regular, muted: true)
                            Text(a.kind.isDebt ? "owed today" : "today").font(Typo.label).foregroundStyle(Palette.faint)
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.faint)
                                .rotationEffect(.degrees(open == a.id ? 90 : 0))
                        }
                        .rowChrome(minHeight: 40)
                    }
                    .buttonStyle(.plain)
                    if open == a.id {
                        VStack(alignment: .leading, spacing: 16) {
                            FieldGrid {
                                Field(label: "Name") { Input(placeholder: "Name", text: b.name) }
                                Field(label: "Kind") {
                                    Picker("Kind", selection: b.kind) { ForEach(AccountKind.allCases, id: \.self) { Text($0.label).tag($0) } }
                                        .menuField()
                                }
                                // Today's balance, as the bank shows it: debts are entered as the amount owed.
                                // Changing it works like Update balance.
                                let debt = a.kind.isDebt
                                let now = store.currentBalance(a)
                                Field(label: debt ? "Owed today" : a.kind.isAsset ? "Worth today" : "Balance today",
                                      hint: (debt ? "As your statement shows it; a minus sign means it's in credit. " : "")
                                        + "Last set \(a.balanceDate.medium).") {
                                    CentsField(title: debt ? "Owed today" : "Balance today", cents: Binding(
                                        get: { debt ? -now : now },
                                        set: {
                                            let v = debt ? -$0 : $0
                                            guard let fresh = store.data.account(a.id), v != store.currentBalance(fresh) else { return }
                                            store.setBalance(a.id, to: v)
                                        }))
                                }
                                if !a.kind.isValuedByHand {
                                    Field(label: "Import key", hint: "Text in the export that identifies this account, like cheq-0 or the last 4 digits") {
                                        Input(placeholder: "e.g. 1234", text: Binding(get: { a.importKey ?? "" },
                                                                                   set: { b.wrappedValue.importKey = $0.isEmpty ? nil : $0 }), monospaced: true)
                                    }
                                }
                                if AccountFreshness.statementKinds.contains(a.kind) && a.wealthsimpleID == nil {
                                    DownloadPageField(account: a)
                                }
                                if a.kind == .creditCard || a.kind == .chequing || a.kind == .savings {
                                    Field(label: "Card numbers", hint: "The last 4 digits of each card that pays from this account, separated by commas: a second card, or the number your phone's wallet shows. A receipt is matched only to the account its card is on.") {
                                        CardNumbersField(account: a)
                                    }
                                }
                                if a.kind == .creditCard {
                                    Field(label: "Paid from") {
                                        Picker("Paid from", selection: b.paidFrom) {
                                            Text("Not modelled").tag(UUID?.none)
                                            ForEach(store.data.accounts.filter { $0.kind == .chequing || $0.kind == .savings }) { Text($0.name).tag(Optional($0.id)) }
                                        }
                                        .menuField()
                                    }
                                }
                                if a.kind.earns {
                                    Field(label: "Registration", hint: "How the retirement plan taxes what comes out: all of it from an RRSP, RRIF, LIF or FHSA, none from a TFSA. Nothing comes out of a LIRA until it's a LIF. A RRIF's or LIF's yearly minimum comes out from next year, and an RRSP's from the year you turn 72; no more than a LIF's yearly maximum does. Contribution room isn't worked out.") {
                                        // A registered account is one person's, so a joint mark doesn't stay on one.
                                        Picker("Registration", selection: Binding(get: { a.registration }, set: {
                                            b.wrappedValue.registration = $0
                                            if $0 != nil && b.wrappedValue.owner == .joint { b.wrappedValue.owner = nil }
                                        })) {
                                            Text("Not registered").tag(Registration?.none)
                                            ForEach(Registration.allCases, id: \.self) { Text("\($0.label): \($0.meaning)").tag(Optional($0)) }
                                        }
                                        .menuField()
                                    }
                                    // Whose return what comes out goes on, once the plan has a partner.
                                    if let plan = store.data.retirement, plan.partner != nil, a.taxedShare > 0 {
                                        Field(label: "Whose", hint: "Whose tax return what comes out of it goes on in the retirement plan. A registered account is one person's; a joint one outside a plan is split in half.") {
                                            Picker("Whose", selection: Binding(get: { a.holder == .you ? nil : a.holder }, set: { b.wrappedValue.owner = $0 })) {
                                                Text("Yours").tag(Owner?.none)
                                                Text(plan.partnerName + "'s").tag(Optional(Owner.partner))
                                                if a.registration == nil { Text("Joint, half each").tag(Optional(Owner.joint)) }
                                            }
                                            .menuField()
                                        }
                                    }
                                    let rate = a.interestRate ?? 0
                                    let invested = a.kind == .investment
                                    let perMonth = invested ? pow(1 + rate, 1.0 / 12) - 1 : rate / 12
                                    let monthly = Money.format(Cents((Double(max(store.currentBalance(a), 0)) * perMonth).rounded()))
                                    Field(label: invested ? "Expected yearly return" : "Interest rate", hint: rate > 0
                                          ? (invested ? "An assumption, not a promise: real returns go up and down. About \(monthly) a month at today's value."
                                                      : "Paid monthly, worked out on each day's balance. About \(monthly) a month at today's balance.")
                                          : (invested ? "Your own assumption. The forecast adds the growth at the end of each month."
                                                      : "A yearly rate. The forecast adds the interest at the end of each month.")) {
                                        PercentField(value: Binding(get: { b.wrappedValue.interestRate ?? 0 },
                                                                    set: { b.wrappedValue.interestRate = $0 > 0 ? $0 : nil }))
                                            .frame(width: 120)
                                    }
                                    if rate > 0 && a.kind.hasScenarioRates { ScenarioRateFields(account: b) }
                                }
                                if a.kind.isAsset {
                                    let rate = a.interestRate ?? 0
                                    let perYear = Money.format(Cents((Double(max(store.currentBalance(a), 0)) * abs(rate)).rounded()), decimals: false)
                                    Field(label: "Expected yearly change in value", hint: rate != 0
                                          ? "An assumption: about \(perYear) \(rate > 0 ? "more" : "less") a year at today's value. Use Update balance when you get an appraisal."
                                          : "For a home, a few percent a year is a common guess. Use a minus for something that loses value, like a car.") {
                                        PercentField(value: Binding(get: { b.wrappedValue.interestRate ?? 0 },
                                                                    set: { b.wrappedValue.interestRate = $0 != 0 ? $0 : nil }))
                                            .frame(width: 120)
                                    }
                                    if rate != 0 { ScenarioRateFields(account: b) }
                                }
                            }
                            if a.kind == .creditCard { CardHabitEditor(habit: b.cardHabit) }
                            if a.kind.earns { Contributions(account: a) }
                            HStack {
                                if a.kind.isCash {
                                    Toggle("Count in cash on hand", isOn: b.includeInCash).toggleStyle(.checkbox).font(Typo.body)
                                }
                                Spacer()
                                let inUse = store.data.rules.contains { $0.accountID == a.id || $0.toAccountID == a.id } || store.data.transactions.contains { $0.accountID == a.id }
                                Button("Delete account", role: .destructive) { store.data.accounts.removeAll { $0.id == a.id } }
                                    .disabled(inUse)
                                    .help(inUse ? "This account has transactions or scheduled items" : "")
                            }
                        }
                        .padding(18)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
                        .padding(.vertical, 8)
                    }
                }
                .separated(i > 0)
            }
            HStack {
                LinkButton(title: "Add an account", systemImage: "plus") {
                    let a = Account(name: "New account", kind: .chequing, balance: 0, balanceDate: store.today)
                    store.data.accounts.append(a)
                    open = a.id
                }
                Spacer()
            }
            .padding(.top, 10)
        }
        .onAppear(perform: takeFocus)
        .onChange(of: store.focusAccount) { _, _ in takeFocus() }
    }

    func takeFocus() {
        guard let f = store.focusAccount else { return }
        open = f
        store.focusAccount = nil
    }
}

/// Recurring money going into a savings or investment account.
struct Contributions: View {
    @Environment(Store.self) private var store
    var account: Account

    var body: some View {
        let rules = store.data.rules.filter {
            ($0.direction == .transfer && $0.toAccountID == account.id) || ($0.direction == .income && $0.accountID == account.id)
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Scheduled contributions").font(Typo.secondary).foregroundStyle(Palette.mute)
            ForEach(rules) { r in
                HStack(spacing: 10) {
                    LinkButton(title: r.name) { store.open(.recurring, rule: r.id) }
                    Text(r.schedule.recurrence.label + (r.direction == .transfer ? " from \(store.accountName(r.accountID))" : "")
                         + (r.isActive ? "" : " · paused"))
                        .font(Typo.secondary).foregroundStyle(Palette.faint).lineLimit(1)
                    Spacer()
                    MoneyText(cents: r.amount.typical, weight: .medium, size: 12)
                }
                .frame(minHeight: 24)
            }
            LinkButton(title: "Add a scheduled contribution", systemImage: "plus") { store.addContribution(to: account) }
                .disabled(store.mainAccount == nil)
        }
    }
}

struct CardHabitEditor: View {
    @Binding var habit: CardHabit?
    var body: some View {
        FieldGrid {
            Field(label: "How you pay it") {
                Picker("How you pay it", selection: Binding<Int>(
                    get: { switch habit { case .payAsYouGo?: 0; case .statementInFull?: 1; case nil: 2 } },
                    set: { v in habit = v == 0 ? .payAsYouGo(lagDays: 2) : v == 1 ? .statementInFull(statementDay: 20, dueDay: 15) : nil })) {
                    Text("Each purchase, a few days later").tag(0)
                    Text("Statement in full on the due date").tag(1)
                    Text("Not modelled").tag(2)
                }
                .menuField()
            }
            switch habit {
            case .payAsYouGo(let lag)?:
                Field(label: "Paid after") {
                    Stepper("\(lag) day\(lag == 1 ? "" : "s")", value: Binding(get: { lag }, set: { habit = .payAsYouGo(lagDays: $0) }), in: 0...30)
                        .monospacedDigit()
                }
            case .statementInFull(let s, let d)?:
                Field(label: "Statement closes on the") {
                    Stepper(Ordinal.of(s), value: Binding(get: { s }, set: { habit = .statementInFull(statementDay: $0, dueDay: d) }), in: 1...31)
                }
                Field(label: "Payment due on the") {
                    Stepper(Ordinal.of(d), value: Binding(get: { d }, set: { habit = .statementInFull(statementDay: s, dueDay: $0) }), in: 1...31)
                }
            case nil:
                EmptyView()
            }
        }
    }
}

/// The conservative and optimistic rates beside the expected one, for the forecast's range. Left empty, each is
/// worked out from the expected rate (the grey figure).
struct ScenarioRateFields: View {
    var account: Binding<Account>

    var body: some View {
        let a = account.wrappedValue
        let r = a.interestRate ?? 0
        let what = a.kind == .investment ? "returns" : "the value"
        Field(label: "Conservative and optimistic", hint: "For the forecast's range (Plan). Leave empty to use the grey figures: "
              + (a.kind == .investment ? "3 points lower and 2 higher than expected." : "2 points lower and 1 higher.")
              + " Choose which one the forecast uses on the Plan screen.") {
            HStack(spacing: 10) {
                PercentField(value: Binding(get: { a.interestRateLow ?? 0 }, set: { account.wrappedValue.interestRateLow = $0 != 0 ? $0 : nil }),
                             prompt: PercentField.render(Account.defaultRate(.conservative, expected: r, kind: a.kind)), blankWhenZero: true)
                    .frame(width: 100)
                    .help("Conservative: if \(what) disappoint")
                Text("to").font(Typo.secondary).foregroundStyle(Palette.mute)
                PercentField(value: Binding(get: { a.interestRateHigh ?? 0 }, set: { account.wrappedValue.interestRateHigh = $0 != 0 ? $0 : nil }),
                             prompt: PercentField.render(Account.defaultRate(.optimistic, expected: r, kind: a.kind)), blankWhenZero: true)
                    .frame(width: 100)
                    .help("Optimistic: if \(what) do well")
            }
        }
    }
}

/// An account's card numbers, typed as "1004, 7019". What's typed is kept as it is while the field has focus, so a
/// comma isn't swallowed before the next number; it's saved on Return or on leaving the field, with Undo, and receipts
/// waiting for one of those cards are matched then.
struct CardNumbersField: View {
    @Environment(Store.self) private var store
    var account: Account
    private let draftState = State<String?>(initialValue: nil)
    private var draft: String? { get { draftState.wrappedValue } nonmutating set { draftState.wrappedValue = newValue } }
    @FocusState private var focused: Bool

    var body: some View {
        let saved = (account.cardNumbers ?? []).joined(separator: ", ")
        TextField("", text: Binding(get: { draft ?? saved }, set: { draft = $0 }),
                  prompt: Text("e.g. 1004, 7019").foregroundColor(Palette.faint))
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .focused($focused)
            .inputChrome(focused: focused)
            .onSubmit(save)
            .onChange(of: focused) { _, now in if !now { save() } }
    }

    func save() {
        guard let text = draft else { return }
        draft = nil
        let list = text.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init).filter { !$0.isEmpty }
        let numbers = list.isEmpty ? nil : list
        guard let i = store.data.accounts.firstIndex(where: { $0.id == account.id }), store.data.accounts[i].cardNumbers != numbers else { return }
        let before = store.data
        var copy = store.data
        copy.accounts[i].cardNumbers = numbers
        let matched = copy.matchWaitingReceipts()
        store.data = copy
        let receipts = matched == 0 ? "" : matched == 1 ? " 1 waiting receipt matched." : " \(matched) waiting receipts matched."
        store.notify("Saved the card numbers for \(account.name).\(receipts)", undoingTo: before)
    }
}
