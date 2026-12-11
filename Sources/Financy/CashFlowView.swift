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

    /// First day of the past shown in the ledger.
    func historyStart(_ acct: Account) -> Day {
        let t = store.projection.today
        switch history {
        case nil: return t.adding(days: -30)
        case 0?: return store.data.transactions.filter { $0.accountID == acct.id }.map(\.date).min() ?? t
        case let m?: return t.adding(months: -m)
        }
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

    struct Row: Identifiable {
        var id: String
        var date: Day
        var name: String
        var detail: String
        var amount: Cents
        var balance: Cents?
        var glyph: StatusGlyph.Kind
        var categoryID: UUID?
        var isTransfer: Bool
        var transactionID: UUID?
        var source: ProjectedItem.Source?
        var warnDetail = false
        /// The scheduled item behind a future row.
        var item: ProjectedItem? = nil
        var skipped = false
        var isManual = false
        /// The parts of a split transaction.
        var lines: [LineItem] = []
        /// Signed like `amount`: what the lines don't cover.
        var unassigned: Cents = 0
    }

    var body: some View {
        let acct = store.data.account(store.cashFlowAccount) ?? store.mainAccount
        Group {
            if let acct {
                VStack(spacing: 0) {
                    header(acct)
                    Hairline()
                    ledger(acct)
                }
                .background(Palette.bg)
            } else {
                EmptyState(title: "No accounts yet", message: "Add an account in Settings, then import a statement.",
                           systemImage: "building.columns", actionTitle: "Open Settings") { store.open(.settings) }
            }
        }
        .navigationTitle("Cash flow")
        .navigationSubtitle(acct?.name ?? "")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let acct {
                    Button { store.balanceFor = BalanceRequest(id: acct.id) } label: {
                        Label("Update balance", systemImage: "equal.circle")
                    }
                    .help("Update \(acct.name)'s balance to what the bank shows (⇧⌘B)")
                    Button { store.newEntry(account: acct.id) } label: { Label("Record a transaction", systemImage: "plus") }
                        .help("Record a transaction (⌘N)")
                }
                Button { store.showImporter = true } label: { Label("Import statements", systemImage: "tray.and.arrow.down") }
                    .help("Import statements (⌘I)")
            }
        }
    }

    // MARK: Header

    @ViewBuilder func header(_ acct: Account) -> some View {
        let p = proj
        let future = p.items(for: acct.id).filter { $0.date <= end }
        let inflow = future.filter { $0.amount > 0 && !$0.isTransfer }.reduce(0) { $0 + $1.amount }
        let outflow = future.filter { $0.amount < 0 && !$0.isTransfer }.reduce(0) { $0 - $1.amount }
        let endBal = p.balance(acct.id, on: end) ?? 0
        let low = p.lowPoint(acct.id, within: p.today.days(until: end), alert: acct.lowBalanceAlert)

        VStack(alignment: .leading, spacing: 22) {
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
            .controlSize(.large)

            StatStrip {
                KeyStat(label: "Today", value: Money.format(store.currentBalance(acct)))
                if acct.kind.isAsset {
                    let change = future.filter { if case .interest = $0.source { true } else { false } }.reduce(0) { $0 + $1.amount }
                    KeyStat(label: "Expected change in value", value: Money.format(change, sign: true, decimals: false),
                            valueColor: change > 0 ? Palette.acc : Palette.ink)
                } else if acct.kind == .investment {
                    // Contributions are transfers, so show them and the growth separately.
                    let isGrowth = { (it: ProjectedItem) in if case .interest = it.source { true } else { false } }
                    let added = future.filter { $0.amount > 0 && !isGrowth($0) }.reduce(0) { $0 + $1.amount }
                    let growth = future.filter(isGrowth).reduce(0) { $0 + $1.amount }
                    KeyStat(label: "Contributions", value: Money.format(added, decimals: false))
                    KeyStat(label: "Expected growth", value: Money.format(growth, decimals: false),
                            note: proj.scenario == .expected ? nil : "\(proj.scenario.label) rates",
                            valueColor: growth > 0 ? Palette.acc : Palette.ink)
                } else {
                    KeyStat(label: "Coming in", value: Money.format(inflow, decimals: false), valueColor: inflow > 0 ? Palette.acc : Palette.ink)
                    KeyStat(label: "Going out", value: Money.format(outflow, decimals: false))
                }
                if let low, acct.kind == .chequing || acct.kind == .savings {
                    KeyStat(label: "Lowest", value: Money.format(low.balance, decimals: false), note: low.day.short,
                            valueColor: low.isBelowAlert || low.balance < 0 ? Palette.warn : Palette.ink)
                }
                KeyStat(label: "In \(horizonLabel)", value: Money.format(endBal, decimals: false),
                        note: end.medium)
            }
            .help("Transfers between your own accounts aren't counted in Coming in and Going out.")
            // Held to a least width: while the window is being measured, the note's wrapping text would otherwise be
            // offered almost none, and ask for a height that pushes the page and the sidebar off the screen.
            if acct.kind == .chequing || acct.kind == .creditCard {
                spendingNote.frame(minWidth: 520, maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.top, 18).padding(.bottom, 22)
        .frame(maxWidth: Metrics.maxContent, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    /// Which account, and how far ahead.
    @ViewBuilder func accountAndRange(_ acct: Account) -> some View {
        Picker("Account", selection: Binding(get: { acct.id }, set: { store.cashFlowAccount = $0 })) {
            ForEach(store.data.accounts.filter { $0.kind != .mortgage }) { a in Text(a.name).tag(a.id) }
        }
        .menuField(width: 200)
        Picker("Show", selection: horizonState.projectedValue) {
            Text("30 days").tag(30); Text("60 days").tag(60); Text("90 days").tag(90); Text("1 year").tag(365)
            Text("5 years").tag(1825); Text("10 years").tag(3650); Text("20 years").tag(7300)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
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
        let past = pastRows(acct)
        let future = futureRows(acct)
        // One section per month; this month holds the past rows, the Today line, then what's coming.
        let pastByMonth = Dictionary(grouping: past, by: { $0.date.firstOfMonth })
        let futureByMonth = Dictionary(grouping: future, by: { $0.date.firstOfMonth })
        let months = Set(pastByMonth.keys).union(futureByMonth.keys).union([p.today.firstOfMonth]).sorted()

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    historyBar(acct)
                    if past.isEmpty {
                        HStack(spacing: 8) {
                            Text("Nothing for \(acct.name) \(history == nil ? "in the last 30 days" : "in this period").").font(Typo.body).foregroundStyle(Palette.mute)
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
                        Section {
                            if open { rowsView(before, acct) }
                            // The Today line stays even when its month is collapsed, so you never lose your place.
                            if month == p.today.firstOfMonth {
                                TodayMarker(balance: store.currentBalance(acct), day: p.today).id("today")
                            }
                            if open { rowsView(after, acct) }
                        } header: {
                            MonthHeader(month: month, rows: before + after, open: open,
                                        closing: month >= p.today.firstOfMonth ? p.balance(acct.id, on: min(month.lastOfMonth, end)) : nil) {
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
        }
    }

    /// How far back the ledger goes, and how many older transactions there are.
    @ViewBuilder func historyBar(_ acct: Account) -> some View {
        let start = historyStart(acct)
        let older = store.data.transactions.filter { $0.accountID == acct.id && $0.date < start && (showTransfers || !$0.isTransfer) }
        let oldest = store.data.transactions.filter { $0.accountID == acct.id }.map(\.date).min()
        if !older.isEmpty || history != nil {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 11)).foregroundStyle(Palette.faint)
                Text(older.isEmpty ? "Showing everything, from \(start.medium)."
                     : "Showing from \(start.medium). \(older.count) older transaction\(older.count == 1 ? "" : "s")\(oldest.map { ", back to \($0.medium)" } ?? "").")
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

    func rowsView(_ rows: [Row], _ acct: Account) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
            LedgerRow(row: r, alert: acct.lowBalanceAlert, isCash: acct.kind.isCash).separated(i > 0)
        }
    }

    func pastRows(_ acct: Account) -> [Row] {
        let p = store.projection
        return store.data.transactions
            .filter { $0.accountID == acct.id && $0.date >= historyStart(acct) && $0.date <= p.today && (showTransfers || !$0.isTransfer) }
            .sorted { $0.date < $1.date }
            .map { t in
                let cat = t.isTransfer ? "Transfer" : t.isSplit ? splitSummary(t) : store.data.category(t.categoryID)?.name
                return Row(id: t.id.uuidString, date: t.date, name: t.payee,
                           detail: [t.isManual ? "Added by you" : nil, cat ?? (t.needsReview ? "Needs a category" : nil),
                                    t.ruleID != nil ? "Matched to a scheduled item" : nil, t.foreignAmount,
                                    t.memo.isEmpty || !t.isManual ? nil : t.memo].compactMap { $0 }.joined(separator: " · "),
                           amount: t.amount, balance: t.bankBalance, glyph: t.needsReview ? .review : .cleared,
                           categoryID: t.categoryID, isTransfer: t.isTransfer, transactionID: t.id,
                           warnDetail: t.needsReview && cat == nil, isManual: t.isManual,
                           lines: t.lines ?? [], unassigned: t.isSplit ? t.unassigned : 0)
            }
    }

    /// e.g. "Split 3 ways: Groceries, Household"
    func splitSummary(_ t: FinanceCore.Transaction) -> String {
        var names: [String] = []
        for a in t.allocations {
            let n = store.data.category(a.categoryID)?.name ?? "No category"
            if !names.contains(n) { names.append(n) }
        }
        return "Split \((t.lines ?? []).count) ways: " + names.prefix(3).joined(separator: ", ") + (names.count > 3 ? "…" : "")
    }

    func futureRows(_ acct: Account) -> [Row] {
        let p = proj
        let end = self.end
        let skipped = p.skipped
            .filter { ($0.accountID == acct.id || $0.toAccountID == acct.id) && $0.date <= end && (showTransfers || !$0.isTransfer) }
            .map { it in
                Row(id: "skip|" + it.id, date: it.date, name: it.name,
                    detail: ["Skipped", it.detail].filter { !$0.isEmpty }.joined(separator: " · "),
                    amount: it.accountID == acct.id ? it.amount : -it.amount, balance: nil, glyph: .scheduled,
                    categoryID: it.categoryID, isTransfer: it.isTransfer && it.categoryID == nil, transactionID: nil,
                    source: it.source, item: it, skipped: true)
            }
        let scheduled = p.items(for: acct.id)
            .filter { $0.date <= end && (showTransfers || !$0.isTransfer) }
            .map { it in
                Row(id: it.id, date: it.date, name: it.name,
                    detail: [it.detail, store.billNote(it), it.isLate ? "Expected \(it.nominal.short), not in your statements yet" : nil,
                             it.movedReason]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                    amount: it.amount, balance: p.balance(acct.id, on: it.date),
                    glyph: it.isEstimate ? .estimate : .scheduled, categoryID: it.categoryID,
                    isTransfer: it.isTransfer && it.categoryID == nil, transactionID: nil, source: it.source,
                    warnDetail: it.isLate, item: it, lines: it.accountID == acct.id ? (it.lines ?? []) : [])
            }
        return (scheduled + skipped).sorted { ($0.date, $0.skipped ? 1 : 0) < ($1.date, $1.skipped ? 1 : 0) }
    }
}

/// Sticky month header with column titles and the month's totals.
struct MonthHeader: View {
    var month: Day
    var rows: [CashFlowView.Row]
    var open = true
    /// Balance at the end of the month (or of the range), shown in the Balance column.
    var closing: Cents? = nil
    var toggle: () -> Void = {}
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        // A skipped row stays in the list, crossed out, but isn't money in or out.
        let counted = rows.filter { !$0.skipped }
        let inflow = counted.filter { $0.amount > 0 && !$0.isTransfer }.reduce(0) { $0 + $1.amount }
        let outflow = counted.filter { $0.amount < 0 && !$0.isTransfer }.reduce(0) { $0 - $1.amount }
        let net = counted.reduce(0) { $0 + $1.amount }
        let count = counted.count
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.faint)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 10)
                    Text(month.monthYear).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                    Text("\(Money.format(inflow, decimals: false)) in · \(Money.format(outflow, decimals: false)) out"
                         + (open ? "" : " · \(count) \(count == 1 ? "item" : "items")"))
                        .font(Typo.label).foregroundStyle(Palette.faint).monospacedDigit()
                    Spacer()
                    if open {
                        Text("Amount").font(Typo.label).foregroundStyle(Palette.faint).frame(width: 110, alignment: .trailing)
                        Text("Balance").font(Typo.label).foregroundStyle(Palette.faint).frame(width: 110, alignment: .trailing)
                    } else {
                        // Collapsed: the month's net change, and where the balance ends up.
                        MoneyText(cents: net, sign: true, weight: .regular, muted: true).frame(width: 110, alignment: .trailing)
                        Group {
                            if let closing { MoneyText(cents: closing, weight: .medium) } else { Text("") }
                        }
                        .frame(width: 110, alignment: .trailing)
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

struct LedgerRow: View {
    @Environment(Store.self) private var store
    var row: CashFlowView.Row
    var alert: Cents?
    /// Below zero is only a problem for cash; cards and loans are negative by nature.
    var isCash = true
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
        let sign: Cents = row.amount < 0 ? -1 : 1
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
        .padding(.trailing, 110 + 12 + Self.menuWidth + 12)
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
            StatusGlyph(kind: row.glyph).frame(width: 12)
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
            if let id = row.transactionID, row.glyph == .review { CategoryMenu(transactionID: id) }
            MoneyText(cents: row.amount, sign: true, weight: row.isTransfer ? .medium : .semibold, muted: row.isTransfer || row.skipped)
                .strikethrough(row.skipped, color: Palette.faint)
                .frame(width: 110, alignment: .trailing)
            balanceText.frame(width: 110, alignment: .trailing)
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
        guard let i = store.data.transactions.firstIndex(where: { $0.id == transactionID }) else { return }
        store.data.transactions[i].categoryID = c
        store.data.transactions[i].isTransfer = transfer
        store.data.transactions[i].needsReview = false
    }
}
