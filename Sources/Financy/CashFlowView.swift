import SwiftUI
import FinanceCore

struct CashFlowView: View {
    @Environment(Store.self) private var store
    private let horizonState = State<Int>(initialValue: 60)
    private var horizon: Int { get { horizonState.wrappedValue } nonmutating set { horizonState.wrappedValue = newValue } }
    private let showTransfersState = State<Bool>(initialValue: true)
    private var showTransfers: Bool { get { showTransfersState.wrappedValue } nonmutating set { showTransfersState.wrappedValue = newValue } }

    /// How far back the ledger goes, in months; nil is the last 30 days, 0 is everything.
    private let historyState = State<Int?>(initialValue: nil)
    private var history: Int? { get { historyState.wrappedValue } nonmutating set { historyState.wrappedValue = newValue } }

    /// What the past is kept to. The forecast isn't.
    private let filterState = State<LedgerFilter>(initialValue: LedgerFilter())
    private var filter: LedgerFilter { get { filterState.wrappedValue } nonmutating set { filterState.wrappedValue = newValue } }

    /// First day of the past shown in the ledger.
    func historyStart(_ accounts: AccountFilter) -> Day {
        let t = store.projection.today
        switch history {
        case nil: return t.adding(days: -30)
        case 0?: return store.data.firstRecorded(in: accounts).map { min($0, t) } ?? t
        case let m?: return t.adding(months: -m)
        }
    }

    /// The recorded rows for one account, or for every account together.
    func past(_ accounts: AccountFilter) -> CashFlowLedger.Past {
        store.data.ledgerPast(in: accounts, from: historyStart(accounts), through: store.projection.today,
                              showTransfers: showTransfers, filter: filter)
    }

    /// Months you've opened or closed by hand; the rest follow `allOpen`, or the default.
    private let monthOpenState = State<[Day: Bool]>(initialValue: [:])
    private var monthOpen: [Day: Bool] { get { monthOpenState.wrappedValue } nonmutating set { monthOpenState.wrappedValue = newValue } }
    /// Set by Expand all / Collapse all.
    private let allOpenState = State<Bool?>(initialValue: nil)
    private var allOpen: Bool? { get { allOpenState.wrappedValue } nonmutating set { allOpenState.wrappedValue = newValue } }

    /// Until you choose otherwise, the recent past, this month and next month are open; later months are collapsed.
    func isOpen(_ month: Day) -> Bool {
        monthOpen[month] ?? allOpen ?? (month <= store.projection.today.firstOfMonth.adding(months: 1))
    }

    /// Ranges of a year or less use the regular forecast; 5, 10 and 20 years use the long one.
    var proj: Projection { horizon > 366 ? store.longRange : store.projection }
    /// Last day shown. Year ranges count in whole years so they end on today's date.
    var end: Day {
        let t = store.projection.today
        return horizon >= 1825 ? t.adding(months: horizon / 365 * 12) : t.adding(days: horizon)
    }
    var horizonLabel: String {
        switch horizon {
        case 365: "a year"
        case 1825...: "\(horizon / 365) years"
        default: "\(horizon) days"
        }
    }

    /// Puts the Today line a little below the top, clear of the sticky month header, with recent rows just above it.
    static let todayAnchor = UnitPoint(x: 0.5, y: 0.22)

    var body: some View {
        // Every account together needs no chequing account: any one will do for the menu and a new transaction.
        let acct = store.data.account(store.cashFlowAccount) ?? store.mainAccount
            ?? (store.cashFlowAll ? store.data.accounts.first(where: \.takesTypedEntries) ?? store.data.accounts.first : nil)
        Group {
            if let acct {
                VStack(spacing: 0) {
                    header(acct)
                    Hairline()
                    if store.cashFlowAll { everyLedger } else { ledger(acct) }
                }
                .background(Palette.bg)
            } else {
                EmptyState(title: "No accounts yet", message: "Add an account in Settings, then import a statement.",
                           systemImage: "building.columns", actionTitle: "Open Settings") { store.openSettings(.firstAccount) }
            }
        }
        .onAppear { openAsked() }
        .navigationTitle("Cash flow")
        .navigationSubtitle(acct == nil ? "" : store.cashFlowAll ? "All accounts" : acct?.name ?? "")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { store.openFind() } label: { Label("Find a transaction", systemImage: "magnifyingglass") }
                    .help("Find a transaction in any account by payee, note or amount (⌘F)")
                if let acct, !store.cashFlowAll {
                    Button { store.balanceFor = BalanceRequest(id: acct.id) } label: {
                        Label("Update balance", systemImage: "equal.circle")
                    }
                    .help("Update \(acct.name)'s balance to what the bank shows (⇧⌘B)")
                }
                if let acct {
                    Button { store.newEntry(account: acct.id) } label: { Label("Record a transaction", systemImage: "plus") }
                        .help("Record a transaction (⌘N)")
                }
                Button { store.showImporter = true } label: { Label("Import statements", systemImage: "tray.and.arrow.down") }
                    .help("Import statements (⌘I)")
            }
        }
    }

    /// A test copy can start on filters, for a picture: FINANCES_LEDGER_CATEGORY=Groceries (or none),
    /// FINANCES_LEDGER_PAYEE=costco and FINANCES_LEDGER_MONEY=in or out. FINANCES_LEDGER_MONTHS=3 goes that far back.
    func openAsked() {
        guard Store.isTestCopy else { return }
        let env = ProcessInfo.processInfo.environment
        if let name = env["FINANCES_LEDGER_CATEGORY"] {
            filter.category = name == "none" ? .noCategory : store.data.categories.first { $0.name == name }.map { .only($0.id) } ?? .all
        }
        if let payee = env["FINANCES_LEDGER_PAYEE"] { filter.payee = payee }
        if let money = env["FINANCES_LEDGER_MONEY"] { filter.direction = money == "in" ? .moneyIn : .moneyOut }
        if let months = env["FINANCES_LEDGER_MONTHS"].flatMap(Int.init) { history = months }
    }

    // MARK: Header

    func header(_ acct: Account) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 12) {
                // One row when there's room. In a narrow window the last two go on a second line, rather than taking
                // the whole shortfall and losing their words.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        accountAndRange(acct)
                        Spacer()
                        ledgerOptions
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) { accountAndRange(acct) }
                        HStack(spacing: 12) { ledgerOptions }
                    }
                }
                filters(store.cashFlowAll ? .all : .init(acct.id))
            }
            .controlSize(.large)
            if store.cashFlowAll {
                Text("What's already happened in every account, together. Pick one account to see its balance and what's coming.")
                    .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: Self.leastNoteWidth, maxWidth: .infinity, alignment: .leading)
            } else {
                figures(acct)
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.top, 18).padding(.bottom, 22)
        .frame(maxWidth: Metrics.maxContent, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    /// The least width wrapping text in the header is held to: while the window is being measured it would otherwise be
    /// offered almost none, and ask for a height that pushes the page and the sidebar off the screen.
    static let leastNoteWidth: CGFloat = 520

    /// One account's balance today and what the forecast does to it.
    @ViewBuilder func figures(_ acct: Account) -> some View {
        let p = proj
        let ahead = CashFlowLedger.AheadTotals(p, account: acct.id, through: end)
        let endBal = p.balance(acct.id, on: end) ?? 0
        let low = p.lowPoint(acct.id, within: p.today.days(until: end), alert: acct.lowBalanceAlert)

        StatStrip {
            KeyStat(label: "Today", value: Money.format(store.currentBalance(acct)))
            if acct.kind.isAsset {
                KeyStat(label: "Expected change in value", value: Money.format(ahead.growth, sign: true, decimals: false),
                        valueColor: ahead.growth > 0 ? Palette.acc : Palette.ink)
            } else if acct.kind == .investment {
                // Contributions are transfers, so show them and the growth separately.
                KeyStat(label: "Contributions", value: Money.format(ahead.contributions, decimals: false))
                KeyStat(label: "Expected growth", value: Money.format(ahead.growth, decimals: false),
                        note: proj.scenario == .expected ? nil : "\(proj.scenario.label) rates",
                        valueColor: ahead.growth > 0 ? Palette.acc : Palette.ink)
            } else {
                KeyStat(label: "Coming in", value: Money.format(ahead.moneyIn, decimals: false), valueColor: ahead.moneyIn > 0 ? Palette.acc : Palette.ink)
                KeyStat(label: "Going out", value: Money.format(ahead.moneyOut, decimals: false))
            }
            if let low, acct.kind == .chequing || acct.kind == .savings {
                KeyStat(label: "Lowest", value: Money.format(low.balance, decimals: false), note: low.day.short,
                        valueColor: low.isBelowAlert || low.balance < 0 ? Palette.warn : Palette.ink)
            }
            KeyStat(label: "In \(horizonLabel)", value: Money.format(endBal, decimals: false),
                    note: end.medium)
        }
        .help("Transfers between your own accounts aren't counted in Coming in and Going out.")
        if acct.kind == .chequing || acct.kind == .creditCard {
            spendingNote.frame(minWidth: Self.leastNoteWidth, maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Which account or all of them, and for one account how far ahead.
    @ViewBuilder func accountAndRange(_ acct: Account) -> some View {
        Picker("Account", selection: Binding(get: { store.cashFlowAll ? nil : acct.id }, set: { id in
            store.cashFlowAccount = id
            store.cashFlowAll = id == nil
        })) {
            Text("All accounts").tag(UUID?.none)
            Divider()
            ForEach(store.data.accounts.filter { $0.kind != .mortgage }) { a in Text(a.name).tag(UUID?.some(a.id)) }
        }
        .menuField(width: 200)
        if !store.cashFlowAll {
            Picker("Show", selection: horizonState.projectedValue) {
                Text("30 days").tag(30); Text("60 days").tag(60); Text("90 days").tag(90); Text("1 year").tag(365)
                Text("5 years").tag(1825); Text("10 years").tag(3650); Text("20 years").tag(7300)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    /// What the past is kept to: a category, a payee, and money in or out.
    func filters(_ accounts: AccountFilter) -> some View {
        let category = filter.category.current(in: store.data)
        return HStack(spacing: 12) {
            Picker("Category", selection: Binding(get: { category }, set: { filter.category = $0 })) {
                Text("All categories").tag(ItemList.CategoryFilter.all)
                Divider()
                ForEach(store.data.ledgerCategories(in: accounts, keeping: category)) { c in
                    Text(store.data.path(of: c.id)).tag(ItemList.CategoryFilter.only(c.id))
                }
                Divider()
                Text("No category").tag(ItemList.CategoryFilter.noCategory)
            }
            .menuField(width: 200)
            Input(placeholder: "Payee", text: Binding(get: { filter.payee }, set: { filter.payee = $0 }))
                .frame(minWidth: 100, maxWidth: 200)
                .accessibilityLabel("Payee")
            Picker("Money in or out", selection: Binding(get: { filter.direction }, set: { filter.direction = $0 })) {
                Text("Money in and out").tag(LedgerFilter.Direction.both)
                Text("Money in").tag(LedgerFilter.Direction.moneyIn)
                Text("Money out").tag(LedgerFilter.Direction.moneyOut)
            }
            .menuField(width: 160)
            .help("Money moved between your own accounts is neither in nor out")
            if filter.isOn(in: store.data) { LinkButton(title: "Clear filters") { filter = LedgerFilter() }.fixedSize() }
        }
        .help("Filters what's already happened. What's coming is always shown in full.")
    }

    /// What the ledger below shows: every month opened or closed, and transfers.
    @ViewBuilder var ledgerOptions: some View {
        LinkButton(title: allOpen == true ? "Collapse all" : "Expand all") {
            withAnimation(.easeOut(duration: 0.15)) { allOpen = allOpen == true ? false : true; monthOpen = [:] }
        }
        .help(allOpen == true ? "Collapse every month to its totals" : "Show every transaction in every month")
        Toggle("Show transfers", isOn: showTransfersState.projectedValue).toggleStyle(.checkbox).font(Typo.body)
    }

    /// Where the forecast's day-to-day spending comes from: your budget's plan, or your spending estimate.
    @ViewBuilder var spendingNote: some View {
        let month = store.today.monthName
        if let s = store.projection.budgetSpending {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    HeroLine(text: "Day-to-day spending follows your budget: the \(Money.format(s.leftThisMonth, decimals: false)) left "
                             + "of \(month)'s \(Money.format(s.plannedThisMonth, decimals: false)) plan, then each month's plan, "
                             + "from \(store.accountName(s.accountID)).", color: Palette.acc)
                    LinkButton(title: "Open the Budget") { store.open(.budget) }
                }
                if s.notPlannedPerMonth > 0 {
                    HStack(spacing: 8) {
                        HeroLine(text: "Your plans cover \(Money.format(s.plannedThisMonth, decimals: false)) of your "
                                 + "\(Money.format(s.estimatePerMonth, decimals: false))-a-month estimate, so the other "
                                 + "\(Money.format(s.notPlannedPerMonth, decimals: false)) is still counted. Plan more on the Budget, "
                                 + "or lower the estimate on Scheduled.", color: Palette.warn)
                        LinkButton(title: "Open Scheduled") { store.open(.recurring) }
                    }
                }
                if let m = s.firstMonthWithoutPlans {
                    HeroLine(text: "\(m.monthName) has no day-to-day plan yet, so it spends your estimate, as does any later "
                             + "month with none.", color: Palette.field)
                }
                if s.paceExtra > 0 {
                    HeroLine(text: "You're spending faster than planned, so this counts \(Money.format(s.paceExtra, decimals: false)) more "
                             + "by \(monthDay(store.today.lastOfMonth)), at your pace so far.", color: Palette.warn)
                }
            }
        } else {
            let estimate = store.data.dayToDayPerMonth(today: store.today)
            if estimate > 0 {
                HStack(spacing: 8) {
                    HeroLine(text: "Day-to-day spending is your estimate, about \(Money.format(estimate, decimals: false)) a month. "
                             + "Plan it on the Budget and Cash flow follows your plan.", color: Palette.field)
                    LinkButton(title: "Plan it") { store.open(.budget) }
                }
            }
        }
    }

    // MARK: Ledger

    @ViewBuilder func ledger(_ acct: Account) -> some View {
        let p = proj
        let accounts = AccountFilter(acct.id)
        let recorded = past(accounts), past = recorded.rows
        let filtered = filter.isOn(in: store.data)
        let future = store.data.ledgerAhead(acct.id, p, through: end, showTransfers: showTransfers)
        // One section per month; this month holds the past rows, the Today line, then what's coming.
        let pastByMonth = Dictionary(grouping: past, by: { $0.date.firstOfMonth })
        let futureByMonth = Dictionary(grouping: future, by: { $0.date.firstOfMonth })
        let months = Set(pastByMonth.keys).union(futureByMonth.keys).union([p.today.firstOfMonth]).sorted()

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    historyBar(accounts, recorded, filtered: filtered)
                    if past.isEmpty && filtered {
                        nothingMatches
                    } else if past.isEmpty {
                        HStack(spacing: 8) {
                            Text("Nothing for \(acct.name) \(during).").font(Typo.body).foregroundStyle(Palette.mute)
                            if acct.kind.isValuedByHand {
                                // Statements can't be imported for investments; the value is set by hand.
                                LinkButton(title: "Update its value") { store.balanceFor = BalanceRequest(id: acct.id) }
                            } else {
                                LinkButton(title: "Import statements") { store.showImporter = true }
                                Text("or").font(Typo.body).foregroundStyle(Palette.mute)
                                LinkButton(title: "record one") { store.newEntry(account: acct.id) }
                            }
                        }
                        .padding(.vertical, 16)
                    }
                    ForEach(months, id: \.self) { month in
                        let before = pastByMonth[month] ?? []
                        let after = futureByMonth[month] ?? []
                        let open = isOpen(month)
                        // With a filter on, a month's total is its recorded rows alone: what's coming isn't filtered.
                        let narrowed = filtered && month <= p.today.firstOfMonth
                        Section {
                            if open { rowsView(before, acct) }
                            // The Today line stays even when its month is collapsed, so you never lose your place.
                            if month == p.today.firstOfMonth {
                                TodayMarker(balance: store.currentBalance(acct), day: p.today).id("today")
                                if filtered { StillToCome(rows: after) }
                            }
                            if open { rowsView(after, acct) }
                        } header: {
                            MonthHeader(month: month, rows: narrowed ? before : before + after, open: open,
                                        closing: month >= p.today.firstOfMonth ? p.balance(acct.id, on: min(month.lastOfMonth, end)) : nil,
                                        filtered: narrowed) {
                                withAnimation(.easeOut(duration: 0.15)) { monthOpen[month] = !open }
                            }
                        }
                    }
                    if future.isEmpty {
                        Text("Nothing scheduled for \(acct.name) in this period.").font(Typo.body).foregroundStyle(Palette.mute)
                            .padding(.vertical, 16)
                    }
                }
                .padding(.horizontal, Metrics.pagePadding)
                .padding(.bottom, 48)
                .frame(maxWidth: Metrics.maxContent, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onAppear { proxy.scrollTo("today", anchor: Self.todayAnchor) }
            .onChange(of: acct.id) { _, _ in proxy.scrollTo("today", anchor: Self.todayAnchor) }
            // Fewer rows above would otherwise leave the list somewhere in what's coming.
            .onChange(of: filter) { _, _ in proxy.scrollTo("today", anchor: Self.todayAnchor) }
        }
    }

    /// Everything recorded in every account, up to today. There's no balance: each account has its own.
    var everyLedger: some View {
        let recorded = past(.all), filtered = filter.isOn(in: store.data)
        let byMonth = Dictionary(grouping: recorded.rows, by: { $0.date.firstOfMonth })
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    historyBar(.all, recorded, filtered: filtered)
                    if recorded.rows.isEmpty && filtered {
                        nothingMatches
                    } else if recorded.rows.isEmpty {
                        HStack(spacing: 8) {
                            Text("Nothing in any account \(during).").font(Typo.body).foregroundStyle(Palette.mute)
                            LinkButton(title: "Import statements") { store.showImporter = true }
                            Text("or").font(Typo.body).foregroundStyle(Palette.mute)
                            LinkButton(title: "record one") { store.newEntry() }
                        }
                        .padding(.vertical, 16)
                    }
                    ForEach(byMonth.keys.sorted(), id: \.self) { month in
                        let rows = byMonth[month] ?? [], open = isOpen(month)
                        Section {
                            if open {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                                    LedgerRow(row: r, showsAccount: true).separated(i > 0)
                                }
                            }
                        } header: {
                            MonthHeader(month: month, rows: rows, open: open, filtered: filtered, showsAccount: true) {
                                withAnimation(.easeOut(duration: 0.15)) { monthOpen[month] = !open }
                            }
                        }
                    }
                    Color.clear.frame(height: 1).id("today")
                }
                .padding(.horizontal, Metrics.pagePadding)
                .padding(.bottom, 48)
                .frame(maxWidth: Metrics.maxContent, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onAppear { proxy.scrollTo("today", anchor: .bottom) }
            .onChange(of: filter) { _, _ in proxy.scrollTo("today", anchor: .bottom) }
        }
    }

    /// The stretch of past on screen, as a sentence's end.
    var during: String { history == nil ? "in the last 30 days" : "in this period" }

    var nothingMatches: some View {
        HStack(spacing: 8) {
            Text("Nothing \(during) matches these filters.").font(Typo.body).foregroundStyle(Palette.mute)
            LinkButton(title: "Clear filters") { filter = LedgerFilter() }
        }
        .padding(.vertical, 16)
    }

    /// How far back the ledger goes, and how many older transactions there are.
    @ViewBuilder func historyBar(_ accounts: AccountFilter, _ past: CashFlowLedger.Past, filtered: Bool) -> some View {
        let start = historyStart(accounts), older = past.older
        if older > 0 || history != nil {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 11)).foregroundStyle(Palette.faint)
                Text(older == 0 ? (filtered ? "Showing from \(start.medium). Nothing older matches."
                                   : "Showing everything, from \(start.medium).")
                     : "Showing from \(start.medium). \(older) older transaction\(older == 1 ? "" : "s")"
                     + (filtered ? (older == 1 ? " matches" : " match") : "") + (past.oldest.map { ", back to \($0.medium)" } ?? "") + ".")
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
                Spacer()
                ForEach([(3, "3 months"), (12, "1 year"), (0, "Everything")], id: \.0) { m, label in
                    if history != m { LinkButton(title: label) { history = m } }
                }
                if history != nil { LinkButton(title: "Last 30 days") { history = nil } }
            }
            .padding(.vertical, 10)
        }
    }

    func rowsView(_ rows: [CashFlowLedger.Row], _ acct: Account) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
            LedgerRow(row: r, alert: acct.lowBalanceAlert, isCash: acct.kind.isCash).separated(i > 0)
        }
    }
}

/// Sticky month header with column titles and the month's totals.
struct MonthHeader: View {
    var month: Day
    var rows: [CashFlowLedger.Row]
    var open = true
    /// Balance at the end of the month (or of the range), shown in the Balance column.
    var closing: Cents? = nil
    /// The rows are only those that fit the filters, so the totals say so.
    var filtered = false
    /// Every account together: the last column names each row's account, as there's no one balance.
    var showsAccount = false
    var toggle: () -> Void = {}
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }
    private var lastWidth: CGFloat { showsAccount ? LedgerRow.accountWidth : 110 }

    var body: some View {
        let totals = CashFlowLedger.MonthTotals(rows)
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.faint)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 10)
                    Text(month.monthYear).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                    Text((filtered ? "Filtered: " : "")
                         + "\(Money.format(totals.moneyIn, decimals: false)) in · \(Money.format(totals.moneyOut, decimals: false)) out"
                         + (open ? "" : " · \(totals.count) \(totals.count == 1 ? "item" : "items")"))
                        .font(Typo.label).foregroundStyle(Palette.faint).monospacedDigit()
                    Spacer()
                    if open {
                        Text("Amount").font(Typo.label).foregroundStyle(Palette.faint).frame(width: 110, alignment: .trailing)
                        Text(showsAccount ? "Account" : "Balance").font(Typo.label).foregroundStyle(Palette.faint)
                            .padding(.leading, showsAccount ? LedgerRow.accountInset : 0)
                            .frame(width: lastWidth, alignment: showsAccount ? .leading : .trailing)
                    } else {
                        // Collapsed: the month's net change, and where the balance ends up.
                        MoneyText(cents: totals.net, sign: true, weight: .regular, muted: true).frame(width: 110, alignment: .trailing)
                        Group {
                            if let closing { MoneyText(cents: closing, weight: .medium) } else { Text("") }
                        }
                        .frame(width: lastWidth, alignment: .trailing)
                    }
                    Color.clear.frame(width: LedgerRow.menuWidth, height: 1)
                }
                .padding(.top, 18).padding(.bottom, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .opacity(hovering ? 0.75 : 1)
            .help(open ? "Collapse \(month.monthYear)" : "Show \(month.monthYear)'s transactions")
            .accessibilityLabel("\(month.monthYear), \(open ? "expanded" : "collapsed")")
            Hairline()
        }
        .background(Palette.bg)
    }
}

/// Under the Today line while a filter is on: what the rest of the month holds, which the filters don't touch.
struct StillToCome: View {
    var rows: [CashFlowLedger.Row]
    var body: some View {
        let totals = CashFlowLedger.MonthTotals(rows)
        Text("Still to come this month, not filtered: \(Money.format(totals.moneyIn, decimals: false)) in · "
             + "\(Money.format(totals.moneyOut, decimals: false)) out")
            .font(Typo.label).foregroundStyle(Palette.faint).monospacedDigit().padding(.bottom, 8)
    }
}

struct TodayMarker: View {
    @Environment(Store.self) private var store
    var balance: Cents
    var day: Day
    var body: some View {
        HStack(spacing: 10) {
            Button { store.openDay(day, span: .day) } label: {
                Text("Today · \(day.short)").font(Typo.label.weight(.semibold)).foregroundStyle(Palette.acc).fixedSize()
            }
            .buttonStyle(.plain)
            .help("See today across all your accounts")
            Rectangle().fill(Palette.acc.opacity(0.45)).frame(height: 1)
            MoneyText(cents: balance, color: Palette.acc).frame(width: 110, alignment: .trailing)
            Color.clear.frame(width: LedgerRow.menuWidth, height: 1)
        }
        .padding(.vertical, 14)
    }
}

extension StatusGlyph.Kind {
    init(_ status: CashFlowLedger.Status) {
        self = switch status {
        case .cleared: .cleared
        case .needsCategory: .review
        case .scheduled: .scheduled
        case .estimate: .estimate
        }
    }
}

struct LedgerRow: View {
    @Environment(Store.self) private var store
    var row: CashFlowLedger.Row
    var alert: Cents? = nil
    /// Below zero is only a problem for cash; cards and loans are negative by nature.
    var isCash = true
    /// Names the row's account where its balance would be, for every account together.
    var showsAccount = false
    static let accountWidth: CGFloat = 164
    /// Clear of the amount beside it.
    static let accountInset: CGFloat = 14
    /// The trailing column: the ✓ button and the … menu.
    static let menuWidth: CGFloat = 48
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }
    private let confirmDeleteState = State<Bool>(initialValue: false)
    private var confirmDelete: Bool { get { confirmDeleteState.wrappedValue } nonmutating set { confirmDeleteState.wrappedValue = newValue } }
    private let showLinesState = State<Bool>(initialValue: false)
    private var showLines: Bool { get { showLinesState.wrappedValue } nonmutating set { showLinesState.wrappedValue = newValue } }

    var body: some View {
        VStack(spacing: 0) {
            mainRow
            if showLines && !row.lines.isEmpty { linesList }
        }
    }

    /// The lines of a split transaction, under it.
    var linesList: some View {
        let sign: Cents = row.isMoneyOut ? -1 : 1
        return VStack(spacing: 0) {
            ForEach(row.lines) { l in
                lineRow(name: l.name.isEmpty ? "Line" : l.name, quantity: l.quantityText,
                        unitPrice: l.unitPrice.map { $0 < 100 ? "\($0.formatted(.number.precision(.fractionLength(0...2))))¢ per \(l.unit ?? "unit")" : "\(Money.format(Cents($0.rounded()))) each" },
                        categoryID: l.categoryID ?? row.categoryID, amount: sign * l.amount)
            }
            if row.unassigned != 0 {
                lineRow(name: "Rest of it", quantity: nil, unitPrice: nil, categoryID: row.categoryID, amount: row.unassigned)
            }
        }
        .padding(.leading, 12 + 12 + 84 + 12 + 7 + 12)
        .padding(.trailing, (showsAccount ? Self.accountWidth : 110) + 12 + Self.menuWidth + 12)
        .padding(.bottom, 8)
    }

    func lineRow(name: String, quantity: String?, unitPrice: String?, categoryID: UUID?, amount: Cents) -> some View {
        HStack(spacing: 10) {
            Dot(color: store.dotColor(category: categoryID), size: 6)
            Text(name).font(Typo.secondary).foregroundStyle(Palette.ink).lineLimit(1)
            Text([store.data.category(categoryID).map { store.data.path(of: $0.id) } ?? "No category", quantity, unitPrice]
                    .compactMap { $0 }.joined(separator: " · "))
                .font(Typo.label).foregroundStyle(Palette.faint).lineLimit(1)
            Spacer(minLength: 8)
            MoneyText(cents: amount, sign: true, weight: .regular, muted: true, size: 12)
        }
        .frame(minHeight: 24)
    }

    @ViewBuilder var mainRow: some View {
        let content = HStack(spacing: 12) {
            StatusGlyph(kind: StatusGlyph.Kind(row.status)).frame(width: 12)
            Text(row.date.short).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                .frame(width: 84, alignment: .leading)
            Dot(color: store.dotColor(category: row.categoryID, transfer: row.isTransfer), size: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                    .strikethrough(row.skipped, color: Palette.faint)
                if !row.detail.isEmpty {
                    Text(row.detail).font(Typo.secondary).foregroundStyle(row.warnDetail ? Palette.warn : Palette.mute).lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            if let id = row.transactionID, row.status == .needsCategory { CategoryMenu(transactionID: id) }
            MoneyText(cents: row.amount, sign: true, weight: row.isTransfer ? .medium : .semibold, muted: row.isTransfer || row.skipped)
                .strikethrough(row.skipped, color: Palette.faint)
                .frame(width: 110, alignment: .trailing)
            if showsAccount {
                Text(store.accountName(row.accountID)).font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
                    .padding(.leading, Self.accountInset).frame(width: Self.accountWidth, alignment: .leading)
            } else {
                balanceText.frame(width: 110, alignment: .trailing)
            }
        }
        .opacity(row.skipped ? 0.6 : 1)
        .contentShape(Rectangle())

        HStack(spacing: 12) {
            if row.skipped {
                content
            } else if row.transactionID != nil {
                Button { if let id = row.transactionID { store.edit(id) } } label: { content }
                    .buttonStyle(.plain).help(row.isManual ? "Edit" : "Edit description and category")
            } else {
                Button(action: open) { content }.buttonStyle(.plain).help(helpText)
            }
            HStack(spacing: 4) {
                if let it = row.item, !row.skipped, store.canConfirm(it) {
                    Button { store.confirm([it]) } label: {
                        Image(systemName: "checkmark.circle").font(.system(size: 14)).foregroundStyle(Palette.acc)
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Mark as \(store.confirmVerb(it)): records it as scheduled. You can undo this.")
                    .opacity(hovering ? 1 : 0)
                    .allowsHitTesting(hovering)
                } else if !row.lines.isEmpty {
                    // A split transaction: show or hide its lines.
                    Button { withAnimation(.easeOut(duration: 0.15)) { showLines.toggle() } } label: {
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.mute)
                            .rotationEffect(.degrees(showLines ? 90 : 0)).frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(showLines ? "Hide the lines" : "Show the \(row.lines.count) lines")
                } else {
                    Color.clear.frame(width: 22, height: 1)
                }
                RowMenuButton(visible: hovering) { actions }
            }
            .frame(width: Self.menuWidth, alignment: .trailing)
        }
        .rowChrome(minHeight: 44)
        .onHover { hovering = $0 }
        .contextMenu { actions }
        .confirmationDialog("Delete \(row.name)?", isPresented: confirmDeleteState.projectedValue) {
            Button("Delete", role: .destructive) { if let id = row.transactionID { store.deleteTransaction(id) } }
        } message: {
            Text(row.isManual ? "Balances go back to what they were without it."
                 : "It came from a statement, so importing that statement again brings it back.")
        }
    }

    @ViewBuilder var actions: some View {
        if let item = row.item {
            if !row.lines.isEmpty {
                Button(showLines ? "Hide the bill's lines" : "Show the bill's lines") {
                    withAnimation(.easeOut(duration: 0.15)) { showLines.toggle() }
                }
                Divider()
            }
            ScheduledActions(item: item, skipped: row.skipped)
        } else if let id = row.transactionID {
            TransactionActions(id: id, isManual: row.isManual) { confirmDelete = true }
        }
    }

    @ViewBuilder var balanceText: some View {
        if let b = row.balance {
            let low = isCash && (b < 0 || alert.map { b < $0 } ?? false)
            MoneyText(cents: b, weight: low ? .semibold : .regular, muted: !low, color: low ? Palette.warn : nil)
        } else {
            Text("—").font(Typo.body).foregroundStyle(Palette.faint)
        }
    }

    var helpText: String {
        switch row.source {
        case .rule?: "Open this in Scheduled"
        case .cardPayment?: "Show this card"
        case .interest?: "Change the interest rate in Settings"
        case .retirement?: "Open your retirement plan"
        case .budget?: "Planned on the Budget"
        default: "Open Mortgage"
        }
    }

    func open() {
        switch row.source {
        case .rule(let id)?: store.open(.recurring, rule: id)
        case .cardPayment(let card)?: store.open(.cashFlow, account: card)
        case .mortgagePayment?, .mortgageExtra?: store.open(.mortgage)
        case .interest(let a)?: store.openAccountSettings(a)
        case .retirement?: store.open(.retirement)
        case .budget?: store.open(.budget)
        case nil: break
        }
    }
}

/// Lets you file a transaction from a menu; also used by the review queue.
struct CategoryMenu: View {
    @Environment(Store.self) private var store
    var transactionID: UUID
    var label = "Choose category"
    /// Called instead of filing just this transaction.
    var onPick: ((UUID?, Bool) -> Void)? = nil

    var body: some View {
        Menu {
            Button("Transfer between my accounts") { set(nil, transfer: true) }
            Divider()
            ForEach(store.categorySections()) { s in
                Section(s.title) { ForEach(s.choices) { c in Button(c.label) { set(c.id, transfer: false) } } }
            }
        } label: {
            Text(label).font(Typo.secondaryMedium)
        }
        .menuStyle(.borderlessButton)
        .tint(Palette.acc)
        .fixedSize()
    }

    func set(_ c: UUID?, transfer: Bool) {
        if let onPick { onPick(c, transfer); return }
        store.review([transactionID], as: ReviewQueueView.choice(c, transfer: transfer))
    }
}
