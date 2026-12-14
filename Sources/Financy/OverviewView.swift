import SwiftUI
import Charts
import FinanceCore

struct OverviewView: View {
    @Environment(Store.self) private var store
    private let rangeState = State<Int>(initialValue: 90)
    private var range: Int { get { rangeState.wrappedValue } nonmutating set { rangeState.wrappedValue = newValue } }

    var noChequing: some View {
        EmptyState(title: "Add a chequing account", message: "Overview follows your main chequing account.",
                   systemImage: "building.columns", actionTitle: "Open Settings") { store.open(.settings) }
    }

    var body: some View {
        Group {
            if let acct = store.mainAccount {
                Page {
                    PaydayCheckInCard()
                    Hero(account: acct)
                    ToReviewCard()
                    NextStepsCard()
                    DueToday(mainAccount: acct.id)
                    PageSection(title: "\(acct.name) balance", subtitle: "From your statements up to today, then projected") {
                        Picker("Range", selection: rangeState.projectedValue) {
                            Text("3 months").tag(90); Text("6 months").tag(182); Text("1 year").tag(365)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    } content: {
                        BalanceChart(accountID: acct.id, alert: acct.lowBalanceAlert, days: range)
                            .frame(height: 240).padding(.top, 10)
                    }
                    HStack(alignment: .top, spacing: 48) {
                        ComingUp(mainAccount: acct.id).frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: Metrics.sectionGap) {
                            AtAGlance()
                            StatementsList(title: "Statements")
                            BudgetGlance()
                        }
                        .frame(width: 300)
                    }
                }
            } else if store.data.settings.nextSteps == true, !store.showingSample {
                // A setup can end with only savings or a card: what's left to do, and what's to review, still show.
                Page {
                    ToReviewCard()
                    NextStepsCard()
                    noChequing.padding(.top, 24)
                    StatementsList(title: "Statements").frame(maxWidth: 420)
                }
            } else if !store.freshness.isEmpty || store.data.toReviewCount > 0 {
                // Savings, cards or loans without a chequing account still show how far their statements go, and
                // what's waiting to be reviewed.
                Page {
                    ToReviewCard()
                    noChequing.padding(.top, 24)
                    StatementsList(title: "Statements").frame(maxWidth: 420)
                }
            } else {
                noChequing
            }
        }
        .navigationTitle("Overview")
        .navigationSubtitle(store.today.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { store.showImporter = true } label: { Label("Import statements", systemImage: "tray.and.arrow.down") }
                    .help("Import statements (⌘I)")
            }
        }
    }
}

// MARK: - To review

/// What imports brought in that still needs a category, with the way to Import's queue. Gone once it's all cleared.
struct ToReviewCard: View {
    @Environment(Store.self) private var store

    var body: some View {
        let count = store.data.toReviewCount
        if count > 0, !store.showingSample {
            HStack(spacing: 14) {
                Image(systemName: "tray.full")
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.warn)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Palette.warnSoft))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(count) to review").font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                    Text("New transactions that don't have a category yet. Choose one for each, or leave it as is.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute)
                }
                Spacer(minLength: 16)
                Button("Review") { store.openReview() }.buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line, lineWidth: 1))
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Next steps

/// What's left once the setup is done, picked from what the statements showed. It stays until it's all done or
/// hidden, so nothing offered at the end of the setup is lost by leaving it.
struct NextStepsCard: View {
    @Environment(Store.self) private var store
    private let connectingState = State<Bool>(initialValue: false)
    private var connecting: Bool { get { connectingState.wrappedValue } nonmutating set { connectingState.wrappedValue = newValue } }

    var body: some View {
        let next = store.data.nextSteps(assistantConnected: assistantConnected)
        if store.data.settings.nextSteps == true, !store.showingSample, !next.allDone {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Next steps").font(Typo.section)
                    Text("\(next.done) of \(next.steps.count) done").font(Typo.secondary).foregroundStyle(Palette.mute)
                    Spacer()
                    LinkButton(title: "Hide") { hide() }
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.soft)
                        Capsule().fill(Palette.acc).frame(width: g.size.width * CGFloat(next.done) / CGFloat(max(next.steps.count, 1)))
                    }
                }
                .frame(height: 4)
                .accessibilityHidden(true)
                VStack(spacing: 0) {
                    ForEach(next.steps) { step in
                        row(step)
                        if step.id != next.steps.last?.id { Hairline() }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line, lineWidth: 1))
            .sheet(isPresented: connectingState.projectedValue) { ConnectSheet(close: { connecting = false }) }
        }
    }

    func row(_ step: NextSteps.Step) -> some View {
        HStack(spacing: 12) {
            ZStack {
                if step.done {
                    Circle().fill(Palette.accSoft)
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.acc)
                } else {
                    Circle().strokeBorder(Palette.field, lineWidth: 1.5)
                }
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.title).font(Typo.bodyMedium).foregroundStyle(step.done ? Palette.mute : Palette.ink)
                Text(step.detail).font(Typo.secondary).foregroundStyle(Palette.faint)
            }
            Spacer(minLength: 12)
            if !step.done { LinkButton(title: action(step.kind)) { act(step.kind) } }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(step.title)\(step.done ? ", done" : "")")
    }

    func action(_ kind: NextSteps.Kind) -> String {
        switch kind {
        case .statements, .olderDownload: "Import"
        case .regular: "Open Scheduled"
        case .pay: "Open Pay"
        case .bill: "Open Bills"
        case .mortgage: "Set it up"
        case .budget: "Open Budget"
        case .assistant: "Connect"
        }
    }

    func act(_ kind: NextSteps.Kind) {
        switch kind {
        case .statements, .olderDownload: store.showImporter = true
        case .regular: store.open(.recurring)
        case .pay: store.open(.pay)
        case .bill: store.open(.bills)
        case .mortgage: store.open(.mortgage)
        case .budget: store.open(.budget)
        case .assistant: connecting = true
        }
    }

    /// One has talked to the app lately, or Claude's settings start this copy's connector.
    var assistantConnected: Bool {
        if store.assistantPresence.isConnected(at: .now) { return true }
        guard let config = ConnectTarget.claudeConfig,
              case .connected = AssistantConnect.standing(at: config, connector: ConnectTarget.connector) else { return false }
        return true
    }

    func hide() {
        store.data.settings.nextSteps = false
        store.notify("Next steps hidden.", undo: { store.data.settings.nextSteps = true })
    }
}

// MARK: - Hero

/// The low point over the look-ahead window, why it happens, and anything worse further out.
struct Hero: View {
    @Environment(Store.self) private var store
    var account: Account

    var body: some View {
        let p = store.projection
        let days = store.data.settings.lookAheadDays
        let low = p.lowPoint(account.id, within: days, alert: account.lowBalanceAlert)
        HStack(alignment: .top, spacing: 40) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(account.name), lowest balance in the next \(days) days")
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
                LateHeadlineNote(account: account)
                if let low {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(Money.format(low.balance, decimals: false))
                            .font(Typo.hero).tracking(-0.4).monospacedDigit()
                            .foregroundStyle(low.isBelowAlert || low.balance < 0 ? Palette.warn : Palette.ink)
                        Text(low.day == store.today ? "today" : "on \(low.day.short)")
                            .font(Typo.heroAside).foregroundStyle(Palette.mute)
                    }
                    Text(explanation(low))
                        .font(Typo.body).foregroundStyle(Palette.mute)
                        .lineSpacing(2)
                        .frame(maxWidth: 600, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let neg = p.firstDay(account.id, below: 0), neg.day > store.today {
                    // Extra mortgage payments are the plan's to change, so they're named when some come out of
                    // this account before then.
                    let extras = p.items.contains { item in
                        guard case .mortgageExtra = item.source else { return false }
                        return item.accountID == account.id && item.date >= store.today && item.date <= neg.day
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Palette.warn)
                        Text("Goes below $0 on \(neg.day.medium) if everything goes as planned\(extras ? ", including the extra mortgage payments" : "").")
                            .font(Typo.body).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if extras {
                            LinkButton(title: "Review extra payments") { store.open(.mortgage) }
                        } else {
                            LinkButton(title: "Open Cash flow") { store.open(.cashFlow, account: account.id) }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.warnSoft))
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 16) {
                MiniStat(label: "Today", value: Money.format(store.currentBalance(account)))
                if let pay = nextIncome() {
                    MiniStat(label: "Next pay, \(relativeDay(pay.date, today: store.today))",
                             value: Money.format(pay.amount, sign: true, decimals: false), color: Palette.acc)
                }
            }
        }
    }

    func count(_ n: Int) -> String { n < 10 ? ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"][n] : "\(n)" }

    func nextIncome() -> ProjectedItem? {
        store.projection.items(for: account.id).first { $0.amount > 0 && !$0.isTransfer }
    }

    /// "$500 above your $300 alert. It reaches that after Mastercard $350 on Fri Dec 11 and insurance $140 on
    /// Mon Dec 14, before your pay on Tue Dec 15."
    func explanation(_ low: LowPoint) -> String {
        var s: [String] = []
        if let a = low.alert {
            s.append(low.balance < a
                     ? "That's \(Money.format(a - low.balance, decimals: false)) under your \(Money.format(a, decimals: false)) alert."
                     : "\(Money.format(low.balance - a, decimals: false)) above your \(Money.format(a, decimals: false)) alert.")
        }
        guard low.day > store.today else { return s.joined(separator: " ") }
        let items = store.projection.items(for: account.id)
        let window = items.filter { $0.date > low.day.adding(days: -8) && $0.date <= low.day && $0.amount <= -20_000 }
        // Same payee twice (two card payments, say) reads better as one total.
        // In steps, with its type written out: as one expression it's by far the slowest in the app to compile.
        var groups: [(name: String, total: Cents, items: [ProjectedItem])] = []
        for (name, group) in Dictionary(grouping: window, by: \.name) {
            let total: Cents = -group.reduce(0) { $0 + $1.amount }
            groups.append((name: name, total: total, items: group.sorted { $0.date < $1.date }))
        }
        let largest = groups.sorted { $0.total > $1.total }.prefix(3)
        let byName = largest.sorted { $0.items[0].date < $1.items[0].date }
        if !byName.isEmpty {
            let list = byName.map { g in
                g.items.count == 1 ? "\(g.name) \(Money.format(g.total, decimals: false)) on \(g.items[0].date.short)"
                                   : "\(count(g.items.count)) \(g.name)s totalling \(Money.format(g.total, decimals: false))"
            }
            var line = "It reaches that after " + ListFormatter.localizedString(byJoining: list)
            if let pay = items.first(where: { $0.amount > 0 && !$0.isTransfer && $0.date > low.day }) {
                line += ", before \(pay.name) pays on \(pay.date.short)"
            }
            s.append(line + ".")
        }
        return s.joined(separator: " ")
    }
}

struct MiniStat: View {
    var label: String
    var value: String
    var color: Color = Palette.ink
    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(label).font(Typo.secondary).foregroundStyle(Palette.mute)
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(color)
        }
    }
}

// MARK: - Balance chart

struct BalanceChart: View {
    @Environment(Store.self) private var store
    var accountID: UUID
    var alert: Cents?
    var days: Int
    private let hoverState = State<Date?>(initialValue: nil)
    private var hover: Date? { get { hoverState.wrappedValue } nonmutating set { hoverState.wrappedValue = newValue } }

    struct Pt: Identifiable { var id: Int; var day: Day; var date: Date; var value: Double; var actual: Bool }

    var body: some View {
        let p = store.projection
        let pts = points()
        let projected = pts.filter { !$0.actual }
        let low = p.lowPoint(accountID, within: days, alert: alert)
        let (lo, hi) = domain(pts.map(\.value) + [alert.map { Double($0) / 100 } ?? 0, 0])
        let hovered = hover.flatMap { h in pts.min { abs($0.date.timeIntervalSince(h)) < abs($1.date.timeIntervalSince(h)) } }

        Chart {
            ForEach(projected) { pt in
                AreaMark(x: .value("Date", pt.date), yStart: .value("Base", lo), yEnd: .value("Balance", pt.value))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(LinearGradient(colors: [Palette.acc.opacity(0.16), Palette.acc.opacity(0.0)],
                                                    startPoint: .top, endPoint: .bottom))
            }
            ForEach(pts) { pt in
                LineMark(x: .value("Date", pt.date), y: .value("Balance", pt.value),
                         series: .value("Series", pt.actual ? "Actual" : "Projected"))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(pt.actual ? Palette.ink : Palette.acc)
                    .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
            }
            if lo < 0 {
                RuleMark(y: .value("Zero", 0)).foregroundStyle(Palette.mute.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1))
            }
            if let a = alert {
                RuleMark(y: .value("Alert", Double(a) / 100))
                    .foregroundStyle(Palette.warn.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .leading, spacing: 3) {
                        Text("Alert \(Money.format(a, decimals: false))").font(Typo.micro).foregroundStyle(Palette.warn)
                    }
            }
            RuleMark(x: .value("Today", p.today.date))
                .foregroundStyle(Palette.faint.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .annotation(position: .top, alignment: .center, spacing: 4) {
                    Text("Today").font(Typo.micro).foregroundStyle(Palette.mute)
                }
            if let low, hovered == nil {
                // Near the right edge the label sits to the left of the point, clear of the month labels.
                let nearEnd = p.today.days(until: low.day) > days * 85 / 100
                PointMark(x: .value("Date", low.day.date), y: .value("Balance", Double(low.balance) / 100))
                    .symbolSize(36)
                    .foregroundStyle(low.isBelowAlert ? Palette.warn : Palette.acc)
                    .annotation(position: nearEnd ? .leading : .bottom, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text("Low \(Money.format(low.balance, decimals: false))")
                            .font(Typo.label).foregroundStyle(Palette.ink)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Palette.bg.opacity(0.9)))
                    }
            }
            if let h = hovered {
                RuleMark(x: .value("Hover", h.date)).foregroundStyle(Palette.ink.opacity(0.25)).lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Date", h.date), y: .value("Balance", h.value))
                    .symbolSize(40).foregroundStyle(h.actual ? Palette.ink : Palette.acc)
                    .annotation(position: .top, spacing: 8, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTooltip(day: h.day, balance: Int((h.value * 100).rounded()), actual: h.actual,
                                     items: h.actual ? [] : p.items(for: accountID).filter { $0.date == h.day })
                    }
            }
        }
        .chartYScale(domain: lo...hi)
        .chartXScale(domain: (pts.first?.date ?? p.today.date)...(pts.last?.date ?? p.today.date))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.line)
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(Money.compact(Int(d * 100))).font(Typo.micro).foregroundStyle(Palette.faint) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { v in
                AxisValueLabel(format: .dateTime.month(.abbreviated), centered: false)
                    .font(Typo.micro).foregroundStyle(Palette.faint)
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { loc in
                        // Click a point to see that day.
                        guard let frame = proxy.plotFrame,
                              let at = proxy.value(atX: loc.x - geo[frame].origin.x, as: Date.self) else { return }
                        store.openDay(Day.today(at), span: .day)
                    }
                    .help("Click to see that day")
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            guard let frame = proxy.plotFrame else { return }
                            hover = proxy.value(atX: loc.x - geo[frame].origin.x, as: Date.self)
                        case .ended:
                            hover = nil
                        }
                    }
            }
        }
        .accessibilityLabel("Balance chart")
        .accessibilityValue(low.map { "Lowest \(Money.format($0.balance, decimals: false)) on \($0.day.medium)" } ?? "")
    }

    func points() -> [Pt] {
        let p = store.projection
        // Past: the bank's own running balance from imports, last value each day.
        var pastByDay: [Day: Cents] = [:]
        for t in store.data.transactions where t.accountID == accountID && t.bankBalance != nil
            && t.date >= p.today.adding(days: -30) && t.date < p.today {
            pastByDay[t.date] = t.bankBalance!
        }
        var pts: [Pt] = []
        for (i, d) in pastByDay.keys.sorted().enumerated() {
            pts.append(Pt(id: i, day: d, date: d.date, value: Double(pastByDay[d]!) / 100, actual: true))
        }
        let base = pts.count
        if base > 0, let first = p.daily[accountID]?.first {
            // Join the actual line to today's balance so there's no gap.
            pts.append(Pt(id: base, day: first.day, date: first.day.date, value: Double(first.balance) / 100, actual: true))
        }
        for (i, b) in (p.daily[accountID] ?? []).prefix(days + 1).enumerated() {
            pts.append(Pt(id: base + 1 + i, day: b.day, date: b.day.date, value: Double(b.balance) / 100, actual: false))
        }
        return pts
    }

    /// Rounds the range out to friendly steps so the gridlines land on round numbers.
    func domain(_ values: [Double]) -> (Double, Double) {
        let mn = values.min() ?? 0, mx = values.max() ?? 1
        let span = max(mx - mn, 100)
        let raw = span / 4
        let mag = pow(10, floor(log10(raw)))
        let step = [1, 2, 2.5, 5, 10].map { $0 * mag }.first { $0 >= raw } ?? raw
        return (floor(mn / step) * step, ceil(mx * 1.04 / step) * step)
    }
}

/// Swift Charts renders annotations outside the app's environment, so this view must not read
/// `@Environment` values such as the store: everything it shows is passed in.
struct ChartTooltip: View {
    var day: Day
    var balance: Cents
    var actual: Bool
    var items: [ProjectedItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(day.medium + (actual ? " · from statement" : "")).font(Typo.label).foregroundStyle(Palette.mute)
            MoneyText(cents: balance, size: 15)
            ForEach(items.prefix(3)) { it in
                HStack(spacing: 8) {
                    Text(it.name).font(Typo.secondary).foregroundStyle(Palette.ink).lineLimit(1)
                    Spacer(minLength: 8)
                    MoneyText(cents: it.amount, sign: true, weight: .medium, size: 12)
                }
            }
            if items.count > 3 { Text("and \(items.count - 3) more").font(Typo.label).foregroundStyle(Palette.faint) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(width: 210, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.bg))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }
}

// MARK: - Coming up

struct ComingUp: View {
    @Environment(Store.self) private var store
    var mainAccount: UUID

    var body: some View {
        let p = store.projection
        let items = p.items
            .filter { $0.date <= p.today.adding(days: 14) && !isCardCharge($0) && !DueToday.isDue($0, store) }
            .prefix(16)
        let days = Dictionary(grouping: items, by: \.date).sorted { $0.key < $1.key }
        PageSection(title: "Coming up", subtitle: "The next two weeks, across all accounts") {
            HStack(spacing: 14) {
                LinkButton(title: "This week") { store.openDay(store.today, span: .week) }
                    .help("See this week day by day, with every account's balance")
                LinkButton(title: "Open cash flow") { store.open(.cashFlow) }
            }
        } content: {
            if days.isEmpty {
                Text("Nothing scheduled in the next two weeks.").font(Typo.body).foregroundStyle(Palette.mute)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element.key) { i, entry in
                    DayLink(day: entry.key, today: store.today) { store.openDay(entry.key, span: .day) }
                        .padding(.top, i == 0 ? 2 : 18).padding(.bottom, 4)
                    ForEach(Array(entry.value.enumerated()), id: \.element.id) { j, it in
                        ItemRow(item: it, showAccount: it.accountID != mainAccount).separated(j > 0)
                    }
                }
            }
        }
    }

    func isCardCharge(_ it: ProjectedItem) -> Bool { store.data.account(it.accountID)?.kind == .creditCard && !it.isEstimate }
}

/// What's scheduled for today, or overdue, with a button to record each as having happened.
/// A day's label in a list, e.g. "Tomorrow · Mon Dec 7". Click to see the day.
struct DayLink: View {
    var day: Day
    var today: Day
    var open: () -> Void
    private let hoveringState = State<Bool>(initialValue: false)
    private var hovering: Bool { get { hoveringState.wrappedValue } nonmutating set { hoveringState.wrappedValue = newValue } }

    var body: some View {
        let rel = relativeDay(day, today: today)
        Button(action: open) {
            HStack(spacing: 4) {
                Text(rel == day.short ? rel : "\(rel) · \(day.short)")
                if hovering { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)) }
            }
            .font(Typo.label).foregroundStyle(hovering ? Palette.acc : Palette.mute)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("See \(day.short): everything that day and where your balances end up")
    }
}

struct DueToday: View {
    @Environment(Store.self) private var store
    var mainAccount: UUID

    /// Due today (overdue items are dated today too), and something you'd confirm: not an estimate or interest.
    static func isDue(_ it: ProjectedItem, _ store: Store) -> Bool {
        it.date <= store.projection.today && !it.isEstimate && store.canConfirm(it)
    }

    var body: some View {
        let p = store.projection
        let due = p.items.filter { Self.isDue($0, store) }
        let late = due.contains(where: \.isLate)
        let next = p.items.first { $0.date > p.today && !$0.isEstimate && store.canConfirm($0) }
        PageSection(title: "Today",
                    subtitle: due.isEmpty ? nil : "Scheduled for today\(late ? " or overdue" : ""). Mark each one once it's gone through; anything different, use Change.") {
            if due.count > 1 {
                LinkButton(title: "Mark all \(due.count)", systemImage: "checkmark") { store.confirm(due) }
            }
        } content: {
            if due.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.acc)
                    Text("Nothing due today." + (next.map { " Next: \($0.name) \(relativeDayInline($0.date, today: p.today))." } ?? ""))
                        .font(Typo.body).foregroundStyle(Palette.mute)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(due.enumerated()), id: \.element.id) { i, it in
                        DueRow(item: it, showAccount: it.accountID != mainAccount).separated(i > 0)
                    }
                }
            }
        }
    }
}

struct DueRow: View {
    @Environment(Store.self) private var store
    var item: ProjectedItem
    var showAccount: Bool

    var body: some View {
        HStack(spacing: 12) {
            Dot(color: store.dotColor(category: item.categoryID, transfer: item.isTransfer && item.categoryID == nil))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                if item.isLate {
                    Text("Expected \(item.nominal.short), not marked or in your statements yet")
                        .font(Typo.secondary).foregroundStyle(Palette.warn).lineLimit(1)
                } else if !item.detail.isEmpty {
                    Text(item.detail).font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            if showAccount { Tag(text: store.accountName(item.accountID)) }
            MoneyText(cents: item.amount, sign: true, weight: item.isTransfer ? .medium : .semibold)
                .frame(minWidth: 84, alignment: .trailing)
            Button("Change…") { store.markPaid(item) }
                .buttonStyle(.borderless)
                .help("Record it with a different amount or date")
            Button { store.confirm([item]) } label: {
                Label("Mark \(store.confirmVerb(item))", systemImage: "checkmark")
            }
            .help("Record it as scheduled. You can undo this.")
        }
        .controlSize(.regular)
        .rowChrome(minHeight: 48)
        .contextMenu { ScheduledActions(item: item) }
    }
}

/// One scheduled item. Clicking opens what it came from.
struct ItemRow: View {
    @Environment(Store.self) private var store
    var item: ProjectedItem
    var showAccount: Bool

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Dot(color: store.dotColor(category: item.categoryID, transfer: item.isTransfer && item.categoryID == nil))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                    let detail = [item.detail, item.movedReason].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                    if !detail.isEmpty { Text(detail).font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1) }
                }
                Spacer(minLength: 12)
                if item.isEstimate { Tag(text: "Estimate", tone: .accent) }
                if showAccount { Tag(text: store.accountName(item.accountID)) }
                MoneyText(cents: item.amount, sign: true, weight: item.isTransfer ? .medium : .semibold)
                    .frame(minWidth: 84, alignment: .trailing)
            }
            .rowChrome(minHeight: 44)
        }
        .buttonStyle(.plain)
        .help(helpText)
        .contextMenu { ScheduledActions(item: item) }
    }

    var helpText: String {
        switch item.source {
        case .rule: "Open this in Scheduled"
        case .cardPayment: "Show this card in Cash flow"
        case .mortgagePayment, .mortgageExtra: "Open Mortgage"
        case .interest: "Change the interest rate in Settings"
        case .retirement: "Open your retirement plan"
        case .budget: "Planned on the Budget"
        }
    }

    func open() {
        switch item.source {
        case .rule(let id): store.open(.recurring, rule: id)
        case .cardPayment(let card): store.open(.cashFlow, account: card)
        case .mortgagePayment, .mortgageExtra: store.open(.mortgage)
        case .interest(let a): store.openAccountSettings(a)
        case .retirement: store.open(.retirement)
        case .budget: store.open(.budget)
        }
    }
}

// MARK: - Right column

struct AtAGlance: View {
    @Environment(Store.self) private var store

    var body: some View {
        let m = store.projection.mortgage, base = store.projection.mortgageBaseline
        PageSection(title: "At a glance") {
            VStack(spacing: 0) {
                GlanceRow(label: "Cash on hand", value: Money.format(store.cashOnHand, decimals: false))
                if !store.investmentAccounts.isEmpty {
                    GlanceRow(label: "Investments", value: Money.format(store.invested, decimals: false),
                              note: registeredNote).separated(true)
                }
                if !store.assetAccounts.isEmpty {
                    GlanceRow(label: "Home & assets",
                              value: Money.format(store.assetAccounts.reduce(0) { $0 + store.currentBalance($1) }, decimals: false),
                              note: "Your estimate").separated(true)
                }
                GlanceRow(label: "Credit cards owed", value: Money.format(store.cardsOwed, decimals: false),
                          note: "Paid from \(store.mainAccount?.name ?? "chequing")").separated(true)
                if let s = store.projection.budgetSpending {
                    // While the plans come to less than the estimate, the forecast spends the estimate.
                    GlanceRow(label: "Day-to-day spending",
                              value: "\(Money.format(s.plannedThisMonth + s.notPlannedPerMonth, decimals: false))/mo",
                              note: s.notPlannedPerMonth > 0 ? "Your plan, and the rest of your estimate" : "Your budget's plan",
                              action: { store.open(.budget) }).separated(true)
                } else {
                    GlanceRow(label: "Day-to-day spending", value: "≈ \(Money.format(dayToDayPerMonth, decimals: false))/mo",
                              note: "Your estimate").separated(true)
                }
                if let pay = m?.payoffDate {
                    let early = base?.payoffDate.map { monthsBetween(pay, $0) } ?? 0
                    GlanceRow(label: "Mortgage-free", value: pay.monthYear, note: early > 0 ? "\(yearsMonths(early)) early" : nil,
                              action: { store.open(.mortgage) }).separated(true)
                }
            }
        }
    }

    /// e.g. "RRSP $40,000 · TFSA $12,000"
    var registeredNote: String? {
        let parts = Registration.allCases.compactMap { reg -> String? in
            let accounts = store.investmentAccounts.filter { $0.registration == reg }
            guard !accounts.isEmpty else { return nil }
            return "\(reg.label) \(Money.format(accounts.reduce(0) { $0 + store.currentBalance($1) }, decimals: false))"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var dayToDayPerMonth: Cents { store.data.dayToDayPerMonth(today: store.today) }
}

struct GlanceRow: View {
    var label: String
    var value: String
    var note: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(Typo.body).foregroundStyle(Palette.mute)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(value).font(Typo.bodySemibold).foregroundStyle(Palette.ink).monospacedDigit()
                if let note { Text(note).font(Typo.label).foregroundStyle(Palette.faint) }
            }
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture { action?() }
    }
}

struct BudgetGlance: View {
    @Environment(Store.self) private var store

    var body: some View {
        let b = BudgetEngine.month(store.data, projection: store.projection, month: store.today)
        let pace = BudgetEngine.pace(b, today: store.today)
        let fraction = Double(pace.dayOfMonth) / Double(b.daysInMonth)
        // Day-to-day spending only: bills and set-asides plan themselves.
        let groups = b.groups(.dayToDay).filter { $0.planned > 0 }
            .map { (name: $0.category.name, color: $0.category.colorKey, planned: $0.planned, spent: $0.spent, sched: $0.scheduled) }
            .sorted { $0.planned > $1.planned }
        PageSection(title: "\(store.today.monthName) budget") {
            LinkButton(title: "Open") { store.open(.budget) }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Money.format(abs(b.left), decimals: false)).font(Typo.stat).monospacedDigit()
                            .foregroundStyle(b.left >= 0 ? Palette.ink : Palette.warn)
                        Text(b.left >= 0 ? "left to spend" : "over").font(Typo.secondary).foregroundStyle(Palette.mute)
                    }
                    Text(paceNote(pace)).font(Typo.secondary).foregroundStyle(Palette.mute)
                }
                ForEach(groups.prefix(6), id: \.name) { g in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(g.name).font(Typo.body).foregroundStyle(Palette.ink)
                            Spacer()
                            (Text(Money.format(g.spent + g.sched, decimals: false)).foregroundColor(Palette.ink)
                             + Text(" of \(Money.format(g.planned, decimals: false))").foregroundColor(Palette.faint))
                                .font(Typo.secondary).monospacedDigit()
                        }
                        ProgressBar(spent: g.spent, scheduled: g.sched, planned: g.planned, color: Palette.group(g.color), height: 5,
                                    tick: fraction)
                    }
                }
                Text("Day to day. The tick is where you'd be on pace today.").font(Typo.label).foregroundStyle(Palette.faint)
            }
        }
    }

    func paceNote(_ p: BudgetPace) -> String {
        switch p.status {
        case .over: "More is spent and scheduled than you have this month."
        case .fast(_, let mostly): "A bit ahead of pace\(mostly.map { ", mostly in \($0)" } ?? "")."
        case .slow, .onPace: "About \(Money.format(p.perWeek, decimals: false)) a week to the end of the month."
        case .nothingToSpend: "Bills and set-asides take everything coming in."
        case .ahead, .finished: ""
        }
    }
}
