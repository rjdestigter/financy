import SwiftUI
import Charts
import FinanceCore

/// Your Wealthsimple investments: how they've done, what they paid and cost, contribution room, and what they hold.
struct InvestmentsView: View {
    @Environment(Store.self) private var store
    private let rangeState = State<Int>(initialValue: 3)
    /// Years shown in the chart; 0 for all.
    private var range: Int { get { rangeState.wrappedValue } nonmutating set { rangeState.wrappedValue = newValue } }
    private let yearState = State<Int?>(initialValue: nil)
    private var year: Int? { get { yearState.wrappedValue } nonmutating set { yearState.wrappedValue = newValue } }

    var body: some View {
        Group {
            if let link = store.data.wealthsimple, !link.accounts.isEmpty {
                page(link)
            } else {
                Page {
                    EmptyState(title: "Connect Wealthsimple first",
                               message: "Sign in under Settings › Wealthsimple. Then this page shows how each account has done, what it paid you and cost you, your contribution room, and what you hold.",
                               systemImage: "chart.line.uptrend.xyaxis")
                }
            }
        }
        .navigationTitle("Investments")
    }

    @ViewBuilder func page(_ link: WealthsimpleLink) -> some View {
        let today = store.today
        let perf = store.data.investmentPerformance(today: today)
        let total = perf.first
        Page {
            StatStrip {
                if let t = total {
                    KeyStat(label: "Worth now", value: Money.format(t.value, decimals: false),
                            note: link.lastSync.map { "Synced " + RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) })
                    KeyStat(label: "You've put in", value: Money.format(t.netDeposits, decimals: false), note: "Deposits less withdrawals")
                    KeyStat(label: "Growth", value: Money.format(t.growth, decimals: false),
                            note: t.simpleReturn.map { pct($0) + " on what you put in" }, valueColor: t.growth >= 0 ? Palette.acc : Palette.warn)
                    if let y = t.thisYear {
                        KeyStat(label: "\(today.year) so far", value: Money.format(y.gain, decimals: false),
                                note: y.rate.map { "Your return " + pct($0) }, valueColor: y.gain >= 0 ? Palette.acc : Palette.warn)
                    }
                }
            }
            chartSection(today)
            performanceSection(perf, link: link, today: today)
            incomeSection(today)
            roomSection(today)
            holdingsSection(link)
        }
    }

    func pct(_ x: Double) -> String { String(format: "%.1f%%", x * 100) }

    // MARK: Chart

    @ViewBuilder func chartSection(_ today: Day) -> some View {
        let all = store.data.investmentHistory()
        let start = range == 0 ? nil : today.adding(days: -365 * range)
        let points = all.filter { start == nil || $0.date >= start! }
        PageSection(title: "Value and what you put in",
                    subtitle: "Week by week, across your Wealthsimple accounts. The gap between the lines is growth.") {
            Picker("", selection: rangeState.projectedValue) {
                Text("1 year").tag(1); Text("3 years").tag(3); Text("5 years").tag(5); Text("All").tag(0)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        } content: {
            if points.count < 2 {
                Text("The history comes in with the next sync.").font(Typo.secondary).foregroundStyle(Palette.mute)
            } else {
                Chart {
                    ForEach(points, id: \.date) { p in
                        AreaMark(x: .value("Date", p.date.date), y: .value("Value", Double(p.value) / 100))
                            .foregroundStyle(Palette.acc.opacity(0.12))
                        LineMark(x: .value("Date", p.date.date), y: .value("Value", Double(p.value) / 100), series: .value("S", "Value"))
                            .foregroundStyle(Palette.acc).lineStyle(StrokeStyle(lineWidth: 2))
                        LineMark(x: .value("Date", p.date.date), y: .value("Put in", Double(p.netDeposits) / 100), series: .value("S", "Put in"))
                            .foregroundStyle(Palette.mute).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.line)
                        AxisValueLabel {
                            if let d = v.as(Double.self) { Text(Money.compact(Int(d * 100))).font(Typo.micro).foregroundStyle(Palette.faint) }
                        }
                    }
                }
                .frame(height: 220)
                HStack(spacing: 16) {
                    legend(Palette.acc, "Value", dashed: false)
                    legend(Palette.mute, "Put in (deposits less withdrawals)", dashed: true)
                }
            }
        }
    }

    func legend(_ c: Color, _ text: String, dashed: Bool) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(c).frame(width: 14, height: dashed ? 1.5 : 2)
            Text(text).font(Typo.secondary).foregroundStyle(Palette.mute)
        }
    }

    // MARK: Performance

    @ViewBuilder func performanceSection(_ perf: [InvestmentPerformance], link: WealthsimpleLink, today: Day) -> some View {
        PageSection(title: "By account",
                    subtitle: "Growth is value less what you put in. Your return counts when you put money in or took it out; "
                        + "Investments is how the investments themselves did, leaving out what you put in. "
                        + "Both are about the past and don't say what comes next.") {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("Account").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Worth").frame(width: 80, alignment: .trailing)
                    Text("Put in").frame(width: 80, alignment: .trailing)
                    Text("Growth").frame(width: 80, alignment: .trailing)
                    header("Your return", String(today.year))
                    header("Your return", "12 months")
                    header("Investments", "12 months")
                    Text("Fees a year").frame(width: 70, alignment: .trailing)
                }
                .font(Typo.label).foregroundStyle(Palette.faint).padding(.bottom, 6)
                Hairline()
                // Accounts under $100 (an emptied cash account, say) only make for meaningless percentages.
                ForEach(perf.filter { $0.id == "all" || $0.value >= 10_000 }) { p in
                    let w = link.accounts.first { $0.id == p.id }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(p.id == "all" ? Typo.bodySemibold : Typo.body).foregroundStyle(Palette.ink)
                            if let w { Text(WSAccount.label(w.type)).font(Typo.secondary).foregroundStyle(Palette.faint) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        MoneyText(cents: p.value, weight: p.id == "all" ? .semibold : .regular, decimals: false).frame(width: 80, alignment: .trailing)
                        MoneyText(cents: p.netDeposits, weight: .regular, muted: true, decimals: false).frame(width: 80, alignment: .trailing)
                        VStack(alignment: .trailing, spacing: 2) {
                            MoneyText(cents: p.growth, sign: true, weight: .regular, decimals: false, color: p.growth >= 0 ? Palette.acc : Palette.warn)
                            if let r = p.simpleReturn { Text(pct(r)).font(Typo.secondary).foregroundStyle(Palette.faint) }
                        }
                        .frame(width: 80, alignment: .trailing)
                        rate(p.thisYear).frame(width: 70, alignment: .trailing)
                        rate(p.lastYear).frame(width: 70, alignment: .trailing)
                        rate(p.lastYear, leavingOutDeposits: true).frame(width: 70, alignment: .trailing)
                        Group {
                            if let w, let f = store.data.feeRate(w, today: today) { Text(String(format: "%.2f%%", f * 100)) } else { Text("—") }
                        }
                        .font(Typo.body).foregroundStyle(Palette.mute).monospacedDigit().frame(width: 70, alignment: .trailing)
                    }
                    .padding(.vertical, 8)
                    Hairline()
                }
            }
            Text("Fees a year: management fees less rebates over the last 12 months, against the account's average value. For an account open less than a year, what it's paid so far is scaled up to a year. What you've put in covers the life of each account. Accounts under $100 aren't listed but count in the total.")
                .font(Typo.secondary).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
        }
    }

    func header(_ what: String, _ when: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) { Text(what); Text(when) }.frame(width: 70, alignment: .trailing)
    }

    /// A period's return as a percentage: your return, or how the investments did leaving out what you put in.
    @ViewBuilder func rate(_ r: PeriodReturn?, leavingOutDeposits: Bool = false) -> some View {
        if let r, let x = leavingOutDeposits ? r.timeWeighted : r.rate {
            Text(pct(x)).font(Typo.body).monospacedDigit().foregroundStyle(x >= 0 ? Palette.acc : Palette.warn)
                .help(leavingOutDeposits ? "How the investments did from \(r.from.medium) to \(r.to.medium), leaving out what you put in"
                                         : "\(Money.format(r.gain)) from \(r.from.medium) to \(r.to.medium)")
        } else {
            Text("—").font(Typo.body).foregroundStyle(Palette.faint)
        }
    }

    // MARK: Income and costs

    @ViewBuilder func incomeSection(_ today: Day) -> some View {
        let y = year ?? today.year
        let inc = store.data.investmentIncome(year: y)
        let first = store.data.wealthsimple?.importFrom?.year ?? today.year
        PageSection(title: "Paid to you and charged",
                    subtitle: "From your linked accounts' activity\(first < today.year || y > first ? "" : " since \((store.data.wealthsimple?.importFrom ?? today).medium)").") {
            Picker("", selection: Binding(get: { y }, set: { year = $0 })) {
                ForEach(Array(Set([first, today.year - 1, today.year].filter { $0 >= first })).sorted(), id: \.self) { Text(String($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        } content: {
            HStack(alignment: .top, spacing: 32) {
                Chart {
                    ForEach(1...12, id: \.self) { m in
                        BarMark(x: .value("Month", Day(y, m, 1).date, unit: .month), y: .value("Dividends", Double(inc.dividends[m] ?? 0) / 100))
                            .foregroundStyle(by: .value("Kind", "Dividends"))
                        BarMark(x: .value("Month", Day(y, m, 1).date, unit: .month), y: .value("Interest", Double(inc.interest[m] ?? 0) / 100))
                            .foregroundStyle(by: .value("Kind", "Interest"))
                    }
                }
                .chartForegroundStyleScale(["Dividends": Palette.acc, "Interest": Palette.acc.opacity(0.45)])
                .chartXAxis { AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.narrow)).font(Typo.micro) } }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.line)
                        AxisValueLabel { if let d = v.as(Double.self) { Text(Money.compact(Int(d * 100))).font(Typo.micro).foregroundStyle(Palette.faint) } }
                    }
                }
                .frame(height: 180)
                VStack(alignment: .leading, spacing: 0) {
                    line("Dividends", inc.totalDividends)
                    line("Interest", inc.totalInterest)
                    Hairline().padding(.vertical, 4)
                    line("Management fees", inc.fees)
                    line("Fee rebates", inc.rebates)
                    line("Net fees", -inc.netFees, bold: true)
                    line("US tax withheld", inc.foreignTax)
                }
                .frame(width: 280)
            }
            Text("Dividends and interest inside RRSPs and TFSAs aren't taxed; only the Cash account's interest goes to the tax estimate on Pay.")
                .font(Typo.secondary).foregroundStyle(Palette.faint)
        }
    }

    func line(_ label: String, _ c: Cents, bold: Bool = false) -> some View {
        HStack {
            Text(label).font(bold ? Typo.bodySemibold : Typo.body).foregroundStyle(Palette.ink)
            Spacer()
            MoneyText(cents: c, weight: bold ? .semibold : .regular)
        }
        .padding(.vertical, 5)
    }

    // MARK: Room

    @ViewBuilder func roomSection(_ today: Day) -> some View {
        let r = store.data.contributionRoom(year: today.year)
        PageSection(title: "Contribution room in \(String(today.year))",
                    subtitle: "The limits are the ones you enter from CRA; what's used comes from your pay statements and Wealthsimple activity.") {
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 10) {
                    roomCard(title: "RRSP", room: r.rrspRoom, used: r.rrspUsed, usedLabel: "Through payroll and at Wealthsimple",
                             missing: "Enter your RRSP deduction limit for \(String(today.year)) below. It's on your notice of assessment, and in CRA My Account.")
                    if store.data.payroll != nil {
                        Field(label: "RRSP deduction limit for \(String(today.year))", hint: "From your notice of assessment for last year") {
                            CentsField(title: "RRSP deduction limit", cents: Binding(
                                get: { store.data.payroll?.rrspRoomYear == today.year ? (store.data.payroll?.rrspRoom ?? 0) : 0 },
                                set: { v in
                                    store.data.payroll?.rrspRoom = v > 0 ? v : nil
                                    store.data.payroll?.rrspRoomYear = v > 0 ? today.year : nil
                                }))
                                .frame(width: 160)
                        }
                    } else {
                        Text("Set up Pay to keep your RRSP limit; it's counted against your payroll contributions.")
                            .font(Typo.secondary).foregroundStyle(Palette.faint)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    roomCard(title: "TFSA", room: r.tfsaRoom, used: r.tfsaContributions, usedLabel: "Put into your TFSAs this year",
                             missing: "Enter your TFSA room for \(String(today.year)) from CRA My Account (it's on your TFSA room statement).")
                    if store.data.wealthsimple != nil {
                    Field(label: "TFSA room on January 1, \(String(today.year))") {
                        CentsField(title: "TFSA room", cents: Binding(
                            get: { store.data.wealthsimple?.tfsaRoomYear == today.year ? (store.data.wealthsimple?.tfsaRoom ?? 0) : 0 },
                            set: { store.data.wealthsimple?.tfsaRoom = $0; store.data.wealthsimple?.tfsaRoomYear = today.year }))
                            .frame(width: 160)
                    }
                    }
                    if r.tfsaWithdrawals > 0 {
                        Text("\(Money.format(r.tfsaWithdrawals)) taken out this year comes back as room on January 1.")
                            .font(Typo.secondary).foregroundStyle(Palette.mute)
                    }
                }
            }
            WhichAccountFirstNote()
        }
    }

    @ViewBuilder func roomCard(title: String, room: Cents?, used: Cents, usedLabel: String, missing: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
            if let room {
                let left = room - used
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    MoneyText(cents: left, size: 20, decimals: false, color: left < 0 ? Palette.warn : Palette.ink)
                    Text(left < 0 ? "over" : "left").font(Typo.secondary).foregroundStyle(Palette.mute)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.soft)
                        Capsule().fill(left < 0 ? Palette.warn : Palette.acc)
                            .frame(width: room > 0 ? g.size.width * min(1, max(0, Double(used) / Double(room))) : 0)
                    }
                }
                .frame(height: 6)
                Text("\(Money.format(used, decimals: false)) of \(Money.format(room, decimals: false)) used · \(usedLabel)")
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
            } else {
                Text("\(Money.format(used, decimals: false)) · \(usedLabel)").font(Typo.body).foregroundStyle(Palette.ink)
                Text(missing).font(Typo.secondary).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 320, alignment: .leading)
    }

    // MARK: Holdings

    /// What the holdings are made of, the largest first. In steps and out of the view: as one expression there,
    /// older compilers give up on working out its types.
    func holdingsMix(_ held: [(kind: String, value: Cents)], cash: Cents, managed: Cents) -> [(key: String, value: Cents)] {
        var byKind: [String: Cents] = [:]
        for h in held { byKind[h.kind, default: 0] += h.value }
        if cash > 0 { byKind["Cash and savings", default: 0] += cash }
        if managed > 0 { byKind["Managed portfolios", default: 0] += managed }
        return byKind.sorted { $0.value > $1.value }
    }

    /// Each part of the mix a little fainter than the one before.
    func mixShade(_ i: Int) -> Color { Palette.acc.opacity(max(0.2, 1 - Double(i) * 0.22)) }
    /// A part's share of the bar's width, less the gap after it.
    func mixWidth(_ value: Cents, of total: Cents, in full: CGFloat) -> CGFloat {
        max(2, full * CGFloat(value) / CGFloat(total) - 2)
    }

    /// When too much rests on one holding, type or currency: the shares as plain facts, what that means in general,
    /// and what it can't see.
    func concentrationNote(_ lines: [ConcentrationLine]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "info.circle.fill").font(.system(size: 12)).foregroundStyle(Palette.acc)
            VStack(alignment: .leading, spacing: 4) {
                Text(Concentration.title).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                ForEach(lines, id: \.self) { Text($0.text).font(Typo.body).foregroundStyle(Palette.ink) }
                Text(Concentration.meaning).font(Typo.secondary).foregroundStyle(Palette.mute)
                Text(Concentration.limits).font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accSoft))
        .padding(.bottom, 8)
    }

    @ViewBuilder func holdingsSection(_ link: WealthsimpleLink) -> some View {
        let rows = store.data.combinedHoldings()
        let managed = store.data.managedPortfolios(today: store.today)
        let managedTotal = managed.reduce(0) { $0 + ($1.account.value ?? 0) }
        let cash = store.data.uninvestedCash(today: store.today)
        let total = store.data.holdingsTotal(today: store.today)
        let mix = holdingsMix(rows.map { ($0.holding.kind, $0.holding.value) }, cash: cash, managed: managedTotal)
        let lines = Concentration.lines(holdings: rows.map(\.holding), total: total)
        PageSection(title: "Holdings",
                    subtitle: link.holdingsAsOf.map { "As of the sync " + RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) + ", added up across accounts." }
                        ?? "These come in with the next sync.") {
            if total > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { g in
                        HStack(spacing: 2) {
                            ForEach(Array(mix.enumerated()), id: \.offset) { i, m in
                                Rectangle().fill(mixShade(i))
                                    .frame(width: mixWidth(m.value, of: total, in: g.size.width))
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .frame(height: 12)
                    HStack(spacing: 16) {
                        ForEach(Array(mix.enumerated()), id: \.offset) { i, m in
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 2).fill(mixShade(i)).frame(width: 10, height: 10)
                                Text("\(m.key) \(pct(Double(m.value) / Double(total)))").font(Typo.secondary).foregroundStyle(Palette.mute)
                            }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            if !lines.isEmpty { concentrationNote(lines) }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("Holding").frame(maxWidth: .infinity, alignment: .leading)
                    Text("In").frame(width: 200, alignment: .leading)
                    Text("Units").frame(width: 80, alignment: .trailing)
                    Text("Worth").frame(width: 100, alignment: .trailing)
                    Text("Share").frame(width: 60, alignment: .trailing)
                    Text("Gain").frame(width: 100, alignment: .trailing)
                }
                .font(Typo.label).foregroundStyle(Palette.faint).padding(.bottom, 6)
                Hairline()
                ForEach(rows, id: \.holding.securityID) { r in
                    let h = r.holding
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(h.symbol).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                                if h.currency != "CAD" { Tag(text: h.currency) }
                            }
                            Text(h.name.isEmpty ? h.kind : h.name).font(Typo.secondary).foregroundStyle(Palette.faint).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(r.accounts.joined(separator: ", ")).font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(2)
                            .frame(width: 200, alignment: .leading)
                        Text(h.quantity.formatted(.number.precision(.fractionLength(0...4)))).font(Typo.body).monospacedDigit()
                            .foregroundStyle(Palette.mute).frame(width: 80, alignment: .trailing)
                        MoneyText(cents: h.value, weight: .regular, decimals: false).frame(width: 100, alignment: .trailing)
                        Text(total > 0 ? pct(Double(h.value) / Double(total)) : "—").font(Typo.body).monospacedDigit()
                            .foregroundStyle(Palette.mute).frame(width: 60, alignment: .trailing)
                        Group {
                            if let g = h.gain { MoneyText(cents: g, sign: true, weight: .regular, decimals: false, color: g >= 0 ? Palette.acc : Palette.warn) }
                            else { Text("—").foregroundStyle(Palette.faint) }
                        }
                        .frame(width: 100, alignment: .trailing)
                    }
                    .padding(.vertical, 7)
                    Hairline()
                }
                ForEach(managed, id: \.account.id) { m in
                    let perf = store.data.investmentPerformance(today: store.today).first { $0.id == m.account.id }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Managed portfolio").font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                            Text(m.funds.isEmpty ? "Wealthsimple chooses the funds" : "Funds paying dividends: " + m.funds.joined(separator: ", "))
                                .font(Typo.secondary).foregroundStyle(Palette.faint).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(store.data.linkedName(m.account)).font(Typo.secondary).foregroundStyle(Palette.mute).frame(width: 200, alignment: .leading)
                        Text("—").font(Typo.body).foregroundStyle(Palette.faint).frame(width: 80, alignment: .trailing)
                        MoneyText(cents: m.account.value ?? 0, weight: .regular, decimals: false).frame(width: 100, alignment: .trailing)
                        Text(total > 0 ? pct(Double(m.account.value ?? 0) / Double(total)) : "—").font(Typo.body).monospacedDigit()
                            .foregroundStyle(Palette.mute).frame(width: 60, alignment: .trailing)
                        Group {
                            if let g = perf?.growth { MoneyText(cents: g, sign: true, weight: .regular, decimals: false, color: g >= 0 ? Palette.acc : Palette.warn) }
                            else { Text("—").foregroundStyle(Palette.faint) }
                        }
                        .frame(width: 100, alignment: .trailing)
                        .help("Growth: value less what's been put in")
                    }
                    .padding(.vertical, 7)
                    Hairline()
                }
                if cash > 0 {
                    HStack(spacing: 12) {
                        Text("Cash and savings").font(Typo.body).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
                        Text("Not in a holding: savings accounts and uninvested cash").font(Typo.secondary).foregroundStyle(Palette.mute)
                            .frame(width: 280, alignment: .leading)
                        MoneyText(cents: cash, weight: .regular, decimals: false).frame(width: 100, alignment: .trailing)
                        Text(pct(Double(cash) / Double(max(total, 1)))).font(Typo.body).monospacedDigit()
                            .foregroundStyle(Palette.mute).frame(width: 60, alignment: .trailing)
                        Text("").frame(width: 100)
                    }
                    .padding(.vertical, 7)
                }
            }
            Text("Gain is what a holding is worth less what was paid for it; for a managed portfolio, its value less what you've put in. Wealthsimple doesn't list the funds inside managed portfolios, so they're named from the dividends they paid. Holdings in US dollars are shown in Canadian dollars.")
                .font(Typo.secondary).foregroundStyle(Palette.faint)
        }
    }
}

/// The Room section's general "Which account first?" explainer, folded by default. It's given no household figures,
/// so it reads the same for everyone.
struct WhichAccountFirstNote: View {
    /// Open from the start in a test copy given FINANCES_ACCOUNT_GUIDE=open, for a picture of it.
    private let openState = State<Bool>(
        initialValue: Store.isTestCopy && ProcessInfo.processInfo.environment["FINANCES_ACCOUNT_GUIDE"] == "open")
    private var isOpen: Bool { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { isOpen.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.faint).frame(width: 12)
                    Text(WhichAccountFirst.title).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                    Text(WhichAccountFirst.summary).font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isOpen ? "Hide the explainer" : "Show what each account is for")
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(WhichAccountFirst.accounts, id: \.self) { a in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(a.name).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                                Text(a.fullName).font(Typo.secondary).foregroundStyle(Palette.mute)
                            }
                            Text(a.purpose).font(Typo.body).foregroundStyle(Palette.ink)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(WhichAccountFirst.rulesTitle).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                        Text(WhichAccountFirst.rulesLead).font(Typo.body).foregroundStyle(Palette.ink)
                        ForEach(WhichAccountFirst.rules, id: \.self) { rule in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("•").foregroundStyle(Palette.mute)
                                Text(rule).font(Typo.body).foregroundStyle(Palette.ink)
                            }
                        }
                    }
                    Text(WhichAccountFirst.notAdvice).font(Typo.secondary).foregroundStyle(Palette.mute)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.leading, 20).padding(.top, 4).padding(.bottom, 8)
            }
        }
        .padding(.top, 8)
    }
}
