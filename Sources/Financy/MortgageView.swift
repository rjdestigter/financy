import SwiftUI
import Charts
import FinanceCore

struct MortgageView: View {
    @Environment(Store.self) private var store
    private let openPlanState = State<UUID?>(initialValue: nil)
    private var openPlan: UUID? { get { openPlanState.wrappedValue } nonmutating set { openPlanState.wrappedValue = newValue } }

    var body: some View {
        Group {
            if store.data.mortgage != nil {
                HStack(spacing: 0) {
                    Page(maxWidth: 980) {
                        hero
                        stats
                        PageSection(title: "Balance over time") {
                            ChartLegend(items: [("Statements", Palette.ink, false), ("With extra payments", Palette.acc, false),
                                                ("Regular payments only", Palette.faint, true)])
                        } content: {
                            MortgageChart(plan: store.projection.mortgage, base: store.projection.mortgageBaseline, accountID: m.accountID)
                                .frame(height: 220)
                        }
                        extraPayments
                        ScheduleTable(plan: store.projection.mortgage)
                    }
                    Hairline(vertical: true)
                    ScrollView { LoanTerms().padding(24) }
                        .frame(width: 330)
                        .background(Palette.side)
                }
                .background(Palette.bg)
            } else {
                NoMortgageYet()
            }
        }
        .navigationTitle("Mortgage")
        .navigationSubtitle(store.data.mortgage.map { m in
            [m.termName.isEmpty ? nil : m.termName, m.renewalDate.map { "renews \($0.medium)" }].compactMap { $0 }.joined(separator: ", ")
        } ?? "")
    }

    var m: MortgageConfig { store.data.mortgage! }

    @ViewBuilder var hero: some View {
        let plan = store.projection.mortgage, base = store.projection.mortgageBaseline
        VStack(alignment: .leading, spacing: 10) {
            Text("Paid off, at the current plan").font(Typo.secondary).foregroundStyle(Palette.mute)
            if let end = plan?.payoffDate {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(end.monthNameYear).font(Typo.hero).tracking(-0.4)
                    if let b = base?.payoffDate, monthsBetween(end, b) > 0 {
                        Text("\(yearsMonths(monthsBetween(end, b))) early").font(Typo.heroAside).foregroundStyle(Palette.acc)
                    }
                }
                Text(explanation(end: end, plan: plan, base: base))
                    .font(Typo.body).foregroundStyle(Palette.mute).lineSpacing(2)
                    .frame(maxWidth: 620, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func explanation(end: Day, plan: MortgageProjection?, base: MortgageProjection?) -> String {
        var s: [String] = []
        if let b = base?.payoffDate, let saved = store.projection.mortgageInterestSaved {
            if saved > 0 {
                s.append("Regular payments alone would finish in \(b.monthNameYear). The extra payments save \(Money.format(saved, decimals: false)) in interest.")
            }
        }
        if let r = m.renewalDate {
            s.append(end <= r ? "That's before your term renews on \(r.medium), so there's no renewal to negotiate."
                              : "Your term renews on \(r.medium), before it's paid off.")
        }
        return s.joined(separator: " ")
    }

    var stats: some View {
        let bal = store.projection.mortgageOwedToday(m)
        return StatStrip {
            KeyStat(label: "Balance today", value: Money.format(bal, decimals: false), note: "Statement \(m.balanceDate.short)")
            KeyStat(label: "Rate", value: String(format: "%.2f%%", m.annualRate * 100), note: "\(String(format: "%.2f%%", m.effectiveAnnualRate * 100)) effective")
            KeyStat(label: "Monthly payment", value: Money.format(m.currentPayment?.amount ?? 0),
                    note: m.currentPayment.map { "Incl. \(Money.format($0.taxPortion)) property tax" })
            KeyStat(label: "Original amount", value: Money.compact(m.originalAmount), note: m.termName)
        }
    }

    // MARK: Extra payments

    @ViewBuilder var extraPayments: some View {
        let nextYear = store.today.year + 1
        let planned = store.projection.mortgage?.extrasByYear[nextYear] ?? 0
        PageSection(title: "Extra payments", subtitle: "\(Money.format(planned, decimals: false)) planned for \(String(nextYear)). Switch a schedule off to see the difference.") {
            LinkButton(title: "Add a schedule", systemImage: "plus") {
                let p = ExtraPaymentPlan(name: "New schedule", amount: .fixed(100_000),
                                         schedule: Schedule(.monthly(.day(ExtraPaymentPlan.usualDay)), shift: .before, start: store.today.firstOfMonth.adding(months: 1)),
                                         matchText: ExtraPaymentPlan.usualMatchText)
                store.data.mortgage!.extras.append(p)
                openPlan = p.id
            }
        } content: {
            VStack(alignment: .leading, spacing: 16) {
                PrepaymentMeter(planned: planned, year: nextYear)
                VStack(spacing: 0) {
                    ForEach(Array(m.extras.enumerated()), id: \.element.id) { i, plan in
                        let b = store.binding(\.data.mortgage!.extras, id: plan.id, fallback: plan)
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 12) {
                                Toggle("", isOn: b.enabled).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                                    .help(plan.enabled ? "Leave \(plan.name) out of the projection" : "Include \(plan.name) in the projection")
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) { openPlan = openPlan == plan.id ? nil : plan.id }
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(plan.name).font(Typo.bodyMedium).foregroundStyle(plan.enabled ? Palette.ink : Palette.mute)
                                            Text(plan.schedule.recurrence.label + (plan.schedule.shift == .keep ? "" : " · \(plan.schedule.shift.label.lowercased())"))
                                                .font(Typo.secondary).foregroundStyle(Palette.mute)
                                        }
                                        Spacer()
                                        MoneyText(cents: plan.amount.typical, muted: !plan.enabled)
                                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(Palette.faint)
                                            .rotationEffect(.degrees(openPlan == plan.id ? 90 : 0))
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .rowChrome(minHeight: 50)
                            if openPlan == plan.id {
                                VStack(alignment: .leading, spacing: 20) {
                                    Field(label: "Name") { Input(placeholder: "Name", text: b.name) }.frame(maxWidth: 320)
                                    AmountEditor(amount: b.amount,
                                                 patterns: ScheduleForm.showsAmountPattern(plan.schedule, amount: plan.amount))
                                    ScheduleEditor(schedule: b.schedule, showCalendar: false)
                                    NextDates(schedule: plan.schedule, amount: plan.amount)
                                    HStack {
                                        Spacer()
                                        Button("Delete schedule", role: .destructive) {
                                            store.data.mortgage!.extras.removeAll { $0.id == plan.id }
                                        }
                                    }
                                }
                                .padding(20)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Palette.side))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
                                .padding(.bottom, 12)
                            }
                        }
                        .separated(i > 0)
                    }
                }
            }
        }
    }
}

/// Before there's a mortgage: who can set it up, and the way to connect one.
private struct NoMortgageYet: View {
    @Environment(Store.self) private var store

    var body: some View {
        EmptyState(title: "No mortgage set up",
                   message: "An AI assistant connected to Financy can set it up from your mortgage statement. " +
                       "Connect one in \(SettingsPlace.connectAssistant.path).",
                   systemImage: "house", actionTitle: "Open Settings") { store.openSettings(.mortgageAssistant) }
    }
}

struct ChartLegend: View {
    var items: [(String, Color, Bool)]
    var body: some View {
        HStack(spacing: 14) {
            ForEach(items, id: \.0) { name, color, dashed in
                HStack(spacing: 6) {
                    Capsule().fill(color).frame(width: 14, height: 2.5).opacity(dashed ? 0.8 : 1)
                    Text(name).font(Typo.label).foregroundStyle(Palette.mute)
                }
            }
        }
    }
}

struct PrepaymentMeter: View {
    @Environment(Store.self) private var store
    var planned: Cents
    var year: Int

    var body: some View {
        let m = store.data.mortgage!
        let twenty = m.usualPrepaymentLimit
        let limit = m.prepaymentLimitPerYear
        let cap = m.prepaymentCap
        let over = max(planned - cap, 0)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(over > 0 ? "\(Money.format(over, decimals: false)) over \(limit == nil ? "the usual 20% limit" : "your prepayment limit")"
                     : limit == nil ? "Within the usual 20% limit" : "Within your prepayment limit")
                    .font(Typo.bodySemibold).foregroundStyle(over > 0 ? Palette.warn : Palette.ink)
                Spacer()
                (Text(Money.format(planned, decimals: false)).foregroundColor(Palette.ink)
                 + Text(" of \(Money.format(cap, decimals: false))\(limit == nil ? " (20%)" : "") in \(String(year))").foregroundColor(Palette.mute))
                    .font(Typo.secondary).monospacedDigit()
            }
            GeometryReader { g in
                let scale = Double(max(planned, cap)) * 1.06
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.soft)
                    Capsule().fill(over > 0 ? Palette.warn : Palette.acc)
                        .frame(width: w * CGFloat(Double(planned) / max(scale, 1)))
                    Rectangle().fill(Palette.ink).frame(width: 2, height: 14)
                        .offset(x: w * CGFloat(Double(cap) / max(scale, 1)) - 1)
                }
            }
            .frame(height: 6)
            if limit == nil {
                HStack(spacing: 10) {
                    Text("Closed mortgages usually cap extra payments at 20% of the original amount a year. Add your real limit from the agreement to check against it.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Use \(Money.format(twenty, decimals: false))") { store.data.mortgage!.prepaymentLimitPerYear = twenty }
                }
            } else if over > 0 {
                Text("Paying more than the limit on a closed term can bring a prepayment charge.")
                    .font(Typo.secondary).foregroundStyle(Palette.warn)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 10).fill(over > 0 || limit == nil ? Palette.warnSoft : Palette.side))
        .accessibilityElement(children: .combine)
    }
}

struct MortgageChart: View {
    @Environment(Store.self) private var store
    var plan: MortgageProjection?
    var base: MortgageProjection?
    var accountID: UUID

    struct Pt: Identifiable { var id: String; var date: Date; var value: Double; var series: String }

    // How a line is drawn, worked out here: inside the chart, older compilers give up on working out the types.
    func colour(_ series: String) -> Color { series == "Statements" ? Palette.ink : Palette.faint }
    func stroke(_ series: String) -> StrokeStyle {
        series == "Statements" ? StrokeStyle(lineWidth: 2) : StrokeStyle(lineWidth: 1.5, dash: [3, 3])
    }

    var body: some View {
        var pts: [Pt] = []
        let actual = store.data.transactions.filter { $0.accountID == accountID && $0.bankBalance != nil }.sorted { $0.date < $1.date }
        for t in actual { pts.append(Pt(id: "a\(t.id)", date: t.date.date, value: Double(-t.bankBalance!) / 100, series: "Statements")) }
        let planPts = (plan?.monthEndBalances ?? []).enumerated().map {
            Pt(id: "p\($0.offset)", date: $0.element.month.date, value: Double($0.element.balance) / 100, series: "With extra payments")
        }
        for (i, mb) in (base?.monthEndBalances ?? []).enumerated() {
            pts.append(Pt(id: "b\(i)", date: mb.month.date, value: Double(mb.balance) / 100, series: "Regular payments only"))
        }
        return Chart {
            ForEach(planPts) { pt in
                AreaMark(x: .value("Date", pt.date), y: .value("Balance", pt.value))
                    .foregroundStyle(LinearGradient(colors: [Palette.acc.opacity(0.16), Palette.acc.opacity(0)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Date", pt.date), y: .value("Balance", pt.value), series: .value("Series", pt.series))
                    .foregroundStyle(Palette.acc).lineStyle(StrokeStyle(lineWidth: 2))
            }
            ForEach(pts) { pt in
                LineMark(x: .value("Date", pt.date), y: .value("Balance", pt.value), series: .value("Series", pt.series))
                    .foregroundStyle(colour(pt.series))
                    .lineStyle(stroke(pt.series))
            }
            RuleMark(x: .value("Today", store.today.date)).foregroundStyle(Palette.faint.opacity(0.6))
                .annotation(position: .top, spacing: 4) { Text("Today").font(Typo.micro).foregroundStyle(Palette.mute) }
            if let end = plan?.payoffDate {
                PointMark(x: .value("Date", end.date), y: .value("Balance", 0)).symbolSize(36).foregroundStyle(Palette.acc)
                    .annotation(position: .top, alignment: .center, spacing: 6) {
                        Text("Paid off \(end.monthYear)").font(Typo.label).foregroundStyle(Palette.acc)
                    }
            }
        }
        .chartYScale(domain: 0...(ceil((pts + planPts).map(\.value).max() ?? 1) / 25_000 + 0.2).rounded(.up) * 25_000)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.line)
                AxisValueLabel { if let d = v.as(Double.self) { Text(Money.compact(Int(d * 100))).font(Typo.micro).foregroundStyle(Palette.faint) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .year)) { _ in
                AxisValueLabel(format: .dateTime.year(), centered: false).font(Typo.micro).foregroundStyle(Palette.faint)
            }
        }
        .chartLegend(.hidden)
        .accessibilityLabel("Mortgage balance over time")
    }
}

struct ScheduleTable: View {
    @Environment(Store.self) private var store
    var plan: MortgageProjection?
    private let showAllState = State<Bool>(initialValue: false)
    private var showAll: Bool { get { showAllState.wrappedValue } nonmutating set { showAllState.wrappedValue = newValue } }

    var body: some View {
        let m = store.data.mortgage!
        let bank = MortgageEngine.bankInterest(transactions: store.data.transactions, config: m)
        let recent = store.data.transactions
            .filter { $0.accountID == m.accountID && $0.date >= store.today.adding(months: -3) }
            .sorted { $0.date != $1.date ? $0.date < $1.date : abs($0.bankBalance ?? 0) > abs($1.bankBalance ?? 0) }
        let future = Array((plan?.rows ?? []).prefix(showAll ? 400 : 10))
        PageSection(title: "Payment schedule", subtitle: "Interest accrues daily and is charged with each payment. Extra payments go straight to principal.") {
            VStack(spacing: 0) {
                header
                ForEach(Array(recent.enumerated()), id: \.element.id) { i, t in
                    let isExtra = t.payee.lowercased().contains("principal")
                    row(glyph: .cleared, date: t.date, kind: isExtra ? "Extra" : "Payment", payment: Money.format(abs(t.amount)),
                        interest: "—", bank: bank[t.date].map { Money.format($0) } ?? "—", principal: "—",
                        balance: t.bankBalance.map { Money.format(abs($0)) } ?? "—")
                        .separated(i > 0)
                }
                TodayMarker(balance: store.projection.mortgageOwedToday(m), day: store.today)
                ForEach(Array(future.enumerated()), id: \.offset) { i, r in
                    row(glyph: .scheduled, date: r.date, kind: r.kind == .extra ? "Extra" : "Payment",
                        payment: Money.format(r.payment),
                        interest: r.kind == .extra && r.interest == 0 ? "—" : Money.format(r.interest), bank: "",
                        principal: Money.format(r.principal), balance: Money.format(r.balance), note: r.movedReason)
                        .separated(i > 0)
                }
                HStack {
                    LinkButton(title: showAll ? "Show fewer" : "Show all \(plan?.rows.count ?? 0) payments") { showAll.toggle() }
                    Spacer()
                }
                .padding(.top, 12)
            }
        }
    }

    var header: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 12, height: 1)
            ColumnHeader(text: "Date").frame(width: 100)
            ColumnHeader(text: "Type").frame(width: 70)
            ColumnHeader(text: "Payment", alignment: .trailing)
            ColumnHeader(text: "Interest (est.)", alignment: .trailing)
            ColumnHeader(text: "Bank charged", alignment: .trailing)
            ColumnHeader(text: "Principal", alignment: .trailing)
            ColumnHeader(text: "Balance", alignment: .trailing)
        }
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Hairline() }
    }

    func row(glyph: StatusGlyph.Kind, date: Day, kind: String, payment: String, interest: String, bank: String, principal: String,
             balance: String, note: String? = nil) -> some View {
        HStack(spacing: 12) {
            StatusGlyph(kind: glyph).frame(width: 12)
            Text(date.medium).foregroundStyle(Palette.mute).frame(width: 100, alignment: .leading).help(note ?? "")
            Text(kind).foregroundStyle(kind == "Extra" ? Palette.acc : Palette.mute).frame(width: 70, alignment: .leading)
            Text(payment).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .trailing)
            Text(interest).foregroundStyle(Palette.mute).frame(maxWidth: .infinity, alignment: .trailing)
            Text(bank).foregroundStyle(Palette.mute).frame(maxWidth: .infinity, alignment: .trailing)
            Text(principal).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .trailing)
            Text(balance).fontWeight(.semibold).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(Typo.secondary).monospacedDigit()
        .frame(minHeight: 34)
    }
}

/// Everything the interest calculation uses, in a side panel.
struct LoanTerms: View {
    @Environment(Store.self) private var store
    /// The As of day being typed, kept until the field is done with it, so a half-typed date doesn't move (#331).
    private let draftState = State<Day?>(initialValue: nil)
    private var asOfDraft: Day? { get { draftState.wrappedValue } nonmutating set { draftState.wrappedValue = newValue } }
    /// The day the balance was held as of, when that isn't the day picked.
    private let noteState = State<Day?>(initialValue: nil)
    private var heldNote: Day? { get { noteState.wrappedValue } nonmutating set { noteState.wrappedValue = newValue } }
    @FocusState private var asOfFocused: Bool
    /// The balance before this visit's first edit of Balance or As of, which each write on their own.
    private let startState = State<MortgageBalanceStart?>(initialValue: nil)
    private var start: MortgageBalanceStart? { get { startState.wrappedValue } nonmutating set { startState.wrappedValue = newValue } }

    /// Balance and As of set the mortgage and its account together, as everywhere else does (#331).
    private func setBalance(_ owed: Cents, known: Day) {
        heldNote = nil
        if start == nil, let m = store.data.mortgage { start = MortgageBalanceStart(m) }
        guard let held = store.data.setMortgageBalance(owed, known: known, since: start) else { return }
        if held != known { heldNote = held }
    }

    private func commitAsOf() {
        guard let picked = asOfDraft, let m = store.data.mortgage else { return }
        asOfDraft = nil
        if picked != m.balanceDate { setBalance(m.balance, known: picked) }
    }

    var body: some View {
        let m = Binding(get: { store.data.mortgage! }, set: { store.data.mortgage = $0 })
        let cfg = m.wrappedValue
        // Leaving the field without a change writes it again: that's no new balance, so its day stays. A new amount is
        // a correction for the day the balance was known, not the payment day it's held as of.
        let balance = Binding(get: { cfg.balance }, set: { v in
            let d = store.data
            if v != d.mortgage!.balance { setBalance(v, known: d.mortgageBalanceKnown(d.mortgage!)) }
        })
        let asOf = Binding(get: { asOfDraft ?? cfg.balanceDate }, set: { day in
            heldNote = nil
            asOfDraft = day
            if !asOfFocused { commitAsOf() }
        })
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Loan terms").font(Typo.section)
                Text("Everything the interest calculation uses").font(Typo.secondary).foregroundStyle(Palette.mute)
            }

            VStack(alignment: .leading, spacing: 14) {
                FieldGrid {
                    Field(label: "Balance") { CentsField(title: "Balance", cents: balance) }
                    Field(label: "As of", hint: heldNote == cfg.balanceDate ? heldNote.map(AppData.mortgageHeldNote) : nil) {
                        DayPicker(title: "As of", day: asOf)
                            .focused($asOfFocused)
                            .onSubmit(commitAsOf)
                            .onChange(of: asOfFocused) { _, focused in if !focused { commitAsOf() } }
                    }
                    Field(label: "Annual rate") { PercentField(value: m.annualRate) }
                    Field(label: "Days in a year") {
                        Stepper("\(cfg.daysPerYear)", value: m.daysPerYear, in: 360...366).monospacedDigit()
                    }
                }
                Field(label: "Compounding") {
                    Picker("Compounding", selection: m.compounding) {
                        ForEach(Compounding.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .menuField()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("balance × daily rate × days").font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.mute)
                    TermRow(label: "Daily rate", value: String(format: "%.6f%%", cfg.dailyRate * 100))
                    TermRow(label: "Effective annual", value: String(format: "%.4f%%", cfg.effectiveAnnualRate * 100))
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.bg))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
            }

            VStack(alignment: .leading, spacing: 10) {
                GroupLabel(text: "Regular payment, from \(store.accountName(cfg.payFromAccountID))")
                VStack(spacing: 0) {
                    ForEach(Array(cfg.payments.sorted { $0.from > $1.from }.enumerated()), id: \.element.id) { i, pc in
                        let idx = cfg.payments.firstIndex { $0.id == pc.id }!
                        let isCurrent = pc.id == cfg.currentPayment?.id
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(pc.from.monthYear).font(isCurrent ? Typo.bodyMedium : Typo.body)
                                    .foregroundStyle(isCurrent ? Palette.ink : Palette.mute)
                                if !pc.note.isEmpty || isCurrent {
                                    Text(isCurrent ? "Current" + (pc.note.isEmpty ? "" : " · \(pc.note)") : pc.note)
                                        .font(Typo.label).foregroundStyle(isCurrent ? Palette.acc : Palette.faint)
                                }
                            }
                            Spacer()
                            if isCurrent {
                                CentsField(title: "Payment", cents: m.payments[idx].amount).frame(width: 110)
                            } else {
                                MoneyText(cents: pc.amount, weight: .regular, muted: true)
                            }
                        }
                        .frame(minHeight: 38)
                        .separated(i > 0)
                    }
                }
                LinkButton(title: "Payment changed", systemImage: "plus") {
                    let cur = cfg.currentPayment
                    m.wrappedValue.payments.append(PaymentChange(from: store.today.firstOfMonth.adding(months: 1),
                                                                 amount: cur?.amount ?? 0, taxPortion: cur?.taxPortion ?? 0))
                }
                if let cur = cfg.currentPayment, let idx = cfg.payments.firstIndex(where: { $0.id == cur.id }) {
                    Field(label: "Property tax part", hint: "The part of each payment that goes to property tax: the payment, less its interest and principal on your statement.") {
                        CentsField(title: "Tax", cents: m.payments[idx].taxPortion).frame(width: 130)
                    }
                    .padding(.top, 6)
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                GroupLabel(text: "Term")
                FieldGrid {
                    Field(label: "Original amount") { CentsField(title: "Original", cents: m.originalAmount) }
                    Field(label: "Term") { Input(placeholder: "e.g. 2-year closed", text: m.termName) }
                    Field(label: "Renews") {
                        DayPicker(title: "Renews", day: Binding(get: { cfg.renewalDate ?? store.today }, set: { m.wrappedValue.renewalDate = $0 }))
                    }
                    Field(label: "Prepay limit / year") {
                        CentsField(title: "Limit", cents: Binding(get: { cfg.prepaymentLimitPerYear ?? 0 },
                                                                  set: { m.wrappedValue.prepaymentLimitPerYear = $0 > 0 ? $0 : nil }))
                    }
                }
            }
        }
    }
}

struct TermRow: View {
    var label: String
    var value: String
    var body: some View {
        HStack {
            Text(label).foregroundStyle(Palette.mute)
            Spacer()
            Text(value).foregroundStyle(Palette.ink)
        }
        .font(Typo.secondary).monospacedDigit()
    }
}

/// A rate stored as a fraction, edited as a percentage.
