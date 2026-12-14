import SwiftUI
import FinanceCore

/// Your pay: each job's coming pays, the year's tax across all of them, and the statements so far.
struct PayView: View {
    @Environment(Store.self) private var store
    private let yearState = State<Int?>(initialValue: nil)
    private var year: Int? { get { yearState.wrappedValue } nonmutating set { yearState.wrappedValue = newValue } }
    /// The row that's open: a statement's lines, or how a coming pay is worked out.
    enum Opened: Hashable { case statement(UUID), forecast(Day) }
    private let openState = State<Opened?>(initialValue: nil)
    private var open: Opened? { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }
    /// Which job: 0 is the main one.
    private let jobState = State<Int>(initialValue: 0)
    private var job: Int { get { jobState.wrappedValue } nonmutating set { jobState.wrappedValue = newValue } }
    private let addingState = State<Bool>(initialValue: false)
    private var adding: Bool { get { addingState.wrappedValue } nonmutating set { addingState.wrappedValue = newValue } }
    private let confirmRemoveState = State<Bool>(initialValue: false)
    /// Coming pays past the first ten, to the end of the tenth one's year.
    private let allPaysState = State<Bool>(initialValue: false)
    private var allPays: Bool { get { allPaysState.wrappedValue } nonmutating set { allPaysState.wrappedValue = newValue } }

    var body: some View {
        let jobs = store.data.jobs
        Group {
            if jobs.isEmpty && !adding {
                Page {
                    EmptyState(title: "No job set up yet",
                               message: "Add your job to see each pay ahead: income tax, CPP and EI the way payroll works them out, with raises. Or ask your AI assistant to add your pay statements (PDFs from your payroll portal) and it's set up from them.",
                               systemImage: "dollarsign.circle", actionTitle: "Add a Job") { adding = true }
                }
            } else {
                Page {
                    ProvinceRulesNotice()
                    switcher(jobs)
                    if adding {
                        AddJobForm(onDone: { i in
                            adding = false
                            if let i { job = i }
                        })
                    } else if !jobs.isEmpty {
                        let j = min(max(job, 0), jobs.count - 1)
                        page(jobs[j], index: j)
                    }
                }
            }
        }
        .navigationTitle("Pay")
        .onAppear { focus() }
        .onChange(of: store.focusJob) { _, _ in focus() }
    }

    func focus() {
        guard let id = store.focusJob else { return }
        if let i = store.data.jobs.firstIndex(where: { $0.ruleID == id }) { job = i; adding = false; open = nil }
        store.focusJob = nil
    }

    @ViewBuilder func switcher(_ jobs: [PayrollProfile]) -> some View {
        HStack(spacing: 14) {
            if jobs.count > 1 {
                Picker("Job", selection: Binding(get: { adding ? -1 : min(job, jobs.count - 1) }, set: { job = $0; adding = false; open = nil })) {
                    ForEach(jobs.indices, id: \.self) { Text(jobs[$0].employer).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Spacer()
            if !adding {
                LinkButton(title: "Add a job", systemImage: "plus") { adding = true }
            }
        }
    }

    @ViewBuilder func page(_ p: PayrollProfile, index j: Int) -> some View {
        let today = store.today
        let rule = store.data.rule(p.ruleID)
        // To the end of a year, so the rest of the tenth pay's year is all there to show.
        let ahead = max(today, rule?.schedule.start ?? today).adding(months: 14), horizon = Day(ahead.year, 12, 31)
        // Keyed by the day each is scheduled for, which tells two pays moved onto the same business day apart.
        let scheduled = store.data.pays(of: p, through: max(horizon, Day(today.year + 1, 12, 31)))
            .filter { !$0.value.isStatement && $0.value.pay.payDate >= today }.map { (day: $0.key, pay: $0.value.pay) }
            .sorted { ($0.pay.payDate, $0.day) < ($1.pay.payDate, $1.day) }
        let coming = scheduled.map(\.pay)
        // A job that hasn't started yet: its taxes are from the year it starts, not this one.
        let starts = rule.map(\.schedule.start).flatMap { $0 > today && p.statements.isEmpty ? $0 : nil }
        let taxYears = starts.map { [$0.year, $0.year + 1] } ?? [today.year, today.year + 1]
        let y = year.flatMap { taxYears.contains($0) ? $0 : nil } ?? taxYears[0]
        let est = store.data.taxEstimate(year: y)
        let thisYear = p.statements.filter { $0.payDate.year == today.year }
        let others = store.data.jobs.count > 1
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(p.employer).font(Typo.section).foregroundStyle(Palette.ink)
                Text("Deposited by “\(rule?.name ?? "no scheduled item")” · \(p.periodsPerYear) pays a year"
                     + (p.rrspRate + p.employerRRSPRate > 0 ? " · RRSP \(pct(p.rrspRate)) matched \(pct(p.employerRRSPRate))" : "")
                     + (p.statements.isEmpty ? " · worked out from gross pay" : ""))
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            Spacer()
        }

        StatStrip {
            if let n = coming.first {
                KeyStat(label: n.payDate > today.adding(months: 2) ? "First pay" : "Next pay", value: Money.format(n.net), note: n.payDate.medium)
            }
            let g = coming.first.map(\.gross) ?? p.gross(on: today)
            KeyStat(label: "Gross a pay", value: Money.format(g), note: Money.format(g * p.periodsPerYear, decimals: false) + " a year")
            if !thisYear.isEmpty {
                KeyStat(label: "Deposited in \(today.year)", value: Money.format(thisYear.reduce(0) { $0 + $1.net }, decimals: false),
                        note: "\(thisYear.count) statements")
            }
            if let starts {
                KeyStat(label: "Starts", value: starts.medium,
                        note: store.data.resolvedRetirement.map { "At \($0.age(on: starts))" } ?? relativeDay(starts, today: today))
            } else if let e = store.data.taxEstimate(year: today.year) {
                KeyStat(label: e.refund >= 0 ? "\(today.year) refund, estimated" : "\(today.year) owing, estimated",
                        value: Money.format(abs(e.refund), decimals: false), note: others ? "All your jobs; see below" : "See the estimate below",
                        valueColor: e.refund >= 0 ? Palette.acc : Palette.warn)
            }
        }

        PageSection(title: "Your job", subtitle: "What the forecast expects from it: its pay, until when, raises, and where its RRSP contributions go") {
            JobControls(index: j)
        }

        PageSection(title: "Coming pays", subtitle: "Worked out the way payroll does it, with this year's rates (later years use the latest tables). Light rows change from the pay before. Click a pay to see how it's worked out.") {
            VStack(spacing: 0) {
                payHeader
                if coming.isEmpty {
                    Text(rule == nil ? "Choose the scheduled item this pay is deposited by, above." : "No pays ahead: the job has ended, or it has no gross pay yet.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).padding(.vertical, 10)
                }
                // The first ten, then the rest of the tenth one's year on asking.
                let lastYear = scheduled.prefix(10).last?.pay.payDate.year ?? today.year
                let rest = scheduled.dropFirst(10).filter { $0.pay.payDate.year == lastYear }.count
                ForEach(Array(scheduled.prefix(allPays ? 10 + rest : 10).enumerated()), id: \.offset) { i, row in
                    let before = i > 0 ? coming[i - 1] : thisYear.max { $0.payDate < $1.payDate }
                    payRow(row.pay, note: change(from: before, to: row.pay), opens: .forecast(row.day))
                    if open == .forecast(row.day), let story = store.data.payStory(of: p, scheduled: row.day) {
                        // The limit is entered on Investments, which needs Wealthsimple, and only for this year.
                        PayStubView(story: story, depositTo: store.data.account(rule?.accountID)?.name,
                                    canEnterRoom: store.data.wealthsimple?.accounts.isEmpty == false && row.pay.payDate.year == today.year) { forecastMath(story) }
                    }
                }
                if rest > 0 {
                    HStack {
                        LinkButton(title: allPays ? "Show fewer" : "Show the rest of \(String(lastYear)) (\(rest) more \(rest == 1 ? "pay" : "pays"))",
                                   systemImage: allPays ? "chevron.up" : "chevron.down") { allPays.toggle() }
                        Spacer()
                    }
                    .padding(.top, 10)
                }
            }
        }

        PageSection(title: "Tax for the year", subtitle: (starts.map { "From \(String($0.year)), when this job starts. " } ?? "") + (others
                    ? "What you'll owe on the year's income from all your jobs, against what each one takes off your pay."
                    : "What you'll owe on the year's income, against what's taken off your pay.")) {
            Picker("Year", selection: Binding(get: { y }, set: { year = $0 })) {
                ForEach(taxYears, id: \.self) { Text(String($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            if let e = est, let main = store.data.payroll { estimate(e, main) }
            else { Text("No pay from any job in \(String(y)).").font(Typo.secondary).foregroundStyle(Palette.mute) }
        }

        PageSection(title: "Statements", subtitle: p.statements.isEmpty ? nil : "Newest first. Each deposit is split into these lines.") {
            if p.statements.isEmpty {
                Text("None for this job: its pays are worked out from the gross pay above. Ask your AI assistant to add its pay statements and they take over, the way they do for \(store.data.payroll?.employer ?? "your main job").")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    payHeader
                    ForEach(p.statements.sorted { $0.payDate > $1.payDate }) { s in
                        payRow(s, note: nil, opens: .statement(s.id))
                        if open == .statement(s.id) { detail(s) }
                    }
                }
            }
        }

        if j > 0 || p.statements.isEmpty {
            HStack {
                LinkButton(title: "Remove this job", systemImage: "trash") { confirmRemoveState.wrappedValue = true }
                Spacer()
            }
            .confirmationDialog("Remove “\(p.employer)”?", isPresented: confirmRemoveState.projectedValue) {
                Button("Remove", role: .destructive) {
                    store.data.removeJob(j)
                    job = 0
                }
            } message: {
                Text("Its deposit item, “\(rule?.name ?? "")”, stays and goes back to its own amount." + (p.statements.isEmpty ? "" : " Its \(p.statements.count) pay statements are removed."))
            }
        }
    }

    func pct(_ r: Double) -> String { (r * 100).formatted(.number.precision(.fractionLength(0...2))) + "%" }

    var payHeader: some View {
        HStack(spacing: 12) {
            ColumnHeader(text: "Pay date").frame(width: 110, alignment: .leading)
            ColumnHeader(text: "Gross", alignment: .trailing).frame(width: 90)
            ColumnHeader(text: "Income tax", alignment: .trailing).frame(width: 90)
            ColumnHeader(text: "CPP", alignment: .trailing).frame(width: 80)
            ColumnHeader(text: "EI", alignment: .trailing).frame(width: 70)
            ColumnHeader(text: "Other", alignment: .trailing).frame(width: 80)
            ColumnHeader(text: "Net", alignment: .trailing).frame(width: 90)
            Spacer()
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder func payRow(_ s: PayStatement, note: String?, opens: Opened) -> some View {
        let other = s.deductions - s.statutory
        Button {
            withAnimation(.easeOut(duration: 0.15)) { open = open == opens ? nil : opens }
        } label: {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text(s.payDate.medium).font(Typo.body).foregroundStyle(Palette.ink)
                    if s.document != nil { Image(systemName: "paperclip").font(.system(size: 10)).foregroundStyle(Palette.faint) }
                }
                .frame(width: 110, alignment: .leading)
                MoneyText(cents: s.gross, weight: .regular).frame(width: 90, alignment: .trailing)
                MoneyText(cents: s.total(.incomeTax), weight: .regular, muted: true).frame(width: 90, alignment: .trailing)
                MoneyText(cents: s.total(.cpp) + s.total(.cpp2), weight: .regular, muted: true).frame(width: 80, alignment: .trailing)
                MoneyText(cents: s.total(.ei) + s.total(.qpip), weight: .regular, muted: true).frame(width: 70, alignment: .trailing)
                MoneyText(cents: other, weight: .regular, muted: true).frame(width: 80, alignment: .trailing)
                MoneyText(cents: s.net).frame(width: 90, alignment: .trailing)
                if let note { Tag(text: note, tone: .accent) }
                Spacer()
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(opens == .statement(s.id) ? "Show the statement's lines" : "Show how this pay is worked out")
        Hairline()
    }

    /// What changes from one pay to the next, worth pointing out.
    func change(from a: PayStatement?, to b: PayStatement) -> String? {
        guard let a else { return nil }
        if b.payDate.year != a.payDate.year { return "New year: CPP and EI start again" }
        // Only a real drop counts; CPP and EI move by cents with the benefits on each pay.
        if a.total(.ei) > 0 && b.total(.ei) < a.total(.ei) / 2 { return b.total(.ei) == 0 ? "EI maxed out" : "EI reaches its maximum" }
        if a.total(.cpp) > 0 && b.total(.cpp) < a.total(.cpp) / 2 { return b.total(.cpp) == 0 ? "CPP maxed out" : "CPP reaches its maximum" }
        if a.total(.cpp2) > 0 && b.total(.cpp2) == 0 { return "CPP2 maxed out" }
        if b.gross != a.gross { return "Pay changes" }
        return nil
    }

    @ViewBuilder func detail(_ s: PayStatement) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(s.items.filter { $0.amount != 0 || $0.yearToDate != nil }) { i in
                HStack(spacing: 12) {
                    Text(i.name).font(Typo.body).foregroundStyle(Palette.ink).frame(width: 180, alignment: .leading)
                    Text(i.kind.label).font(Typo.secondary).foregroundStyle(Palette.faint).frame(width: 110, alignment: .leading)
                    MoneyText(cents: i.kind.isDeduction ? -i.amount : i.amount, weight: .regular, muted: i.kind == .benefit)
                        .frame(width: 100, alignment: .trailing)
                    if let y = i.yearToDate {
                        Text("\(Money.format(y)) this year").font(Typo.secondary).foregroundStyle(Palette.faint).monospacedDigit()
                    }
                    Spacer()
                }
            }
            HStack {
                Text("Taxable benefits aren't paid to you; they're taxed as income.").font(Typo.secondary).foregroundStyle(Palette.faint)
                Spacer()
                if let doc = s.document {
                    LinkButton(title: "Open the statement", systemImage: "doc.richtext") {
                        let url = store.documents.url(doc)
                        if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.open(url) }
                        else { store.notify("The copy of this statement is missing (\(doc)).") }
                    }
                }
            }
            .padding(.top, 6)
        }
        .padding(.vertical, 10).padding(.leading, 12)
        Hairline()
    }

    /// The math behind a coming pay's stub, laid out as a worksheet: each line as its sum (what it's on × its rate =
    /// the amount), income tax worked step by step, and the net as gross less what's taken off. Exact to the cent.
    @ViewBuilder func forecastMath(_ story: PayStory) -> some View {
        let w = story.working, pay = w.pay
        let groups: [(String, [ForecastWorking.Line])] = [
            ("Pay", w.lines.filter { $0.kind == .earning }),
            ("Taxable benefits, not paid to you", w.lines.filter { $0.kind == .benefit }),
            ("Taken off", story.mathLines.filter(\.kind.isDeduction))
        ].filter { !$0.1.isEmpty }
        // Only once the maximum was paid before this pay: the pay that reaches it still takes enhanced CPP off.
        let cppDone = w.statutory.cppLeft == 0
        VStack(alignment: .leading, spacing: 0) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 7) {
                ForEach(groups, id: \.0) { g in
                    GridRow { ColumnHeader(text: g.0).gridCellColumns(6) }
                        .padding(.top, 8)
                    ForEach(Array(g.1.enumerated()), id: \.offset) { _, l in
                        sumRow(l, sum: story.contribution(l.kind) == nil)
                        if l.kind == .incomeTax {
                            GridRow { taxWorking(w).gridCellColumns(6) }
                        }
                        if let c = story.contribution(l.kind) {
                            GridRow { ContributionWorking(c: c, quebec: w.employment == .quebec).gridCellColumns(6) }
                        }
                    }
                }
                GridRow { Hairline().gridCellColumns(6) }
                GridRow {
                    (Text("Net").font(Typo.bodySemibold).foregroundColor(Palette.ink)
                     + Text("  what's deposited").font(Typo.secondary).foregroundColor(Palette.faint))
                    figure(pay.gross)
                    op("−")
                    figure(pay.deductions, width: 84)
                    op("=")
                    MoneyText(cents: pay.net).frame(width: 100, alignment: .trailing)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                if store.data.jobs.count > 1 {
                    Text("Each of your jobs takes its own CPP and EI, up to each maximum. What's taken past the year's maximum for all of them together comes back when you file your taxes.")
                }
                if cppDone {
                    Text("With CPP done for the year, its enhanced part no longer comes off taxable income"
                         + (pay.total(.cpp2) > 0 ? "; CPP2, which comes in after it, does." : ", so income tax goes up a little."))
                }
                Text("An estimate: income tax is worked out as if every pay this year were like this one, the way payroll does it.")
                if w.tablesCarriedForward {
                    Text("\(String(pay.payDate.year))'s tax tables aren't published yet; this uses the latest ones.").foregroundStyle(Palette.warn)
                }
            }
            .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).stroke(Palette.line))
    }

    /// One line as its sum: name and where it comes from, then base (less any exemption) × rate = amount.
    /// Without `sum`, the name and amount only: CPP, CPP2 and EI have their sums in a box under them.
    @ViewBuilder func sumRow(_ l: ForecastWorking.Line, sum: Bool = true) -> some View {
        let quiet = l.kind == .benefit
        GridRow {
            (Text(l.name).font(l.kind == .incomeTax ? Typo.bodySemibold : Typo.body).foregroundColor(quiet ? Palette.mute : Palette.ink)
             + Text(l.note.isEmpty ? "" : "  \(l.note)").font(Typo.secondary).foregroundColor(Palette.faint))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if sum, let b = l.base {
                    // The exemption comes off before the rate: (pay − exemption) × rate.
                    Text(l.less.map { "(\(Money.format(b)) − \(Money.format($0)))" } ?? Money.format(b))
                } else { Text("") }
            }
            .font(Typo.body).monospacedDigit().foregroundStyle(Palette.mute).frame(width: 170, alignment: .trailing)
            op(l.rate == nil || !sum ? "" : "×")
            Text(sum ? l.rate ?? "" : "").font(Typo.body).monospacedDigit().foregroundStyle(Palette.mute).frame(width: 84, alignment: .trailing)
            op("=")
            // Positive, as the sum gives it: the section says it's taken off, and the net subtracts it.
            MoneyText(cents: l.amount, weight: .regular, muted: quiet || l.amount == 0)
                .frame(width: 100, alignment: .trailing)
        }
    }

    func op(_ s: String) -> some View {
        Text(s).font(Typo.body).foregroundStyle(Palette.faint).frame(width: 14)
    }

    func figure(_ c: Cents, width: CGFloat = 170) -> some View {
        Text(Money.format(c)).font(Typo.body).monospacedDigit().foregroundStyle(Palette.mute).frame(width: width, alignment: .trailing)
    }

    /// Income tax step by step: taxable pay, the year's, each tax on its brackets after credits, back to one pay.
    @ViewBuilder func taxWorking(_ w: ForecastWorking) -> some View {
        let s = w.statutory, pay = w.pay
        let match = pay.items.filter(\.isEmployerRRSP).reduce(0) { $0 + $1.amount }
        let p = String(s.periods)
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 5) {
                step(pay.benefits > 0 ? "Pay and taxable benefits" : "Pay", PayrollEngine.c(s.pensionable))
                if s.rrsp > 0.004 { step("− RRSP" + (match > 0 ? ", yours and the match" : ""), PayrollEngine.c(s.rrsp)) }
                if s.enhancedCPP > 0.004 {
                    let (cpp, cpp2) = (pay.total(.cpp) > 0, pay.total(.cpp2) > 0)
                    step(cpp && cpp2 ? "− Enhanced part of CPP, and CPP2" : cpp ? "− Enhanced part of CPP" : "− CPP2", PayrollEngine.c(s.enhancedCPP))
                }
                GridRow {
                    Text("Taxable this pay").font(Typo.secondaryMedium).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
                    Text(Money.format(PayrollEngine.c(w.taxablePerPay))).font(Typo.secondaryMedium).monospacedDigit().foregroundStyle(Palette.ink).frame(width: 170, alignment: .trailing)
                    op("×")
                    Text("\(p) pays").font(Typo.secondary).foregroundStyle(Palette.mute).frame(width: 84, alignment: .trailing)
                    op("=")
                    Text(Money.format(PayrollEngine.c(s.taxable), decimals: false) + " a year").font(Typo.secondaryMedium).monospacedDigit()
                        .foregroundStyle(Palette.ink).fixedSize().frame(width: 88, alignment: .trailing)
                }
            }
            ForEach([w.federal, w.provincial], id: \.self) { b in
                let name = b.province.map(\.name) ?? "Federal"
                VStack(alignment: .leading, spacing: 5) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8) {
                        GridRow {
                            Text("\(name): about \(Money.format(PayrollEngine.c(b.onBrackets), decimals: false)) on the brackets, "
                                 + (b.ownRules ? "then credits and \(name)'s own rules, below" : "less credits"))
                                .font(Typo.secondary).foregroundStyle(Palette.mute).frame(maxWidth: .infinity, alignment: .leading)
                            Text(Money.format(PayrollEngine.c(b.tax))).font(Typo.secondary).monospacedDigit().foregroundStyle(Palette.mute).frame(width: 170, alignment: .trailing)
                            op("÷")
                            Text(p).font(Typo.secondary).foregroundStyle(Palette.mute).frame(width: 84, alignment: .trailing)
                            op("=")
                            Text(Money.format(PayrollEngine.c(b.tax / Double(s.periods)))).font(Typo.secondaryMedium).monospacedDigit()
                                .foregroundStyle(Palette.ink).frame(width: 88, alignment: .trailing)
                        }
                    }
                }
            }
            Text("The next dollar of taxable income is taxed at \(pct(w.marginalRate)) (\(pct(w.federal.marginal)) federal, \(pct(w.provincial.marginal)) \(s.taxedBy.name)), credits and \(s.taxedBy.name)'s own rules included; on average it's \(pct(w.averageRate)). Credits: the basic personal amount, CPP, EI and the Canada employment amount\(s.taxedBy.taxExtras).")
                .font(Typo.secondary).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.hover))
        .padding(.vertical, 2)
    }

    func step(_ label: String, _ c: Cents) -> some View {
        GridRow {
            Text(label).font(Typo.secondary).foregroundStyle(Palette.mute).frame(maxWidth: .infinity, alignment: .leading)
            Text(Money.format(c)).font(Typo.secondary).monospacedDigit().foregroundStyle(Palette.mute).frame(width: 170, alignment: .trailing)
            Color.clear.frame(width: 14, height: 1)
            Color.clear.frame(width: 84, height: 1)
            Color.clear.frame(width: 14, height: 1)
            Color.clear.frame(width: 88, height: 1)
        }
    }

    func estimateRows(_ e: TaxYearEstimate, _ ws: WSTaxYear?) -> [(String, Cents, String?)] {
        let several = store.data.jobs.count > 1
        var rows: [(String, Cents, String?)] = [
            ("Employment income", e.employment, (e.jobs > 1 ? "Pay and taxable benefits from \(e.jobs) jobs: " : "Pay and taxable benefits: ")
                + "\(e.paysCounted) statements, \(e.paysForecast) pays forecast")
        ]
        if let ws {
            rows.append(("Wealthsimple income", e.wealthsimpleIncome,
                         "Interest \(Money.format(ws.interest)) and dividends \(Money.format(ws.dividends)) outside registered accounts, so far"))
        }
        rows += [
            ("Other income", e.otherIncome, ws == nil ? "Interest and other income outside \(several ? "your jobs" : "this job"), set below"
                : "Outside \(several ? "your jobs" : "this job") and Wealthsimple, set below"),
            ("RRSP deduction", -e.rrspDeduction, ws.map { "Through payroll, \(Money.format($0.rrspContributions)) deposited at Wealthsimple, and other, set below" }
                ?? "Through payroll (yours and your employer's) and on your own"),
            ("Enhanced CPP and CPP2", -e.cppDeduction, "Deducted from income"),
            ("Taxable income", e.taxable, nil),
            ("Federal tax", e.federal, nil),
            ("\(e.province.name) tax", e.provincial, nil),
            ("Tax for the year", e.payable, nil),
            ("Taken off your pay", e.withheld, nil)
        ]
        if e.overpaid > 0 {
            rows.append(("CPP and EI over the maximum", e.overpaid, "Each employer took them as if it were your only job; what's over the year's maximum comes back"))
        }
        return rows
    }

    @ViewBuilder func estimate(_ e: TaxYearEstimate, _ p: PayrollProfile) -> some View {
        let ws = store.data.wealthsimple?.tax(e.year)
        let rows = estimateRows(e, ws)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(spacing: 12) {
                    Text(r.0).font(r.2 == nil ? Typo.bodySemibold : Typo.body).foregroundStyle(Palette.ink).frame(width: 200, alignment: .leading)
                    MoneyText(cents: r.1, weight: r.2 == nil ? .semibold : .regular).frame(width: 110, alignment: .trailing)
                    if let n = r.2 { Text(n).font(Typo.secondary).foregroundStyle(Palette.faint) }
                    Spacer()
                }
                .padding(.vertical, 5)
            }
            Hairline().padding(.vertical, 4)
            HStack(spacing: 12) {
                Text(e.refund >= 0 ? "Refund, estimated" : "Owing, estimated").font(Typo.bodySemibold)
                    .foregroundStyle(e.refund >= 0 ? Palette.acc : Palette.warn).frame(width: 200, alignment: .leading)
                MoneyText(cents: abs(e.refund), color: e.refund >= 0 ? Palette.acc : Palette.warn).frame(width: 110, alignment: .trailing)
                Spacer()
            }
            .padding(.vertical, 5)
            if e.tablesCarriedForward {
                Text("\(e.year)'s tax tables aren't published yet; this uses the latest ones.").font(Typo.secondary).foregroundStyle(Palette.warn)
            }
            FieldGrid {
                Field(label: ws == nil ? "Other income for the year" : "Other income outside Wealthsimple",
                      hint: ws == nil ? "Interest, dividends, side income. Last year's return is a good guide." : "Interest elsewhere (EQ, say), side income. Wealthsimple's is counted above.") {
                    CentsField(title: "Other income", cents: Binding(get: { store.data.payroll?.otherIncome ?? 0 },
                                                                       set: { store.data.payroll?.otherIncome = $0 }))
                }
                Field(label: ws == nil ? "RRSP contributions on your own" : "Other RRSP contributions",
                      hint: ws == nil ? "Beyond payroll, made for this tax year (including the first 60 days of next year)." : "Beyond payroll and Wealthsimple deposits in \(e.year), including any made in the first 60 days of \(e.year + 1) for \(e.year).") {
                    CentsField(title: "RRSP on your own", cents: Binding(get: { store.data.payroll?.extraRRSP ?? 0 },
                                                                        set: { store.data.payroll?.extraRRSP = $0 }))
                }
                // Kept for this year only, as on Investments: next year's limit isn't known until this year's return.
                if e.year == store.today.year {
                    let year = store.today.year
                    Field(label: "RRSP deduction limit for \(String(year))", hint: "On your notice of assessment for last year, and in CRA My Account.") {
                        CentsField(title: "RRSP deduction limit", cents: Binding(
                            get: { store.data.payroll?.rrspRoomYear == year ? (store.data.payroll?.rrspRoom ?? 0) : 0 },
                            set: { v in
                                store.data.payroll?.rrspRoom = v > 0 ? v : nil
                                store.data.payroll?.rrspRoomYear = v > 0 ? year : nil
                            }))
                    }
                }
            }
            .padding(.top, 14)
            if let room = p.rrspRoom, let ry = p.rrspRoomYear, ry == e.year {
                let left = room - e.rrspDeduction
                Text("RRSP room for \(ry): \(Money.format(room, decimals: false)) from your notice of assessment; \(Money.format(left, decimals: false)) left after these contributions.")
                    .font(Typo.secondary).foregroundStyle(left < 0 ? Palette.warn : Palette.mute).padding(.top, 8)
            }
            Text("Federal and \(e.province.name) tax with the basic personal amounts, CPP, EI and Canada employment credits\(e.province.taxExtras). Other credits (donations, medical, tuition) aren't counted, so a real return may come out a little better.")
                .font(Typo.secondary).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            // In the darker of the two greys: this one is a caution, and has to be readable.
            Text(Disclaimer.short).font(Typo.secondary).foregroundStyle(Palette.mute).padding(.top, 4)
        }
    }
}


/// A job's pay, end, raises and payroll RRSP: the settings that carry it into Long term and Retirement.
struct JobControls: View {
    @Environment(Store.self) private var store
    /// Where the job is in `AppData.jobs`.
    var index: Int

    var body: some View {
        let data = store.data
        let jobs = data.jobs
        if jobs.indices.contains(index) {
            let p = jobs[index]
            VStack(alignment: .leading, spacing: 20) {
                FieldGrid(columns: 3) {
                    Field(label: "Employer") {
                        Input(placeholder: "Who pays you", text: Binding(get: { p.employer }, set: { v in store.data.updateJob(index) { $0.employer = v } }))
                    }
                    Field(label: "Deposited by", hint: "The scheduled income item it comes in by: its dates are pay days, its end date your last day.") {
                        Picker("Deposited by", selection: Binding(get: { p.ruleID }, set: { id in store.data.updateJob(index) { $0.ruleID = id } })) {
                            Text("Choose…").tag(UUID?.none)
                            ForEach(data.rules.filter { $0.direction == .income && ($0.id == p.ruleID || !data.jobRuleIDs.contains($0.id)) }) {
                                Text($0.name).tag(Optional($0.id))
                            }
                        }
                        .menuField(width: 220)
                    }
                    if p.statements.isEmpty {
                        let starts = data.rule(p.ruleID).map(\.schedule.start).flatMap { $0 > store.today ? $0 : nil }
                        Field(label: "Gross a pay", hint: starts.map { "Before tax, when it starts on \($0.medium). Raises come after that." }
                                ?? "Before tax, in today's dollars: it grows by the raise each year from now.") {
                            CentsField(title: "Gross a pay", cents: Binding(get: { p.gross(on: store.today) }, set: { v in
                                store.data.updateJob(index) { $0.setGross(v, today: store.today) }
                            }))
                        }
                    } else {
                        Field(label: "Gross a pay", hint: "From your newest statement; a new one updates it.") {
                            Text(Money.format(p.gross(on: store.today))).font(Typo.body).monospacedDigit().padding(.vertical, 4)
                        }
                    }
                }
                if p.statements.isEmpty {
                    FieldGrid(columns: 3) {
                        Field(label: "Pays a year", hint: periodsHint(p, rule: data.rule(p.ruleID))) {
                            PeriodsPicker(periods: Binding(get: { p.periodsPerYear }, set: { v in store.data.updateJob(index) { $0.periodsPerYear = v } }))
                        }
                        Field(label: "Your RRSP from each pay", hint: "A share of gross pay, if the employer runs a group RRSP.") {
                            PercentField(value: Binding(get: { p.rrspRate }, set: { v in store.data.updateJob(index) { $0.rrspRate = v } }), blankWhenZero: true)
                                .frame(width: 80)
                        }
                        Field(label: "Employer's match") {
                            PercentField(value: Binding(get: { p.employerRRSPRate }, set: { v in store.data.updateJob(index) { $0.employerRRSPRate = v } }), blankWhenZero: true)
                                .frame(width: 80)
                        }
                    }
                }
                forecastControls(p)
            }
        }
    }

    func periodsHint(_ p: PayrollProfile, rule: RecurringRule?) -> String? {
        guard let r = rule, let n = r.schedule.recurrence.perYear, n != p.periodsPerYear else { return "Tax is worked out per pay from this." }
        return "Its deposit item is \(r.schedule.recurrence.label.lowercased()), \(n) a year."
    }

    @ViewBuilder func forecastControls(_ p: PayrollProfile) -> some View {
        let data = store.data
        let rule = data.rule(p.ruleID)
        let last: Day? = rule.flatMap { r in if case .on(let d) = r.schedule.end { d } else { nil } }
        let plan = data.resolvedRetirement
        let starts = rule.map(\.schedule.start).flatMap { $0 > store.today ? $0 : nil }
        FieldGrid(columns: 3) {
            Field(label: "Last day at this job", hint: (starts.map { "Starts \($0.medium) (its deposit item's first date). " } ?? "") + (last.map { d in
                    "Pay stops after this day" + (plan.map { ", at \($0.age(on: d))" } ?? "")
                        + ". Other income follows its own dates." }
                  ?? "None: the pay carries on.")) {
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(get: { last != nil }, set: { on in
                        let fallback = max(store.today, starts ?? store.today).adding(months: 12 * 10)
                        setEnd(p, on ? (index == 0 ? plan.map { $0.birthday($0.retireAge).adding(days: -1) } ?? fallback : fallback) : nil)
                    }))
                    .toggleStyle(.checkbox).labelsHidden()
                    if let last {
                        DayPicker(title: "Last day", day: Binding(get: { last }, set: { setEnd(p, $0) }))
                    }
                }
            }
            Field(label: "Raise each year", hint: (p.yearlyRaise ?? 0) == 0
                    ? "None: forecast pays stay at today's amount. Inflation in your plan is \(PercentField.render(data.inflationRate))%."
                    : (p.raises.last.map { "From \(Day.monthNames[(p.raiseMonth ?? 1) - 1]) each year after the raise you've recorded from \($0.from.medium); none before it." }
                    ?? (p.statements.isEmpty
                    ? "From \(Day.monthNames[(p.raiseMonth ?? 1) - 1]) each year, " + (starts.map { "starting the first one after \($0.medium), when the job starts." } ?? "from today's gross.")
                    : "From \(Day.monthNames[(p.raiseMonth ?? 1) - 1]) each year, on the pay after your last statement. A new statement resets it."))) {
                HStack(spacing: 8) {
                    PercentField(value: Binding(get: { p.yearlyRaise ?? 0 }, set: { v in store.data.updateJob(index) { $0.yearlyRaise = v == 0 ? nil : v } }), blankWhenZero: true)
                        .frame(width: 80)
                    Picker("In", selection: Binding(get: { p.raiseMonth ?? 1 }, set: { v in store.data.updateJob(index) { $0.raiseMonth = v == 1 ? nil : v } })) {
                        ForEach(1...12, id: \.self) { Text(Day.monthNames[$0 - 1]).tag($0) }
                    }
                    .menuField(width: 90)
                    if (p.yearlyRaise ?? 0) < data.inflationRate {
                        LinkButton(title: "Match inflation") { store.data.updateJob(index) { $0.yearlyRaise = data.inflationRate } }
                    }
                }
            }
            Field(label: "RRSP from each pay goes to", hint: p.rrspRate + p.employerRRSPRate == 0
                    ? "Nothing comes off this pay into an RRSP."
                    : p.rrspAccountID == nil
                    ? "Not counted: the forecast leaves out what comes off your pay into a group RRSP."
                    : "Yours (\(pct(p.rrspRate))) and your employer's (\(pct(p.employerRRSPRate))) of each gross pay, on pay day, until your last day.") {
                Picker("RRSP goes to", selection: Binding(get: { p.rrspAccountID }, set: { id in store.data.updateJob(index) { $0.rrspAccountID = id } })) {
                    Text("Not counted").tag(UUID?.none)
                    ForEach(data.accounts.filter { $0.registration == .rrsp || $0.kind == .investment }) { Text($0.name).tag(Optional($0.id)) }
                }
                .menuField(width: 200)
            }
        }
        // Keyed by the job (its deposit item, and how many jobs there are: removing one moves the next into its
        // place), so a raise half-entered for one job isn't recorded against another.
        RaisesControl(index: index).id("\(p.ruleID?.uuidString ?? p.employer)|\(store.data.jobs.count)")
    }

    /// The job's last day is its deposit item's end date.
    func setEnd(_ p: PayrollProfile, _ d: Day?) {
        guard let id = p.ruleID, let i = store.data.rules.firstIndex(where: { $0.id == id }) else { return }
        store.data.rules[i].schedule.end = d.map { .on($0) } ?? .never
    }

    func pct(_ r: Double) -> String { (r * 100).formatted(.number.precision(.fractionLength(0...2))) + "%" }
}

/// Raises you know of: the gross a pay from the day each takes effect, until a statement from then on takes over.
struct RaisesControl: View {
    @Environment(Store.self) private var store
    /// Where the job is in `AppData.jobs`.
    var index: Int
    private let addingState = State<Bool>(initialValue: false)
    private let dayState = State<Day>(initialValue: Day(2000, 1, 1))
    private let grossState = State<Cents>(initialValue: 0)
    private var adding: Bool { get { addingState.wrappedValue } nonmutating set { addingState.wrappedValue = newValue } }
    private var day: Day { get { dayState.wrappedValue } nonmutating set { dayState.wrappedValue = newValue } }
    private var gross: Cents { get { grossState.wrappedValue } nonmutating set { grossState.wrappedValue = newValue } }

    var body: some View {
        let jobs = store.data.jobs
        if jobs.indices.contains(index) {
            let p = jobs[index]
            let raises = p.raises
            let known = p.salaryKnownOn
            Field(label: "Raises you know of", hint: known == nil
                    ? (p.statements.isEmpty ? "Set the gross a pay first: a raise is on top of it."
                       : "A statement with regular pay sets the salary first: a raise is on top of it.")
                    : raises.isEmpty && !adding
                    ? "A raise coming, or one that started after your newest statement: record it from the day it takes effect."
                    : "Pays from each day on get its gross. A statement from that day on takes over from it.") {
                VStack(alignment: .leading, spacing: 8) {
                    if let replaced = p.replacedRaise, !adding { replacedNotice(p, replaced) }
                    ForEach(raises, id: \.from) { r in
                        HStack(spacing: 12) {
                            Text(r.from.medium).font(Typo.body).frame(width: 110, alignment: .leading)
                            Text(Money.format(r.gross) + " a pay").font(Typo.body).monospacedDigit()
                            Text(change(r.gross, before: p.gross(on: r.from.adding(days: -1)))).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                            Button { store.data.updateJob(index) { $0.removeRaise(from: r.from) } } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.mute)
                            }
                            .buttonStyle(.plain).help("Remove this raise")
                        }
                    }
                    if known != nil {
                        if adding { form(p) } else {
                            LinkButton(title: "Record a raise", systemImage: "plus") { start(p) }
                        }
                    }
                }
            }
        }
    }

    /// The newest statement took over from a raise you'd recorded, at another pay: say so, so the forecast going back
    /// isn't a surprise, and offer to record it again or let the statement stand.
    @ViewBuilder func replacedNotice(_ p: PayrollProfile, _ r: (raise: SalaryStep, statement: PayStatement)) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your \(r.statement.payDate.medium) statement shows \(Money.format(r.statement.regularGross)) a pay, not the \(Money.format(r.raise.gross)) raise you recorded from \(r.raise.from.medium). Coming pays follow the statement. If the raise is still coming, record it again.")
                .font(Typo.secondary).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                LinkButton(title: "Record it again") { start(p, gross: r.raise.gross) }
                LinkButton(title: "Forget it") { store.data.updateJob(index) { $0.forgetReplacedRaise() } }
            }
        }
        .padding(10)
        .frame(maxWidth: 560, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.hover))
    }

    @ViewBuilder func form(_ p: PayrollProfile) -> some View {
        let earliest = (p.salaryKnownOn ?? store.today).adding(days: 1)
        let before = p.gross(on: day.adding(days: -1))
        HStack(spacing: 8) {
            Text("From").font(Typo.secondary).foregroundStyle(Palette.mute)
            DayPicker(title: "Takes effect", day: Binding(get: { day }, set: { day = max($0, earliest) }))
            CentsField(title: "Gross a pay", cents: grossState.projectedValue).frame(width: 110)
            Text("a pay, or").font(Typo.secondary).foregroundStyle(Palette.mute)
            PercentField(value: Binding(get: { before > 0 && gross > 0 ? Double(gross) / Double(before) - 1 : 0 },
                                        // `exactly`, as the gross field reads it: a percentage too large for an amount is
                                        // left out instead of stopping the app.
                                        set: { if let c = Cents(exactly: (Double(before) * (1 + $0)).rounded()) { gross = max(c, 0) } }), blankWhenZero: true)
                .frame(width: 80)
            Text("more").font(Typo.secondary).foregroundStyle(Palette.mute)
            let clash = p.oneTimePayClash(from: day, gross: gross)
            let tooMuch = gross > PayrollProfile.largestRaisedGross
            if tooMuch {
                Text("More than \(Money.format(PayrollProfile.largestRaisedGross, decimals: false)) a pay isn't forecast.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
            } else if let clash {
                Text("Your \(clash.payDate.medium) statement's bonus pay is this much: record it from the day after.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            Button("Record") {
                var recorded = false
                store.data.updateJob(index) { recorded = $0.recordRaise(from: day, gross: gross) }
                // Refused (nothing to raise from, or a day a statement covers by now): the entry stays to put right.
                if recorded { adding = false }
            }
            .buttonStyle(.borderedProminent)
            .disabled(gross <= 0 || day < earliest || clash != nil || tooMuch)
            Button("Cancel") { adding = false }
        }
    }

    /// Starts on the first of next month (or the day after the newest statement, if that's later), at the gross then.
    func start(_ p: PayrollProfile, gross raised: Cents? = nil) {
        let t = store.today
        let earliest = (p.salaryKnownOn ?? t).adding(days: 1)
        day = max(Day(t.year, t.month, 1).adding(months: 1), earliest)
        gross = raised ?? p.gross(on: day)
        adding = true
    }

    func change(_ gross: Cents, before: Cents) -> String {
        guard before > 0 else { return "" }
        let r = Double(gross) / Double(before) - 1
        return (r >= 0 ? "+" : "−") + (abs(r) * 100).formatted(.number.precision(.fractionLength(0...1))) + "%"
    }
}

struct PeriodsPicker: View {
    @Binding var periods: Int
    var body: some View {
        Picker("Pays a year", selection: $periods) {
            Text("12: monthly").tag(12)
            Text("24: twice a month").tag(24)
            Text("26: every two weeks").tag(26)
            Text("52: weekly").tag(52)
        }
        .menuField(width: 200)
    }
}

/// A job set up by hand: who, which deposit item, and the gross. Pay statements can come later.
struct AddJobForm: View {
    @Environment(Store.self) private var store
    /// Called with where the new job is in `AppData.jobs`, or nil when cancelled.
    var onDone: (Int?) -> Void
    private let nameState = State<String>(initialValue: "")
    private let ruleState = State<UUID?>(initialValue: nil)
    private let grossState = State<Cents>(initialValue: 0)
    private let periodsState = State<Int>(initialValue: 24)

    var body: some View {
        let data = store.data
        let choices = data.rules.filter { $0.direction == .income && !data.jobRuleIDs.contains($0.id) }
        let chosen = ruleState.wrappedValue.flatMap(data.rule)
        PageSection(title: "Add a job", subtitle: "Its pays are worked out from the gross: income tax, CPP and EI the way payroll does them, and raises each year. Pay statements, if you add them later, take over.") {
            VStack(alignment: .leading, spacing: 18) {
                FieldGrid(columns: 2) {
                    Field(label: "Deposited by", hint: choices.isEmpty
                          ? "Add the pay as a scheduled income item first, with its pay days and its first and last dates."
                          : "The scheduled income item it comes in by: its dates are the pay days, its end date your last day.") {
                        Picker("Deposited by", selection: Binding(get: { ruleState.wrappedValue }, set: { id in
                            ruleState.wrappedValue = id
                            if let r = id.flatMap(data.rule) {
                                if nameState.wrappedValue.isEmpty { nameState.wrappedValue = r.name }
                                periodsState.wrappedValue = r.schedule.recurrence.perYear ?? 24
                                if grossState.wrappedValue == 0 { grossState.wrappedValue = r.amount.typical }
                            }
                        })) {
                            Text("Choose…").tag(UUID?.none)
                            ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .menuField(width: 240)
                    }
                    Field(label: "Employer") {
                        Input(placeholder: "Who pays you", text: nameState.projectedValue)
                    }
                    Field(label: "Gross a pay", hint: chosen.map { "Before tax, in today's dollars. Its deposit item has \(Money.format($0.amount.typical)): that's after deductions, so gross is a little more." }
                          ?? "Before tax, in today's dollars.") {
                        CentsField(title: "Gross a pay", cents: grossState.projectedValue)
                    }
                    Field(label: "Pays a year") {
                        PeriodsPicker(periods: periodsState.projectedValue)
                    }
                }
                Text("Raises start at inflation (\(PercentField.render(data.inflationRate))% a year); change them once it's added.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
                HStack(spacing: 10) {
                    Button("Add Job") { add() }
                        .buttonStyle(.borderedProminent)
                        .disabled(chosen == nil || grossState.wrappedValue <= 0 || nameState.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel") { onDone(nil) }
                }
            }
        }
    }

    func add() {
        guard let id = ruleState.wrappedValue else { return }
        var p = PayrollProfile(employer: nameState.wrappedValue.trimmingCharacters(in: .whitespaces), ruleID: id,
                               periodsPerYear: periodsState.wrappedValue,
                               salary: [SalaryStep(from: store.today, gross: grossState.wrappedValue)])
        p.yearlyRaise = store.data.inflationRate
        let i = store.data.addJob(p)
        store.notify("Added \(p.employer): its pays are worked out from now on.")
        onDone(i)
    }
}
