import SwiftUI
import FinanceCore

/// Where the money went in a month, a year or a run of days, by category, set against another period. Read-only: it shows what's
/// recorded, counted as the Budget counts it (`WhereItWent`).
struct WhereItWentView: View {
    @Environment(Store.self) private var store
    /// A test copy given FINANCES_WHERE_SPAN starts on that span, for a picture (`Span.asked`).
    private let spanState = State<Span>(initialValue: Span.asked?.span ?? .month)
    private var span: Span { get { spanState.wrappedValue } nonmutating set { spanState.wrappedValue = newValue } }
    /// The dates chosen for `.chosen`; until then, this month so far.
    private let chosenState = State<SpendingPeriod?>(initialValue: Span.asked?.dates)
    private var chosen: SpendingPeriod? { get { chosenState.wrappedValue } nonmutating set { chosenState.wrappedValue = newValue } }
    private let offsetState = State<Int>(initialValue: 0)
    private var offset: Int { get { offsetState.wrappedValue } nonmutating set { offsetState.wrappedValue = newValue } }
    private let comparisonState = State<Comparison>(initialValue: .previous)
    private var comparison: Comparison {
        get { comparisonState.wrappedValue } nonmutating set { comparisonState.wrappedValue = newValue }
    }
    private let openState = State<Set<String>>(initialValue: [])
    private var open: Set<String> { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }
    private let shownState = State<Shown?>(initialValue: nil)
    /// Spending by payee rather than by category. A test copy given FINANCES_WHERE_BY=payee starts there, for a picture.
    private let byPayeeState = State<Bool>(
        initialValue: Store.isTestCopy && ProcessInfo.processInfo.environment["FINANCES_WHERE_BY"] == "payee")
    private var byPayee: Bool { get { byPayeeState.wrappedValue } nonmutating set { byPayeeState.wrappedValue = newValue } }
    /// The one account counted, or nil for every account.
    private let accountState = State<UUID?>(initialValue: nil)
    /// The account picked, while it's still there.
    var account: Account? { accountState.wrappedValue.flatMap { store.data.account($0) } }

    /// A row whose transactions are listed in a sheet.
    struct Shown: Identifiable {
        var row: WhereItWent.Row
        var moneyIn: Bool
        var id: String { "\(moneyIn)|\(row.id)" }
    }

    /// What the Show menu offers: a calendar month or year, stepped with the arrows, or a run of days.
    enum Span: String, CaseIterable, Identifiable {
        case month, year, last30, last90, yearToDate, chosen
        var id: String { rawValue }

        var label: String {
            switch self {
            case .month: "Month"
            case .year: "Year"
            case .last30: "Last 30 days"
            case .last90: "Last 90 days"
            case .yearToDate: "Year to date"
            case .chosen: "Dates you choose"
            }
        }

        /// FINANCES_WHERE_SPAN in a test copy: a span's name, or "2026-11-25...2026-12-05" for chosen dates.
        @MainActor static var asked: (span: Span, dates: SpendingPeriod?)? {
            guard Store.isTestCopy, let v = ProcessInfo.processInfo.environment["FINANCES_WHERE_SPAN"] else { return nil }
            let ends = v.components(separatedBy: "...").compactMap(Day.init(iso:))
            if ends.count == 2 { return (.chosen, SpendingPeriod(from: ends[0], through: ends[1])) }
            return Span(rawValue: v).map { ($0, nil) }
        }
    }

    var period: SpendingPeriod {
        let today = store.today
        switch span {
        case .month: return SpendingPeriod(.month, containing: today).moved(by: offset)
        case .year: return SpendingPeriod(.year, containing: today).moved(by: offset)
        case .last30: return .lastDays(30, endingOn: today)
        case .last90: return .lastDays(90, endingOn: today)
        case .yearToDate: return .yearToDate(today)
        case .chosen: return chosen ?? SpendingPeriod(from: today.firstOfMonth, through: today)
        }
    }

    var body: some View {
        let p = period
        let w = WhereItWent(store.data, period: p, comparedWith: comparison.period(for: p), accounts: AccountFilter(account?.id))
        Page {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                intro(w)
                Spacer(minLength: 0)
                accountPicker(w)
            }
            totals(w)
            section(w, rows: byPayee ? w.payees(store.data, moneyIn: false) : w.out, moneyIn: false)
            section(w, rows: w.in, moneyIn: true)
        }
        .navigationTitle("Where it went")
        .navigationSubtitle(name(p))
        .toolbar { toolbar(p) }
        .onAppear { openAsked(w) }
        .sheet(item: shownState.projectedValue) { s in
            WhereItWentSheet(row: s.row, moneyIn: s.moneyIn, period: p, compared: w.compared, accounts: w.accounts)
        }
    }

    /// A test copy can open on one account, by name: FINANCES_WHERE_ACCOUNT="Rewards Visa", and on a category's list:
    /// FINANCES_WHERE="Groceries".
    func openAsked(_ w: WhereItWent) {
        guard Store.isTestCopy else { return }
        let env = ProcessInfo.processInfo.environment
        if let name = env["FINANCES_WHERE_ACCOUNT"] { accountState.wrappedValue = store.data.accounts.first { $0.name == name }?.id }
        guard let name = env["FINANCES_WHERE"] else { return }
        if let r = Self.everyRow(w.out).first(where: { $0.name == name }) { shownState.wrappedValue = Shown(row: r, moneyIn: false) }
        else if let r = Self.everyRow(w.in).first(where: { $0.name == name }) { shownState.wrappedValue = Shown(row: r, moneyIn: true) }
    }

    // MARK: Top

    /// "December 2026 so far" while a month or year is still going. A run of days says its own dates.
    func name(_ p: SpendingPeriod) -> String { p.kind != .days && p.contains(store.today) ? "\(p.name) so far" : p.name }

    /// "in December 2026", "on Dec 7, 2026" or "in Nov 8 – Dec 7, 2026 (30 days)".
    func during(_ p: SpendingPeriod) -> String {
        p.kind != .days ? "in \(name(p))" : p.days == 1 ? "on \(p.name)" : "in \(p.name) (\(p.days) days)"
    }

    /// "November", "2025" or a run of days by its dates, for the notes under the totals.
    func short(_ p: SpendingPeriod) -> String {
        switch p.kind {
        case .month: p.first.monthName
        case .year: "\(p.first.year)"
        case .days: p.name
        }
    }

    func intro(_ w: WhereItWent) -> some View {
        let what = account.map { "What came into and went out of \($0.name)" } ?? "What came in and what went out"
        return Text("\(what) \(during(w.period)), by category, from what's recorded."
                    + (w.compared.map { " Set against \(name($0))." } ?? ""))
            .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
    }

    func totals(_ w: WhereItWent) -> some View {
        let kept = w.moneyIn.amount - w.moneyOut.amount
        let keptThen = w.moneyIn.compared.flatMap { i in w.moneyOut.compared.map { i - $0 } }
        return StatStrip {
            KeyStat(label: "Came in", value: dollars(w.moneyIn.amount), note: note(w.moneyIn.compared, w.compared))
            KeyStat(label: "Went out", value: dollars(w.moneyOut.amount), note: note(w.moneyOut.compared, w.compared))
            KeyStat(label: kept >= 0 ? "Left over" : "More went out than came in", value: dollars(abs(kept)),
                    note: keptThen.map { then in
                        let name = w.compared.map(short) ?? ""
                        return then >= 0 ? "\(dollars(then)) left over in \(name)" : "\(dollars(-then)) short in \(name)"
                    })
        }
        .padding(.vertical, 4)
    }

    func note(_ then: Cents?, _ other: SpendingPeriod?) -> String? {
        guard let then, let other else { return nil }
        return "\(dollars(then)) in \(short(other))"
    }

    /// Every account, or one: the accounts with anything counted in the periods shown, and the one picked.
    func accountPicker(_ w: WhereItWent) -> some View {
        let listed = WhereItWent.accounts(store.data, in: [w.period] + (w.compared.map { [$0] } ?? []),
                                          order: store.groupLayout.order)
        let shown = listed + (account.map { a in listed.contains { $0.id == a.id } ? [] : [a] } ?? [])
        // Bound to the account still there, so a deleted one reads as All accounts, as the figures do.
        return Picker("Accounts", selection: Binding(get: { account?.id }, set: { accountState.wrappedValue = $0 })) {
            Text("All accounts").tag(UUID?.none)
            Divider()
            ForEach(shown) { a in Text(a.name).tag(UUID?.some(a.id)) }
        }
        .pickerStyle(.menu).labelsHidden().fixedSize()
        .help("Show what went through every account, or one account or card")
    }

    // MARK: Rows

    @ViewBuilder
    func section(_ w: WhereItWent, rows: [WhereItWent.Row], moneyIn: Bool) -> some View {
        let payees = byPayee && !moneyIn
        PageSection(title: moneyIn ? "Where it came from" : "Where it went",
                    subtitle: moneyIn ? "Pay and other money in. Moves between your own accounts aren't counted."
                        : payees ? "Spending by who you paid, largest first. Money back, like a refund, comes off what you "
                        + "spent there. Click a payee to see what's in it."
                        : "Spending by category, largest first. Money back, like a refund, comes off its category. "
                        + "Click a category to see what's in it.") {
            if !moneyIn {
                Picker("Spending by", selection: byPayeeState.projectedValue) {
                    Text("Category").tag(false)
                    Text("Payee").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Show spending by category or by who you paid")
            }
        } content: {
            if rows.isEmpty {
                Text(moneyIn ? "Nothing came in." : "Nothing went out.").font(Typo.body).foregroundStyle(Palette.faint)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    header(w, first: payees ? "Payee" : "Category")
                    // Every level counts: a refund can leave a parent smaller than a category inside it.
                    let largest = max(1, Self.everyRow(rows).map(\.amount).max() ?? 1)
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        VStack(spacing: 0) {
                            ForEach(shown(r, depth: 0), id: \.row.id) { item in
                                row(item.row, depth: item.depth, largest: largest, moneyIn: moneyIn, compared: w.compared != nil)
                            }
                        }
                        .separated(i > 0)
                    }
                }
            }
        }
    }

    /// A row and, while it's unfolded, the rows inside it, down every level.
    func shown(_ r: WhereItWent.Row, depth: Int) -> [(row: WhereItWent.Row, depth: Int)] {
        [(r, depth)] + (open.contains(r.id) ? r.children.flatMap { shown($0, depth: depth + 1) } : [])
    }

    static func everyRow(_ rows: [WhereItWent.Row]) -> [WhereItWent.Row] { rows.flatMap { [$0] + everyRow($0.children) } }

    func header(_ w: WhereItWent, first: String) -> some View {
        HStack(spacing: 12) {
            ColumnHeader(text: first)
            ColumnHeader(text: column(w.period), alignment: .trailing).frame(width: Self.amountWidth)
            if let c = w.compared {
                ColumnHeader(text: column(c), alignment: .trailing)
                    .frame(width: Self.amountWidth)
                ColumnHeader(text: "Change", alignment: .trailing).frame(width: Self.changeWidth)
            }
        }
        .padding(.bottom, 6)
    }

    /// "Dec 2026 so far", "Nov 2026" or "2025"; a run of days on two lines, its dates over its year: "Nov 8 – Dec 7" and
    /// "2026", or "2025–2026" across a year end.
    func column(_ p: SpendingPeriod) -> String {
        switch p.kind {
        case .month, .year:
            return (p.kind == .month ? p.first.monthYear : "\(p.first.year)") + (p.contains(store.today) ? " so far" : "")
        case .days:
            let dates = p.days == 1 ? p.first.monthDay : "\(p.first.monthDay) – \(p.last.monthDay)"
            let years = p.first.year == p.last.year ? "\(p.first.year)" : "\(p.first.year)–\(p.last.year)"
            return "\(dates)\n\(years)"
        }
    }

    static let amountWidth: CGFloat = 104
    static let changeWidth: CGFloat = 130
    static let barWidth: CGFloat = 120

    func row(_ r: WhereItWent.Row, depth: Int, largest: Cents, moneyIn: Bool, compared: Bool) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                if !r.children.isEmpty {
                    Button { if open.contains(r.id) { open.remove(r.id) } else { open.insert(r.id) } } label: {
                        Image(systemName: open.contains(r.id) ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.mute).frame(width: 14, height: 14)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(open.contains(r.id) ? "Hide what's inside \(r.name)" : "Show what's inside \(r.name)")
                } else {
                    Color.clear.frame(width: 14, height: 1)
                }
                Button { shownState.wrappedValue = Shown(row: r, moneyIn: moneyIn) } label: {
                    Text(r.name).font(depth == 0 ? Typo.bodyMedium : Typo.body)
                        .foregroundStyle(r.isNotFiled ? Palette.mute : Palette.ink).lineLimit(1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("See what's in \(r.name)")
            }
            .padding(.leading, CGFloat(depth) * 20)
            Spacer(minLength: 8)
            bar(r.amount, largest: largest).frame(width: Self.barWidth)
            amount(r.amount, moneyIn: moneyIn).frame(width: Self.amountWidth, alignment: .trailing)
            if compared {
                Group {
                    if let c = r.compared { amount(c, moneyIn: moneyIn, muted: true) } else { Text("") }
                }
                .frame(width: Self.amountWidth, alignment: .trailing)
                Text(change(SpendingChange(r.amount, comparedWith: r.compared), moneyIn: moneyIn))
                    .font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
                    .frame(width: Self.changeWidth, alignment: .trailing)
            }
        }
        .frame(minHeight: depth == 0 ? 40 : 32)
    }

    func bar(_ cents: Cents, largest: Cents) -> some View {
        GeometryReader { g in
            Capsule().fill(Palette.field).frame(height: 6)
                .overlay(alignment: .leading) {
                    Capsule().fill(Palette.acc.opacity(0.7))
                        .frame(width: g.size.width * CGFloat(max(0, cents)) / CGFloat(largest), height: 6)
                }
                .frame(maxHeight: .infinity)
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }

    /// Money out shows as spent; a category that got more back than went out says so.
    func amount(_ cents: Cents, moneyIn: Bool, muted: Bool = false) -> some View {
        Text(!moneyIn && cents < 0 ? "\(dollars(-cents)) back" : dollars(cents))
            .font(Typo.body).monospacedDigit().foregroundStyle(muted ? Palette.mute : Palette.ink).lineLimit(1)
    }

    func change(_ c: SpendingChange, moneyIn: Bool) -> String {
        switch c {
        case .more(let d): "\(dollars(d)) more"
        case .less(let d): "\(dollars(d)) less"
        case .aboutTheSame: "about the same"
        case .new: moneyIn ? "new" : "none before"
        case .none: ""
        }
    }

    // MARK: Toolbar

    /// "Against last month", "Against last year", "Against the day before" or "Against the 30 days before".
    func previousLabel(_ p: SpendingPeriod) -> String {
        switch p.kind {
        case .month: "Against last month"
        case .year: "Against last year"
        case .days: p.days == 1 ? "Against the day before" : "Against the \(p.days) days before"
        }
    }

    /// One end of the chosen dates, keeping the other where it is.
    func chosenEnd(_ p: SpendingPeriod, first: Bool) -> Binding<Date> {
        Binding(get: { (first ? p.first : p.last).date }, set: { d in
            chosen = first ? SpendingPeriod(from: Day.today(d), through: p.last) : SpendingPeriod(from: p.first, through: Day.today(d))
        })
    }

    @ToolbarContentBuilder
    func toolbar(_ p: SpendingPeriod) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("Show", selection: Binding(get: { span }, set: { span = $0; offset = 0 })) {
                ForEach(Span.allCases) { s in
                    Text(s.label).tag(s)
                    if s == .year { Divider() }
                }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            .help("Show a month, a year, or a run of days")
            if span == .chosen {
                DatePicker("From", selection: chosenEnd(p, first: true), in: ...p.last.date, displayedComponents: .date)
                    .datePickerStyle(.field).labelsHidden().fixedSize().help("The first day counted")
                DatePicker("To", selection: chosenEnd(p, first: false), in: p.first.date..., displayedComponents: .date)
                    .datePickerStyle(.field).labelsHidden().fixedSize().help("The last day counted")
            }
            if span == .month || span == .year {
                let unit = span == .month ? "month" : "year"
                ControlGroup {
                    Button { offset -= 1 } label: { Label("Previous \(unit)", systemImage: "chevron.left") }
                    Button { offset += 1 } label: { Label("Next \(unit)", systemImage: "chevron.right") }
                        .disabled(offset >= 0)
                }
            }
            Picker("Compared with", selection: comparisonState.projectedValue) {
                Text(previousLabel(p)).tag(Comparison.previous)
                if p.kind != .year {
                    Text(p.kind == .month ? "Against the same month last year" : "Against the same dates last year")
                        .tag(Comparison.yearEarlier)
                }
                Text("Against nothing").tag(Comparison.nothing)
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            .help("What to set this \(p.kind == .month ? "month" : p.kind == .year ? "year" : "run of days") against")
            .onChange(of: span) { _, s in if s == .year && comparison == .yearEarlier { comparison = .previous } }
        }
    }
}

/// The transactions behind a row, for the period or the one it's set against. Clicking one opens it.
struct WhereItWentSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var row: WhereItWent.Row
    var moneyIn: Bool
    var period: SpendingPeriod
    var compared: SpendingPeriod?
    var accounts: AccountFilter
    private let showingThenState = State<Bool>(initialValue: false)

    var body: some View {
        let p = showingThenState.wrappedValue ? (compared ?? period) : period
        let entries = WhereItWent.entries(store.data, period: p, row: row, moneyIn: moneyIn, accounts: accounts)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.name).font(Typo.section)
                    let count = WhereItWent.transactionCount(entries)
                    Text("\(count) transaction\(count == 1 ? "" : "s") in \(p.name)")
                        .font(Typo.secondary).foregroundStyle(Palette.mute)
                }
                Spacer()
                if let c = compared {
                    Picker("Period", selection: showingThenState.projectedValue) {
                        Text(period.name).tag(false)
                        Text(c.name).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            if !moneyIn && row.categoryID != nil {
                CategoryTrendChart(trend: CategoryTrend(store.data, categories: CategoryTrend.categories(of: row, in: store.data),
                                                        endingIn: p.last, today: store.today, accounts: accounts))
            }
            ScrollView {
                VStack(spacing: 0) {
                    if entries.isEmpty {
                        Text("Nothing here in \(p.name).").font(Typo.secondary).foregroundStyle(Palette.faint)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                    }
                    ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                        Button { open(e.transactionID) } label: {
                            HStack(spacing: 12) {
                                Text(e.date.medium).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                                    .frame(width: 96, alignment: .leading)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(e.line ?? e.payee).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                                    Text([e.line != nil ? e.payee : nil, store.accountName(e.accountID)].compactMap { $0 }
                                        .joined(separator: " · "))
                                        .font(Typo.secondary).foregroundStyle(Palette.faint).lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                MoneyText(cents: e.amount, sign: true, weight: .regular)
                            }
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Open this transaction")
                        .separated(i > 0)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: !moneyIn && row.categoryID != nil ? 700 : 520)
    }

    /// Closes this list first: the transaction opens in a sheet of its own.
    func open(_ id: UUID) {
        dismiss()
        DispatchQueue.main.async { store.edit(id) }
    }
}
