import SwiftUI
import Charts
import FinanceCore

// The Retirement screen for an automatic plan. One answer at the top (does the money last, counting every account),
// one timeline where every income and expense is a bar whose ends you drag, what you want to live on as one figure in
// phases, and three rules for how money moves. Every change is something you're trying until you keep it.

private enum PlanColor {
    /// What goes out, in two shades so neighbouring phases read apart.
    static let spend = dynamicColor(0x3F6E9E, 0x456E9A)
    static let spendAlt = dynamicColor(0x5C89B8, 0x3E5F82)
    static let onSpend = Color.white
    /// On the paler bar for what you spend while you're working.
    static let onWorking = dynamicColor(0x1F3A57, 0xFFFFFF)
    /// What the money rules do, and transfers you scheduled.
    static let rule = dynamicColor(0x6A5FB0, 0x6F65B5)
    static let between = dynamicColor(0x5F6B7A, 0x66727F)
}

struct RetirementPlanScreen: View {
    @Environment(Store.self) private var store
    var plan: RetirementPlan
    private let selectedState = State<String?>(initialValue: nil)
    private var selected: String? { get { selectedState.wrappedValue } nonmutating set { selectedState.wrappedValue = newValue } }
    private let everyYearState = State<Bool>(initialValue: false)
    private var everyYear: Bool { get { everyYearState.wrappedValue } nonmutating set { everyYearState.wrappedValue = newValue } }
    private let pickedAgeState = State<Int?>(initialValue: nil)
    private var pickedAge: Int? { get { pickedAgeState.wrappedValue } nonmutating set { pickedAgeState.wrappedValue = newValue } }
    /// Years the chart covers; 0 is the whole plan.
    private let rangeState = State<Int>(initialValue: 0)
    private var range: Int { get { rangeState.wrappedValue } nonmutating set { rangeState.wrappedValue = newValue } }
    private let reviewingState = State<Bool>(initialValue: false)
    private var reviewing: Bool { get { reviewingState.wrappedValue } nonmutating set { reviewingState.wrappedValue = newValue } }
    private let reviewingIncomeState = State<Bool>(initialValue: false)
    private var reviewingIncome: Bool { get { reviewingIncomeState.wrappedValue } nonmutating set { reviewingIncomeState.wrappedValue = newValue } }

    /// The plan for the sections further down. A change through it is something you're trying, like any other here.
    var planBinding: Binding<RetirementPlan> {
        Binding(get: { store.data.resolvedRetirement ?? plan },
                set: { new in
                    var stored = new
                    stored.retireDate = nil
                    if let old = store.data.retirement?.retireAge { stored.retireAge = old }
                    store.tryRetirement("your plan") { $0.retirement = stored; return [] }
                })
    }

    var body: some View {
        let today = store.today
        let s = store.rateScenario
        let data = store.data
        let p = store.retirementProjection(plan, s)
        let f = data.retirementForecast(plan, today: today, projection: p, scenario: s)
        let other: (RateScenario) -> RetirementForecast = { o in
            o == s ? f : data.retirementForecast(plan, today: today, projection: store.retirementProjection(plan, o), scenario: o)
        }
        let low = other(.conservative), high = other(.optimistic)
        let others = RateScenario.allCases.filter { $0 != s }.map(other)
        let before = store.retirementBefore(s)
        let bars = data.retirementTimeline(plan, today: today, forecast: f, projection: p)
        let jobsEnd = data.jobsEnd(today: today)
        let jobs = data.jobRuleIDs
        let openJobs = bars.filter { b in b.to == nil && b.endAges != nil && (b.ruleID.map(jobs.contains) ?? false) }
        let noEnd = data.openEndedExpenses(plan)
        let noEndIncome = data.openEndedIncome(plan, today: today)
        let scheduled = plan.moves?.scheduled == true
        let now = plan.age(on: today)
        let age = min(max(pickedAge ?? jobsEnd.map { plan.age(on: $0) } ?? now + 1, now), max(plan.lifeExpectancy, now))

        Page {
            VStack(alignment: .leading, spacing: 18) {
                PlanAnswer(forecast: f, others: others)
                PlanHelpers(hasJob: !jobs.isEmpty)
                ProvinceRulesNotice(plan: true)
                if let notes = plan.oneForecastNotes { OneForecastNotice(notes: notes) }
                if !openJobs.isEmpty {
                    NoLastDayNotice(jobs: openJobs, age: max(65, now + 1))
                }
                if scheduled {
                    let everydayID = data.everydayAccount(plan)?.id
                    GapsNotice(plan: plan, gaps: data.planGaps(plan, today: today, projection: p).filter { $0.accountID != everydayID })
                }
                if !noEndIncome.isEmpty { NoEndNotice(rules: noEndIncome, plan: plan, income: true, review: { reviewingIncome = true }) }
                if !noEnd.isEmpty { NoEndNotice(rules: noEnd, plan: plan, review: { reviewing = true }) }
            }

            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: Metrics.sectionGap) {
                    if scheduled {
                        PageSection(title: "Play your plan",
                                    subtitle: "Your accounts as one river over your life, in today's dollars. It runs forward and stops only when money has to move. Answer, and it carries on. Click an age to see it on the right.",
                                    trailing: {
                                        Button("Start Over") { store.tryRetirement("your transfers (started over)") { $0.startPlayOver(); return [] } }
                                            .help("Takes away every transfer the app made and asks each question again from today. Transfers you set up yourself stay.")
                                    }) {
                            PlayPlan(plan: plan, projection: p, scenario: s, pickedAge: pickedAge, pick: { pickedAge = $0 }).padding(.top, 6)
                        }
                    }
                    PageSection(title: range == 0 ? "All your money" : "Net worth, the next \(range) years",
                                subtitle: range == 0 ? "Every account together at each age, in today's dollars, with \(s.label.lowercased()) returns. The band runs from conservative to optimistic. Click an age to see it on the right."
                                    + (before != nil ? " The dashed line is before the change you're trying." : "")
                                    : "Month by month, in today's dollars: your accounts, your home and other assets, and what you owe. The band is net worth from conservative to optimistic.",
                                trailing: {
                                    Picker("Range", selection: rangeState.projectedValue) {
                                        ForEach([5, 10, 20].filter { now + $0 <= plan.lifeExpectancy }, id: \.self) { Text("\($0) years").tag($0) }
                                        Text("Whole plan").tag(0)
                                    }
                                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                                }) {
                        if range == 0 {
                        PlanMoneyChart(forecast: f, low: low, high: high, before: before,
                                       stopAge: jobsEnd.map { plan.age(on: $0) }, picked: age, pick: { pickedAge = $0 })
                            .frame(height: 230).padding(.top, 6)
                        } else {
                            NetWorthSection(plan: plan, years: range).padding(.top, 6)
                        }
                    }
                    PageSection(title: "Your timeline",
                                subtitle: "Every scheduled item that repeats, by its own dates: the same ones as on Scheduled. Drag the end of a bar to move it, or pick a bar to set an exact date. Amounts are a month, in today's dollars.") {
                        PlanTimeline(plan: plan, bars: bars, jobsEnd: jobsEnd, selected: selectedState.projectedValue)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PlanRail(plan: plan, forecast: f, projection: p, age: age, pick: { pickedAge = $0 })
                    .frame(width: 270)
            }

            if !scheduled {
                PageSection(title: "Money rules",
                            subtitle: "Three rules, from today, working or not. They only shape the forecast: the app never moves real money. Your everyday account is \(f.everyday ?? "your chequing account").") {
                    MoneyMoves(plan: plan)
                }
                .id("rules")
            }

            PageSection(title: "What this does, year by year",
                        subtitle: scheduled ? "Nothing here is typed in. It follows from your timeline, in today's dollars." : "Nothing here is typed in. It follows from your timeline and the three rules, in today's dollars.") {
                LinkButton(title: everyYear ? "Show the years something changes" : "Show every year") { everyYear.toggle() }
            } content: {
                PlanYearTable(forecast: f, everyYear: everyYear)
            }

            PageSection(title: "Selling your home",
                        subtitle: "Sell on a date and rent instead (a retirement home, say). It's on your timeline once it's set up.") {
                HomeSaleControls(plan: planBinding, forecast: f)
            }

            PageSection(title: "CPP, OAS and pensions") {
                GovernmentPensions(plan: planBinding, forecast: f)
            }

            PageSection(title: "Your partner") {
                PartnerEditor(plan: planBinding)
            }

            PlanDataChecks(forecast: f)

            PageSection(title: "What this is based on",
                        subtitle: "Everything the forecast uses, where it comes from, and where to change it") {
                RetirementSources(forecast: f, plan: planBinding)
                Text(Disclaimer.estimate).font(Typo.secondary).foregroundStyle(Palette.mute).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            PageSection(title: "Your plan") {
                PlanSettings(plan: planBinding)
            }
        }
        // What you're trying stays in view while you work further down, and coming or going it doesn't move the page.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let trial = store.retirementTrial {
                VStack(spacing: 0) {
                    Hairline()
                    TrialBar(trial: trial, before: before, now: f)
                        .padding(.horizontal, Metrics.pagePadding).padding(.vertical, 10)
                        .frame(maxWidth: Metrics.maxContent).frame(maxWidth: .infinity)
                }
                .background(Palette.bg)
            }
        }
        .sheet(isPresented: reviewingState.projectedValue) {
            NoEndSheet(plan: plan, close: { reviewing = false })
        }
        .sheet(isPresented: reviewingIncomeState.projectedValue) {
            NoEndSheet(plan: plan, income: true, close: { reviewingIncome = false })
        }
        .navigationTitle("Plan")
        .navigationSubtitle(jobsEnd.map { "Your last job ends \($0.adding(days: -1).medium), at \(plan.age(on: $0))" } ?? "")
    }
}

// MARK: - The answer

/// Does the money last? One line, counting every account.
struct PlanAnswer: View {
    @Environment(Store.self) private var store
    var forecast: RetirementForecast
    /// The same plan on the other two sets of returns.
    var others: [RetirementForecast]

    var body: some View {
        @Bindable var store = store
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.line(forecast)).font(Typo.hero).foregroundStyle(forecast.runsOut == nil ? Palette.ink : Palette.warn)
                Text(note).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Picker("Rates", selection: $store.rateScenario) {
                ForEach(RateScenario.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Which returns the forecast uses. Set each account's in Settings.")
        }
    }

    static func line(_ f: RetirementForecast) -> String {
        if let out = f.runsOutAt { return "Your money runs out at \(out)" }
        return "Your money lasts past \(f.plan.lifeExpectancy)"
    }

    /// The same answer in a few words, for before and after.
    static func short(_ f: RetirementForecast) -> String {
        if let out = f.runsOutAt { return "runs out at \(out)" }
        return "lasts past \(f.plan.lifeExpectancy), with \(Money.format(f.leftAtEnd, decimals: false)) left"
    }

    var note: String {
        let f = forecast
        let r = f.scenario.label.lowercased()
        func say(_ o: RetirementForecast) -> String {
            o.runsOutAt.map { "runs out at \($0)" } ?? "\(Money.format(o.leftAtEnd, decimals: false)) left"
        }
        let range = others.map { "With \($0.scenario.label.lowercased()) returns: \(say($0))." }.joined(separator: " ")
        if let out = f.runsOut {
            var text = "In \(out.monthYear), with \(r) returns, every account together can't cover what you spend."
            if let back = f.backAt { text += " There's money again at \(back)." }
            return text + " " + range
        }
        return "With \(r) returns you'd have \(Money.format(f.leftAtEnd, decimals: false)) left at \(f.plan.lifeExpectancy), in today's dollars, counting every account. " + range
    }
}

/// The two helpers: each works out an answer and sets it as a change you're trying.
struct PlanHelpers: View {
    @Environment(Store.self) private var store
    var hasJob: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button("Find the Most I Can Spend") { store.findMostICanSpend() }
                    .help("Adds an Extra spending item, from the day your jobs end, as large as it can be with the money still lasting")
                if hasJob {
                    Button("Find the Earliest My Jobs Can End") { store.findEarliestStop() }
                        .help("Ends every job as early as it can with the money still lasting")
                }
                if store.retirementHelper != nil {
                    ProgressView().controlSize(.small)
                    Text("Working it out…").font(Typo.secondary).foregroundStyle(Palette.mute)
                }
            }
            .disabled(store.retirementHelper != nil)
            if let note = store.retirementHelperNote {
                Text(note).font(Typo.secondary).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 760, alignment: .leading)
            }
        }
    }
}

/// Shown while there's a change you haven't kept: before and after, and the two ways out.
struct TrialBar: View {
    @Environment(Store.self) private var store
    var trial: Store.RetirementTrial
    var before: RetirementForecast?
    var now: RetirementForecast

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(trial.changes.count == 1 ? "You're trying a change" : "You're trying \(trial.changes.count) changes")
                    .font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                // Line limits, not a fixed size: this sits outside the page's scrolling, where a text that may grow as
                // tall as it likes when squeezed would set the window's smallest height.
                Text(summary).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(3)
                if !trial.moved.isEmpty {
                    Text("Moved along with it: \(trial.moved.joined(separator: ", ")).")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).lineLimit(2)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            Button("Put It Back") { store.undoRetirementTrial(); store.retirementHelperNote = nil }.fixedSize()
            Button("Keep It") { store.keepRetirementTrial(); store.retirementHelperNote = nil }
                .buttonStyle(.borderedProminent).fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accSoft))
    }

    var summary: String {
        let what = trial.changes.joined(separator: ", ")
        let after = "Now your money \(PlanAnswer.short(now))."
        guard let before else { return "You changed \(what). \(after)" }
        return "You changed \(what). Before, your money \(PlanAnswer.short(before).replacingOccurrences(of: "lasts", with: "lasted").replacingOccurrences(of: "runs out", with: "ran out")). \(after)"
    }
}

/// Pay that never ends makes any plan last. Says so once, with a way to end it at the age the plan takes over.
struct NoLastDayNotice: View {
    @Environment(Store.self) private var store
    var jobs: [TimelineBar]
    var age: Int

    var body: some View {
        let names = ListFormatter.localizedString(byJoining: jobs.map(\.name))
        let one = jobs.count == 1
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill").foregroundStyle(Palette.acc)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(names) \(one ? "has" : "have") no end date, so this counts that pay for life. Drag the end of \(one ? "its bar" : "each bar") on the timeline to when it stops, or end \(one ? "it" : "them") at \(age) here and adjust from there.")
                    .font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                Button(one ? "End It at \(age)" : "End Them at \(age)") {
                    let today = store.today
                    store.tryRetirement("when your jobs end") { d in
                        jobs.flatMap { d.moveTimeline($0.kind, .end, toAge: age, today: today) }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.side))
    }
}

/// Once, after a plan with withdrawals you scheduled became an automatic one.
struct SwitchedNotice: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill").foregroundStyle(Palette.acc)
            VStack(alignment: .leading, spacing: 6) {
                Text("Your plan now moves money by itself").font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                Text("The withdrawals you'd scheduled aren't used any more (they're still in your data file). From the day you stop working, what you live on is one figure, started at what your scheduled expenses with no end date come to now, and money moves between accounts by the three rules below. Check the figure and the rules.")
                    .font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                Button("OK") {
                    var d = store.data
                    d.retirement?.switchedToAutomatic = nil
                    store.data = d
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.side))
    }
}

// MARK: - All your money

struct PlanMoneyChart: View {
    var forecast: RetirementForecast
    var low: RetirementForecast
    var high: RetirementForecast
    var before: RetirementForecast?
    /// The age your last job ends, to mark.
    var stopAge: Int? = nil
    /// The age picked for the side panel, and picking another.
    var picked: Int? = nil
    var pick: ((Int) -> Void)? = nil
    private let hoverState = State<Int?>(initialValue: nil)
    private var hover: Int? { get { hoverState.wrappedValue } nonmutating set { hoverState.wrappedValue = newValue } }

    var body: some View {
        let years = forecast.years
        let plan = forecast.plan
        let lows = Dictionary(low.years.map { ($0.age, $0.money) }, uniquingKeysWith: { a, _ in a })
        let highs = Dictionary(high.years.map { ($0.age, $0.money) }, uniquingKeysWith: { a, _ in a })
        let hovered = hover.flatMap { h in years.first { $0.age == h } }
        let out = forecast.runsOutAt
        let stop = stopAge ?? (plan.oneForecast == true ? nil : forecast.takeover.map { plan.age(on: $0) })
        let saleAge = forecast.homeSale.map { plan.age(on: $0.date) }
        // The band doesn't dig below what the line itself shows: a worse case that's run out is said in words above.
        let floor = min(0, years.map(\.money).min() ?? 0, before?.years.map(\.money).min() ?? 0)
        let top = max(highs.values.max() ?? 0, years.map(\.money).max() ?? 0, before?.years.map(\.money).max() ?? 0, 100_000)
        // Markers a few years apart would write over each other: the earlier one's label goes to the left of its line.
        let marks: [(age: Int, label: String, color: Color)] = [
            stop.flatMap { $0 > (years.first?.age ?? 0) ? ($0, plan.oneForecast == true ? "Jobs end" : "Stop work", Palette.mute) : nil },
            saleAge.map { ($0, "Home sold", Palette.mute) },
            out.map { ($0, "Runs out", Palette.warn) },
        ].compactMap { $0 }.sorted { $0.age < $1.age }
        Chart {
            ForEach(years) { y in
                AreaMark(x: .value("Age", y.age), yStart: .value("Low", Double(max(lows[y.age] ?? 0, floor)) / 100),
                         yEnd: .value("High", Double(max(highs[y.age] ?? 0, floor)) / 100), series: .value("Part", "Range"))
                    .foregroundStyle(Palette.acc.opacity(0.12))
            }
            if let before {
                ForEach(before.years) { y in
                    LineMark(x: .value("Age", y.age), y: .value("Before", Double(y.money) / 100), series: .value("Line", "Before"))
                        .foregroundStyle(Palette.mute)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 4]))
                }
            }
            ForEach(years) { y in
                LineMark(x: .value("Age", y.age), y: .value("All your money", Double(y.money) / 100), series: .value("Line", "Now"))
                    .foregroundStyle(Palette.acc)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            ForEach(Array(marks.enumerated()), id: \.offset) { i, m in
                marker(m.age, m.label, m.color, before: i + 1 < marks.count && marks[i + 1].age - m.age < 8)
            }
            ForEach(years.filter { [stop, forecast.peak?.age, years.last?.age].contains($0.age) && hover == nil }) { y in
                PointMark(x: .value("Age", y.age), y: .value("All your money", Double(y.money) / 100))
                    .foregroundStyle(Palette.acc).symbolSize(30)
                    .annotation(position: y.age == years.last?.age ? .topLeading : .top, spacing: 4) {
                        Text(Money.compact(y.money)).font(Typo.label).foregroundStyle(Palette.ink)
                    }
            }
            if let h = hovered {
                RuleMark(x: .value("Hover", h.age)).foregroundStyle(Palette.line)
                PointMark(x: .value("Age", h.age), y: .value("All your money", Double(h.money) / 100)).foregroundStyle(Palette.acc).symbolSize(40)
                    .annotation(position: .top, spacing: 6, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        tooltip(h, lows[h.age] ?? 0, highs[h.age] ?? 0)
                    }
            }
        }
        .chartXScale(domain: (years.first?.age ?? 30)...(years.last?.age ?? 90))
        .chartYScale(domain: (Double(floor) * 1.15 / 100)...(Double(top) * 1.08 / 100))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.line)
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(Money.compact(Int(d * 100))).font(Typo.micro).foregroundStyle(Palette.faint) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: 5)) { v in
                AxisValueLabel { if let a = v.as(Int.self) { Text("\(a)").font(Typo.micro).foregroundStyle(Palette.faint) } }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            guard let frame = proxy.plotFrame else { return }
                            hover = proxy.value(atX: loc.x - geo[frame].origin.x, as: Double.self).map { Int($0.rounded()) }
                        case .ended: hover = nil
                        }
                    }
                    .onTapGesture { if let h = hover, years.contains(where: { $0.age == h }) { pick?(h) } }
            }
        }
        .accessibilityLabel(forecast.runsOutAt.map { "All your money by age; it runs out at \($0)" }
                            ?? "All your money by age; \(Money.format(forecast.leftAtEnd, decimals: false)) left at \(plan.lifeExpectancy)")
    }

    func tooltip(_ h: RetirementYear, _ low: Cents, _ high: Cents) -> some View {
        let was = before?.years.first { $0.age == h.age }?.money
        return VStack(alignment: .leading, spacing: 3) {
            Text("At \(h.age) · \(String(h.year))").font(Typo.label).foregroundStyle(Palette.mute)
            Text(Money.format(h.money, decimals: false)).font(Typo.bodySemibold).monospacedDigit().foregroundStyle(Palette.ink)
            if let was { Text("Before: \(Money.format(was, decimals: false))").font(Typo.micro).foregroundStyle(Palette.mute) }
            Text("\(Money.compact(low)) to \(Money.compact(high)) across returns").font(Typo.micro).foregroundStyle(Palette.faint)
            Text("You spend \(Money.format(h.spending, decimals: false)) that year").font(Typo.micro).foregroundStyle(Palette.mute)
            if h.savings > 0 { Text("\(Money.format(h.savings, decimals: false)) of it from savings").font(Typo.micro).foregroundStyle(Palette.mute) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.bg).shadow(color: .black.opacity(0.15), radius: 6, y: 2))
    }

    @ChartContentBuilder func marker(_ age: Int, _ label: String, _ color: Color, before: Bool) -> some ChartContent {
        RuleMark(x: .value(label, age))
            .foregroundStyle(color.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .annotation(position: .top, alignment: before ? .trailing : .leading, spacing: 2) {
                Text(label).font(Typo.micro).foregroundStyle(color).padding(.horizontal, 3)
            }
    }
}

// MARK: - The timeline

/// Every income and expense as a bar across your ages. The ends that are yours to move have a grip; dragging one snaps
/// to whole ages and is applied when you let go.
struct PlanTimeline: View {
    @Environment(Store.self) private var store
    var plan: RetirementPlan
    var bars: [TimelineBar]
    /// The day after your last job ends, drawn down every row.
    var jobsEnd: Day?
    @Binding var selected: String?
    private let dragState = State<DragState?>(initialValue: nil)
    private var drag: DragState? { get { dragState.wrappedValue } nonmutating set { dragState.wrappedValue = newValue } }

    struct DragState: Equatable { var id: String; var edge: TimelineBar.Edge; var age: Int }
    struct Row: Identifiable { var id: String; var bars: [TimelineBar] }

    static let labelWidth: CGFloat = 200
    static let rowHeight: CGFloat = 36

    var ageMin: Double { plan.exactAge(on: store.today) }
    var lastAge: Int { max(plan.lifeExpectancy, plan.age(on: store.today) + 1) }
    var ageMax: Double { Double(lastAge + 1) }

    var body: some View {
        let groups: [(TimelineBar.Group, String, String?)] = [
            (.comingIn, "Coming in", nil), (.goingOut, "Going out", nil),
            (.between, "Between your accounts", "Transfers you've scheduled: drag them like the rest"),
            (.rules, "Moved by your money rules", "Worked out by the app, so these can't be dragged")]
        VStack(alignment: .leading, spacing: 0) {
            axis
            ForEach(groups, id: \.0) { g in
                let list = rows(bars.filter { $0.section == g.0 })
                if !list.isEmpty {
                    GroupLabel(text: g.1, trailing: g.2).padding(.top, 14).padding(.bottom, 4)
                    ForEach(list) { r in
                        row(r)
                        // The editor opens right under the row you picked.
                        if let bar = r.bars.first(where: { $0.id == selected }) {
                            BarEditor(plan: plan, bar: bar, close: { selected = nil }).padding(.vertical, 8)
                        }
                    }
                }
            }
        }
    }

    func rows(_ bars: [TimelineBar]) -> [Row] {
        var out: [Row] = []
        for b in bars {
            if let i = out.firstIndex(where: { $0.id == b.row }) { out[i].bars.append(b) } else { out.append(Row(id: b.row, bars: [b])) }
        }
        return out
    }

    func x(_ age: Double, _ w: CGFloat) -> CGFloat {
        CGFloat((min(max(age, ageMin), ageMax) - ageMin) / max(ageMax - ageMin, 1)) * w
    }

    /// Where a bar runs, by age, with a drag in progress applied.
    func span(_ bar: TimelineBar) -> (from: Double, to: Double) {
        var a = max(plan.exactAge(on: bar.from), ageMin)
        var b = bar.to.map { plan.exactAge(on: $0.adding(days: 1)) } ?? ageMax
        if let d = drag, d.id == bar.id {
            if d.edge == .start { a = Double(d.age); if bar.isPoint { b = a } } else { b = Double(d.age) }
        }
        return (a, min(max(b, a), ageMax))
    }

    var axis: some View {
        HStack(spacing: 12) {
            Text("Age").font(Typo.label).foregroundStyle(Palette.faint).frame(width: Self.labelWidth, alignment: .trailing)
            GeometryReader { geo in
                let w = geo.size.width
                let first = Int(ageMin.rounded(.up))
                ZStack(alignment: .topLeading) {
                    ForEach(Array(stride(from: (first + 4) / 5 * 5, through: lastAge, by: 5)).filter { x(Double($0), w) > 40 }, id: \.self) { a in
                        Text("\(a)").font(Typo.micro).foregroundStyle(Palette.faint).monospacedDigit()
                            .fixedSize().position(x: x(Double(a), w), y: 8)
                    }
                    Text("now").font(Typo.micro).foregroundStyle(Palette.faint).fixedSize().position(x: 10, y: 8)
                }
            }
            .frame(height: 16)
        }
    }

    func row(_ row: Row) -> some View {
        let head = row.bars[0]
        let many = row.id == "living"
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(many ? "What you live on" : head.name).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                if !many {
                    HStack(spacing: 5) {
                        Text(row.bars.count > 1 ? "at times" : when(head)).font(Typo.micro).monospacedDigit()
                            .foregroundStyle(drag?.id == head.id ? Palette.acc : Palette.mute).lineLimit(1)
                        if head.noEnd { Text("no end date").font(Typo.micro).foregroundStyle(Palette.warn).lineLimit(1).fixedSize() }
                    }
                }
            }
            .frame(width: Self.labelWidth, alignment: .leading)
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 5).fill(Palette.hover).frame(width: w, height: 22).offset(y: (Self.rowHeight - 22) / 2)
                    // The day your last job ends, down every row.
                    if let jobsEnd {
                        Rectangle().fill(Palette.mute.opacity(0.5)).frame(width: 1, height: Self.rowHeight)
                            .offset(x: x(plan.exactAge(on: jobsEnd), w))
                    }
                    ForEach(Array(row.bars.enumerated()), id: \.element.id) { i, bar in
                        barView(bar, shade: i, width: w)
                    }
                }
                .coordinateSpace(name: "track")
            }
            .frame(height: Self.rowHeight)
        }
        .padding(.vertical, 1)
    }

    /// "62 to 75", "from 65", "to 60", following a drag as it goes.
    func when(_ bar: TimelineBar) -> String {
        let s = span(bar)
        let started = s.from <= ageMin + 0.01
        let from = Int((s.from + 0.001).rounded(.down)), to = Int((s.to + 0.001).rounded(.down))
        let open = s.to >= ageMax - 0.01
        // Dates first, your age beside them. While you drag, the age you're dragging to.
        if drag?.id != bar.id, plan.oneForecast == true {
            if bar.isPoint { return "\(bar.from.medium) · \(from)" }
            let end = bar.to.map { "\($0.monthYear) · \(plan.age(on: $0))" }
            if started { return end.map { "to \($0)" } ?? "for life" }
            let start = "\(bar.from.monthYear) · \(from)"
            return end.map { "\(bar.from.monthYear) to \($0)" } ?? "from \(start)"
        }
        if bar.isPoint { return "at \(from)" }
        if started && open { return "for life" }
        if started { return "to \(to)" }
        if open { return "from \(from)" }
        return "\(from) to \(to)"
    }

    func color(_ bar: TimelineBar, shade: Int) -> Color {
        if bar.income { return Palette.acc }
        if bar.section == .rules { return PlanColor.rule }
        if bar.section == .between { return PlanColor.between }
        if bar.kind == .workingSpending { return PlanColor.spendAlt.opacity(0.55) }
        return shade % 2 == 0 ? PlanColor.spend : PlanColor.spendAlt
    }

    @ViewBuilder
    func barView(_ bar: TimelineBar, shade: Int, width w: CGFloat) -> some View {
        let s = span(bar)
        let x0 = x(s.from, w), x1 = x(s.to, w)
        let h: CGFloat = 22
        let fill = color(bar, shade: shade)
        let fixed = bar.startAges == nil && bar.endAges == nil
        if bar.isPoint {
            Image(systemName: "house.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.acc)
                .frame(width: 26, height: Self.rowHeight)
                .background(Circle().fill(Palette.accSoft).frame(width: 24, height: 24))
                .overlay(Circle().strokeBorder(selected == bar.id ? Palette.ink : .clear, lineWidth: 1.5).frame(width: 24, height: 24))
                .contentShape(Rectangle())
                .offset(x: x0 - 13)
                .onTapGesture { selected = bar.id }
                .gesture(bar.startAges == nil ? nil : dragging(bar, .start, w))
                .help("\(bar.name): \(Money.format(bar.monthly, decimals: false)). Drag to move it.")
                .accessibilityLabel("\(bar.name) at \(Int(s.from))")
        } else {
            let wide = max(x1 - x0, 3)
            RoundedRectangle(cornerRadius: 5).fill(fill.opacity(fixed && bar.kind != .workingSpending ? 0.75 : 1))
                .frame(width: wide, height: h)
                .overlay(alignment: .leading) {
                    if wide > 64 {
                        // A bar that can't be dragged says why.
                        Text(Money.format(bar.monthly, decimals: false) + (fixed && wide > 230 ? (bar.note.map { " · " + Self.reason($0) } ?? "") : ""))
                            .font(Typo.label).monospacedDigit()
                            .foregroundStyle(bar.income ? Palette.onAcc : bar.kind == .workingSpending ? PlanColor.onWorking : PlanColor.onSpend)
                            .padding(.leading, bar.startAges == nil ? 7 : 12).lineLimit(1)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected == bar.id ? Palette.ink : .clear, lineWidth: 1.5))
                .overlay(alignment: .trailing) {
                    if bar.noEnd && wide > 150 {
                        Text("no end date").font(Typo.micro).foregroundStyle(PlanColor.onSpend)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .overlay(Capsule().strokeBorder(PlanColor.onSpend.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                            .padding(.trailing, 6)
                    }
                }
                .contentShape(Rectangle())
                .offset(x: x0, y: (Self.rowHeight - h) / 2)
                .onTapGesture { selected = bar.id }
                .help("\(bar.name): \(Money.format(bar.monthly, decimals: false)) a month" + (bar.note.map { ". \($0)" } ?? ""))
                .accessibilityLabel("\(bar.name), \(when(bar)), \(Money.format(bar.monthly, decimals: false)) a month")
            if bar.startAges != nil { grip(bar, .start, at: x0, width: w) }
            if bar.endAges != nil { grip(bar, .end, at: x1, width: w) }
        }
    }

    /// The first few words of why a bar's fixed, to fit on it.
    static func reason(_ note: String) -> String {
        let first = note.split(separator: ":").first.map(String.init) ?? note
        return first.count > 44 ? String(first.prefix(42)) + "…" : first
    }

    /// The handle on an end you can move.
    func grip(_ bar: TimelineBar, _ edge: TimelineBar.Edge, at pos: CGFloat, width w: CGFloat) -> some View {
        let active = drag?.id == bar.id && drag?.edge == edge
        return Rectangle().fill(.clear)
            .frame(width: 16, height: Self.rowHeight)
            .overlay {
                Capsule().fill(bar.income ? Palette.onAcc : PlanColor.onSpend)
                    .frame(width: 3, height: 12).opacity(active ? 1 : 0.8)
                    .offset(x: edge == .start ? 2 : -2)
            }
            .overlay(alignment: .top) {
                if active, let d = drag {
                    Text(d.age > lastAge ? "no end" : "\(d.age)").font(Typo.label).monospacedDigit().foregroundStyle(Palette.onAcc)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Palette.acc)).fixedSize().offset(y: -13)
                }
            }
            .contentShape(Rectangle())
            .offset(x: pos - 8)
            .gesture(dragging(bar, edge, w))
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .help(edge == .start ? "Drag to change when \(bar.name) starts" : "Drag to change when \(bar.name) ends")
            .accessibilityHidden(true)
    }

    func dragging(_ bar: TimelineBar, _ edge: TimelineBar.Edge, _ w: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("track"))
            .onChanged { v in
                guard let range = edge == .start ? bar.startAges : bar.endAges, w > 0 else { return }
                let raw = ageMin + Double(v.location.x / w) * (ageMax - ageMin)
                let age = min(max(Int(raw.rounded()), range.lowerBound), range.upperBound)
                if drag?.age != age || drag?.id != bar.id { drag = DragState(id: bar.id, edge: edge, age: age) }
                if selected != bar.id { selected = bar.id }
            }
            .onEnded { _ in
                if let d = drag, d.id == bar.id { PlanTimeline.move(bar, d.edge, to: d.age, store: store) }
                drag = nil
            }
    }

    /// Applies a move as a change you're trying.
    @MainActor static func move(_ bar: TimelineBar, _ edge: TimelineBar.Edge, to age: Int, store: Store) {
        let today = store.today
        let what: String
        switch bar.kind {
        case .homeSale: what = "when the home's sold"
        case _ where bar.isMainJob && edge == .end: what = "when you stop work"
        default: what = edge == .start ? "when \(bar.name) starts" : "when \(bar.name) ends"
        }
        store.tryRetirement(what) { $0.moveTimeline(bar.kind, edge, toAge: age, today: today) }
    }
}

/// The bar you've picked: its dates with steppers, and where to change the rest.
struct BarEditor: View {
    @Environment(Store.self) private var store
    var plan: RetirementPlan
    var bar: TimelineBar
    var close: () -> Void

    var lastAge: Int { max(plan.lifeExpectancy, plan.age(on: store.today) + 1) }

    var body: some View {
        let rule = bar.ruleID.flatMap { store.data.rule($0) }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(bar.name).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                Text(amount).font(Typo.body).monospacedDigit().foregroundStyle(Palette.mute)
                Spacer()
                if let rule {
                    let isJob = store.data.job(forRule: rule.id) != nil
                    LinkButton(title: isJob ? "Open in Pay" : "Open in Scheduled") { store.open(isJob ? .pay : .recurring, rule: rule.id) }
                }
                if bar.kind == .mortgage { LinkButton(title: "Open Mortgage") { store.open(.mortgage) } }
                Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Palette.mute).help("Close")
            }
            HStack(alignment: .center, spacing: 22) {
                if let range = bar.startAges {
                    stepper(bar.isPoint ? "At" : "Starts at", plan.age(on: bar.from), range, .start)
                    if let rule, !bar.isPoint {
                        DayPicker(title: "Starts", day: Binding(get: { rule.schedule.start }, set: { d in
                            store.tryRetirement("when \(bar.name) starts") { $0.moveRule(rule.id, start: d) }
                        }))
                    }
                } else if !bar.isPoint {
                    Text(bar.from <= store.today ? "Already started" : "Starts \(bar.from.medium)").font(Typo.secondary).foregroundStyle(Palette.mute)
                }
                if let range = bar.endAges {
                    stepper(bar.isMainJob ? "Stop work at" : "Ends at", bar.to.map { plan.endAge(of: $0) } ?? lastAge + 1, range, .end)
                    if let rule, case .on(let end) = rule.schedule.end {
                        DayPicker(title: "Last day", day: Binding(get: { end }, set: { d in
                            store.tryRetirement(bar.isMainJob ? "when you stop work" : "when \(bar.name) ends") { $0.moveRule(rule.id, end: .some(d)) }
                        }))
                    }
                } else if let to = bar.to, !bar.isPoint {
                    Text("Ends \(to.medium)").font(Typo.secondary).foregroundStyle(Palette.mute)
                }
                Spacer(minLength: 0)
            }
            if let rule, rule.direction == .expense, plan.oneForecast == true { endChoices(rule) }
            if let note { Text(note).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.side))
        .padding(.top, 8)
    }

    /// How an expense ends: on its own date, for life, or with the home.
    @ViewBuilder func endChoices(_ rule: RecurringRule) -> some View {
        let tied = plan.homeSale?.stops.contains(rule.id) ?? false
        HStack(spacing: 10) {
            if tied {
                Text("Ends when the home is sold, unless its own end date comes first.").font(Typo.secondary).foregroundStyle(Palette.mute)
                Button("Don't End It with the Home") {
                    store.tryRetirement("when \(bar.name) ends") { d in d.retirement?.homeSale?.stops.removeAll { $0 == rule.id }; return [] }
                }
            } else {
                if bar.noEnd {
                    Text("No end date: this runs for life.").font(Typo.secondary).foregroundStyle(Palette.warn)
                }
                if plan.homeSale != nil {
                    Button("End It When the Home Is Sold") {
                        store.tryRetirement("when \(bar.name) ends") { d in d.retirement?.homeSale?.stops.append(rule.id); return [] }
                    }
                }
                if rule.schedule.end != .never {
                    Button("Keep It for Life") {
                        store.tryRetirement("when \(bar.name) ends") { $0.moveRule(rule.id, end: .some(nil)) }
                    }
                }
            }
        }
        .controlSize(.small)
    }

    var amount: String {
        if bar.isPoint { return "\(Money.format(bar.monthly, decimals: false)) in today's dollars" }
        return "\(Money.format(bar.monthly, decimals: false)) a month" + (bar.to == nil ? ", for life" : "")
    }

    var note: String? {
        switch bar.kind {
        case .cpp: return "0.6% less for each month before 65, 0.7% more for each month after. " + (bar.note ?? "")
        case .oas: return "0.6% more for each month after 65, and 10% more from 75."
        case .pension: return "Change the amount under Your plan, further down."
        case .partner: return "Set under Your partner, further down."
        case .phase: return "Change the amount, or add and remove phases, under What you want to live on."
        case .homeSale: return (bar.note.map { $0 + ". " } ?? "") + "The rest is under Selling your home."
        case .workingSpending: return (bar.note.map { $0 + ". " } ?? "") + "They carry on until you stop working; change them in Scheduled."
        case .rent: return "Set under Selling your home."
        case .rule, .mortgage, .ruleMove: return bar.note
        }
    }

    func stepper(_ label: String, _ value: Int, _ range: ClosedRange<Int>, _ edge: TimelineBar.Edge) -> some View {
        HStack(spacing: 8) {
            Text(label).font(Typo.secondary).foregroundStyle(Palette.mute)
            Stepper(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) },
                                   set: { PlanTimeline.move(bar, edge, to: $0, store: store) }), in: range) {
                Text(value > lastAge ? "No end" : "\(value)").font(Typo.bodySemibold).monospacedDigit().frame(minWidth: 44, alignment: .leading)
            }
            .fixedSize()
        }
    }
}

// MARK: - What you want to live on

/// An amount that's passed on when you press Return or leave the field, not on every key: each change here runs the
/// whole forecast again.
struct AmountBox: View {
    var title: String
    var cents: Cents
    var commit: (Cents) -> Void
    private let textState = State<String>(initialValue: "")
    private var text: String { get { textState.wrappedValue } nonmutating set { textState.wrappedValue = newValue } }
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: textState.projectedValue, prompt: Text("0").foregroundColor(Palette.faint))
            .textFieldStyle(.plain).font(Typo.bodySemibold).multilineTextAlignment(.trailing).monospacedDigit()
            .focused($focused)
            .onAppear { text = CentsField.render(cents) }
            .onChange(of: cents) { _, v in if !focused { text = CentsField.render(v) } }
            .onSubmit(done)
            .onChange(of: focused) { _, f in if !f { done() } }
            .inputChrome(focused: focused)
            .accessibilityLabel(title)
    }

    private func done() {
        let v = text.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : (Money.parse(text) ?? cents)
        if v != cents { commit(max(0, v)) }
        text = CentsField.render(max(0, v))
    }
}

/// A name that's passed on when you press Return or leave the field.
struct NameBox: View {
    var title: String
    var name: String
    var commit: (String) -> Void
    private let textState = State<String>(initialValue: "")
    private var text: String { get { textState.wrappedValue } nonmutating set { textState.wrappedValue = newValue } }
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: textState.projectedValue, prompt: Text(title).foregroundColor(Palette.faint))
            .textFieldStyle(.plain).font(Typo.bodyMedium)
            .focused($focused)
            .onAppear { text = name }
            .onChange(of: name) { _, v in if !focused { text = v } }
            .onSubmit(done)
            .onChange(of: focused) { _, f in if !f { done() } }
            .inputChrome(focused: focused)
            .accessibilityLabel(title)
    }

    private func done() {
        let v = text.trimmingCharacters(in: .whitespaces)
        if !v.isEmpty && v != name { commit(v) } else { text = name }
    }
}

struct SpendingPhases: View {
    @Environment(Store.self) private var store
    var plan: RetirementPlan
    var bars: [TimelineBar]
    var takeover: Day

    var body: some View {
        let today = store.today
        let now = store.data.spendingNow(plan, today: today)
        let phases = plan.phases
        let stopAge = plan.age(on: takeover)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                ColumnHeader(text: "Phase").frame(width: 220, alignment: .leading)
                ColumnHeader(text: "Ages").frame(width: 260, alignment: .leading)
                ColumnHeader(text: "A month", alignment: .trailing).frame(width: 120, alignment: .trailing)
                ColumnHeader(text: "Against now").frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 6)
            Hairline()
            if takeover > today {
                HStack(spacing: 16) {
                    Text("While you're working").font(Typo.bodyMedium).foregroundStyle(Palette.ink).frame(width: 220, alignment: .leading)
                    Text("Now until you stop, at \(stopAge)").font(Typo.body).foregroundStyle(Palette.mute).frame(width: 260, alignment: .leading)
                    Text(Money.format(now, decimals: false)).font(Typo.bodySemibold).monospacedDigit().foregroundStyle(Palette.ink)
                        .frame(width: 120, alignment: .trailing).padding(.trailing, 10)
                    HStack(spacing: 8) {
                        Text("What your scheduled expenses with no end date come to now").font(Typo.body).foregroundStyle(Palette.mute).lineLimit(2)
                        LinkButton(title: "Scheduled") { store.open(.recurring) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: Metrics.rowHeight)
                Hairline()
            }
            ForEach(Array(phases.enumerated()), id: \.element.id) { i, ph in
                row(ph, index: i, phases: phases, now: now, stopAge: stopAge)
                Hairline()
            }
            HStack(spacing: 12) {
                Button("Add a Phase") { add(phases, stopAge: stopAge) }
                    .disabled(!canAdd(phases, stopAge: stopAge))
                Text("On the timeline, drag the line between two phases to move the age.").font(Typo.secondary).foregroundStyle(Palette.faint)
            }
            .padding(.top, 12)
            if let apart = keptApart {
                Text(apart).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 760, alignment: .leading).padding(.top, 10)
            }
        }
    }

    func row(_ ph: SpendingPhase, index i: Int, phases: [SpendingPhase], now: Cents, stopAge: Int) -> some View {
        let next = i + 1 < phases.count ? phases[i + 1].fromAge : nil
        let lowest = max(stopAge, i > 0 ? (phases[i - 1].fromAge ?? stopAge) : stopAge) + 1
        let highest = (next ?? plan.lifeExpectancy + 1) - 1
        let diff = ph.monthly - now
        return HStack(spacing: 16) {
            NameBox(title: "Phase name", name: ph.name) { v in change("the name of a phase", ph.id) { $0.name = v } }
                .frame(width: 220, alignment: .leading)
            HStack(spacing: 8) {
                if let from = ph.fromAge, lowest <= highest {
                    Text("From").font(Typo.body).foregroundStyle(Palette.mute)
                    Stepper(value: Binding(get: { min(max(from, lowest), highest) }, set: { v in change("when \(ph.name) starts", ph.id) { $0.fromAge = v } }),
                            in: lowest...highest) {
                        Text("\(from)").font(Typo.bodySemibold).monospacedDigit().frame(minWidth: 24, alignment: .leading)
                    }
                    .fixedSize()
                    Text(next.map { "to \($0)" } ?? "on").font(Typo.body).foregroundStyle(Palette.mute)
                } else if let from = ph.fromAge {
                    Text("From \(from) " + (next.map { "to \($0)" } ?? "on")).font(Typo.body).foregroundStyle(Palette.mute)
                } else {
                    Text("From when you stop working (\(stopAge)) " + (next.map { "to \($0)" } ?? "on")).font(Typo.body).foregroundStyle(Palette.mute)
                }
            }
            .frame(width: 260, alignment: .leading)
            AmountBox(title: "\(ph.name), a month", cents: ph.monthly) { v in change("what you live on", ph.id) { $0.monthly = v } }
                .frame(width: 120)
            HStack(spacing: 8) {
                Text(abs(diff) < 2_500 ? "About the same" : "\(Money.format(abs(diff), decimals: false)) \(diff > 0 ? "more" : "less")")
                    .font(Typo.body).foregroundStyle(Palette.mute)
                Spacer(minLength: 0)
                if ph.fromAge != nil {
                    Button { remove(ph) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).foregroundStyle(Palette.mute).help("Remove this phase")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: Metrics.rowHeight + 4)
    }

    /// The expenses with dates of their own, which aren't in the figure.
    var keptApart: String? {
        let own = bars.filter { !$0.income && $0.row != "living" }
        guard !own.isEmpty else { return nil }
        let names = own.prefix(6).map { b -> String in
            var text = b.name
            if b.kind == .rent { text += " (from \(plan.age(on: b.from)))" }
            else if let to = b.to { text += " (to \(plan.endAge(of: to)))" }
            return text
        }
        return "Kept apart, because they have dates of their own: \(names.joined(separator: ", "))\(own.count > 6 ? " and \(own.count - 6) more" : ""). They're bars on the timeline and aren't in this figure."
    }

    func change(_ what: String, _ id: UUID, _ edit: @escaping (inout SpendingPhase) -> Void) {
        store.tryRetirement(what) { d in
            guard var phases = d.retirement?.spending, let i = phases.firstIndex(where: { $0.id == id }) else { return [] }
            edit(&phases[i])
            d.retirement?.spending = phases
            return []
        }
    }

    func canAdd(_ phases: [SpendingPhase], stopAge: Int) -> Bool {
        let after = max(stopAge, phases.last?.fromAge ?? stopAge)
        return after + 1 <= plan.lifeExpectancy
    }

    func add(_ phases: [SpendingPhase], stopAge: Int) {
        let after = max(stopAge, phases.last?.fromAge ?? stopAge)
        let age = min(max(after + 1, phases.count == 1 ? max(75, after + 1) : after + 10), plan.lifeExpectancy)
        let name = phases.count == 1 ? "Later years" : "From \(age)"
        let monthly = phases.last?.monthly ?? 0
        store.tryRetirement("a new phase") { d in
            var all = d.retirement?.spending ?? []
            if all.isEmpty { all.append(SpendingPhase(name: "Retirement", monthly: monthly)) }
            all.append(SpendingPhase(name: name, fromAge: age, monthly: monthly))
            d.retirement?.spending = all
            return []
        }
    }

    func remove(_ ph: SpendingPhase) {
        store.tryRetirement("a phase removed") { d in
            let rest = d.retirement?.spending?.filter { $0.id != ph.id }
            d.retirement?.spending = rest
            return []
        }
    }
}

// MARK: - How money moves

struct MoneyMoves: View {
    @Environment(Store.self) private var store
    var plan: RetirementPlan

    var body: some View {
        let data = store.data
        let moves = plan.moves ?? AutoMoves(cushion: 0)
        let everyday = data.everydayAccount(plan)
        let candidates = data.moveCandidates(plan)
        let skip = Set(moves.skip ?? [])
        HStack(alignment: .top, spacing: 14) {
            card(1, "Keep a cushion") {
                Text("Always leave this much in").font(Typo.secondary).foregroundStyle(Palette.mute)
                Picker("Everyday account", selection: Binding(get: { everyday?.id }, set: { id in set("your everyday account") { $0.accountID = id } })) {
                    ForEach(data.accounts.filter { $0.kind == .chequing || $0.kind == .savings }) { Text($0.name).tag(Optional($0.id)) }
                }
                .menuField()
                AmountBox(title: "Cushion", cents: moves.cushion) { v in set("your cushion") { $0.cushion = v } }
                    .frame(width: 120)
                Text("In today's dollars. Income lands here and what you live on is paid from here.").font(Typo.label).foregroundStyle(Palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            card(2, "Put extra away") {
                Text("Anything above the cushion goes to").font(Typo.secondary).foregroundStyle(Palette.mute)
                Picker("Extra goes to", selection: Binding(get: { data.extraAccount(plan)?.id }, set: { id in set("where extra goes") { $0.extraInto = id } })) {
                    Text("Leave it in \(everyday?.name ?? "chequing")").tag(UUID?.none)
                    ForEach(data.extraChoices(plan)) { Text($0.name).tag(Optional($0.id)) }
                }
                .menuField()
                Text("Once a month. A TFSA or RRSP isn't offered: the app doesn't know how much room you have.").font(Typo.label).foregroundStyle(Palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            card(3, "When it runs short, take from") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { i, a in
                        HStack(spacing: 8) {
                            Toggle("", isOn: Binding(get: { !skip.contains(a.id) }, set: { on in
                                set(on ? "taking from \(a.name)" : "leaving \(a.name) alone") { m in
                                    var s = Set(m.skip ?? [])
                                    if on { s.remove(a.id) } else { s.insert(a.id) }
                                    m.skip = s.isEmpty ? nil : candidates.map(\.id).filter { s.contains($0) }
                                }
                            }))
                            .toggleStyle(.checkbox).labelsHidden()
                            .help(skip.contains(a.id) ? "Never taken from" : "Untick to leave this account alone")
                            Text(a.name).font(Typo.body).foregroundStyle(skip.contains(a.id) ? Palette.faint : Palette.ink).lineLimit(1)
                            if let r = a.registration { Tag(text: r.rawValue.uppercased()) }
                            Spacer(minLength: 4)
                            arrow("chevron.up", "Move \(a.name) earlier", i > 0) { reorder(candidates, i, i - 1) }
                            arrow("chevron.down", "Move \(a.name) later", i < candidates.count - 1) { reorder(candidates, i, i + 1) }
                        }
                        .frame(height: 30)
                        .separated(i > 0)
                    }
                }
                if candidates.isEmpty {
                    Text("No other accounts to take from.").font(Typo.secondary).foregroundStyle(Palette.mute)
                }
                Text("Each is used up before the next. Tax on an RRSP withdrawal is held back as it's taken, and the rest of the year's tax is settled the next April.")
                    .font(Typo.label).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 340)
        }
        Text("An account running empty is never a warning by itself: the next one takes over. You're warned only when every account together can't cover what you spend, and told the age.")
            .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
    }

    func card<C: View>(_ n: Int, _ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("\(n)").font(Typo.bodySemibold).foregroundStyle(Palette.acc)
                Text(title).font(Typo.bodySemibold).foregroundStyle(Palette.ink)
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.side))
    }

    func arrow(_ symbol: String, _ label: String, _ enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 20) }
            .buttonStyle(.bordered).controlSize(.small).disabled(!enabled).help(label).accessibilityLabel(label)
    }

    func set(_ what: String, _ edit: @escaping (inout AutoMoves) -> Void) {
        store.tryRetirement(what) { d in
            guard var m = d.retirement?.moves else { return [] }
            edit(&m)
            d.retirement?.moves = m
            return []
        }
    }

    func reorder(_ all: [Account], _ from: Int, _ to: Int) {
        var ids = all.map(\.id)
        ids.swapAt(from, to)
        set("the order accounts are used in") { $0.order = ids }
    }
}

// MARK: - Year by year

struct PlanYearTable: View {
    @Environment(Store.self) private var store
    var forecast: RetirementForecast
    var everyYear: Bool

    var body: some View {
        let f = forecast
        let names = Dictionary(store.data.accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let rows = self.rows
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ColumnHeader(text: "Age").frame(width: 44, alignment: .leading)
                ColumnHeader(text: "You spend", alignment: .trailing).frame(width: 100, alignment: .trailing)
                ColumnHeader(text: "Comes in", alignment: .trailing).frame(width: 100, alignment: .trailing)
                ColumnHeader(text: "Tax", alignment: .trailing).frame(width: 90, alignment: .trailing)
                ColumnHeader(text: "From savings", alignment: .trailing).frame(width: 110, alignment: .trailing)
                ColumnHeader(text: "Taken from").frame(maxWidth: .infinity, alignment: .leading)
                ColumnHeader(text: "All your money", alignment: .trailing).frame(width: 120, alignment: .trailing)
            }
            .padding(.bottom, 6)
            Hairline()
            ForEach(rows) { y in
                HStack(spacing: 14) {
                    Text("\(y.age)").font(Typo.bodySemibold).frame(width: 44, alignment: .leading)
                    Text(Money.format(y.spending, decimals: false)).frame(width: 100, alignment: .trailing)
                    Text(Money.format(y.work + y.cpp + y.oas + y.pensions + y.supplements, decimals: false)).frame(width: 100, alignment: .trailing)
                    Text(y.tax > 0 ? Money.format(y.tax, decimals: false) : "—").frame(width: 90, alignment: .trailing)
                    Text(y.savings > 0 ? Money.format(y.savings, decimals: false) : "—").font(Typo.bodySemibold).frame(width: 110, alignment: .trailing)
                    Text(taken(y, names)).foregroundStyle(f.runsOutAt.map { y.age == $0 || (y.age > $0 && y.money <= 0) } ?? false ? Palette.warn : Palette.mute)
                        .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                    Text(Money.format(y.money, decimals: false)).frame(width: 120, alignment: .trailing)
                }
                .font(Typo.body).monospacedDigit().foregroundStyle(Palette.ink)
                .frame(height: Metrics.compactRow)
                Hairline()
            }
            Text("Comes in is before tax: pay, pensions, CPP and OAS, and GIS and the province's seniors' benefit where they're paid (not taxed). Tax is the year's, on the rest and on what's taken from an RRSP or investments. "
                 + (store.data.takeHomePayIDs.isEmpty ? "" : "Pay that's only a deposit, with no job on the Pay screen, is take-home: its tax is off already, so none is shown for it. ")
                 + "All your money is at the start of the year.")
                .font(Typo.secondary).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        }
    }

    /// From the year you stop working: every year, or the ones where where the money's taken from changes, every fifth
    /// in between, and the last.
    var rows: [RetirementYear] {
        let f = forecast
        let stop = f.takeover.map { f.plan.age(on: $0) } ?? f.plan.retireAge
        let all = f.years.filter { $0.age >= stop }
        guard !everyYear else { return all }
        var out: [RetirementYear] = []
        var last: Set<UUID>? = nil
        for (i, y) in all.enumerated() {
            let from = Set(y.taken.filter { $0.value > 0 }.keys)
            if i == 0 || i == all.count - 1 || from != last || y.age % 5 == 0 || y.age == f.runsOutAt { out.append(y) }
            last = from
        }
        return out
    }

    func taken(_ y: RetirementYear, _ names: [UUID: String]) -> String {
        let order = store.data.moveCandidates(forecast.plan).map(\.id)
        let from = y.taken.filter { $0.value > 0 }.keys
            .sorted { (order.firstIndex(of: $0) ?? order.count) < (order.firstIndex(of: $1) ?? order.count) }
            .map { names[$0] ?? "an account" }
        var parts: [String] = []
        let out = forecast.runsOutAt
        // The year the money runs out says so, after whatever was still there to take.
        if !from.isEmpty { parts.append(from.joined(separator: ", then ") + (y.age == out ? ", then nothing's left" : "")) }
        if y.putAway > 0 { parts.append("\(Money.format(y.putAway, decimals: false)) put away") }
        if let out, y.age >= out, from.isEmpty, y.age == out || y.money <= 0 { parts.append("Nothing left to take from") }
        return parts.isEmpty ? "Covered by what comes in" : parts.joined(separator: " · ")
    }
}

// MARK: - Things to check in your data

/// Payroll contributions the forecast would miss or count twice. Not a warning about the plan: a thing to fix in the
/// data, shown quietly and only when there's one.
struct PlanDataChecks: View {
    @Environment(Store.self) private var store
    var forecast: RetirementForecast

    var body: some View {
        let duplicates = store.data.payrollContributionDuplicates()
        if !forecast.payrollGaps.isEmpty || !duplicates.isEmpty {
            PageSection(title: "To check in your data") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(forecast.payrollGaps) { gap in
                        check("\(gap.name) gets contributions through payroll (yours and your employer's, about \(Money.format(gap.perPay, decimals: false)) a pay), but nothing scheduled puts them in, so this forecast leaves them out.") {
                            Button("Put Them In \(gap.name)") {
                                store.data.payroll?.rrspAccountID = gap.accountID
                                store.notify("Each pay's RRSP contributions now go into \(gap.name) until your last day at work. Change it on Pay.",
                                             undo: { store.data.payroll?.rrspAccountID = nil })
                            }
                        }
                    }
                    ForEach(duplicates) { r in
                        let into = store.data.account(r.accountID)?.name ?? "an account"
                        check("Your pay puts its RRSP contributions into \(into) each pay day, and “\(r.name)” also puts money into \(into) on a schedule, so the forecast may count them twice. If it's the same money, turn it off.") {
                            HStack(spacing: 12) {
                                if let i = store.data.rules.firstIndex(where: { $0.id == r.id }) {
                                    Button("Turn Off “\(r.name)”") {
                                        store.data.rules[i].isActive = false
                                        store.notify("Turned off “\(r.name)”. Turn it back on in Scheduled if you need it.", undo: { store.data.rules[i].isActive = true })
                                    }
                                }
                                LinkButton(title: "Open in Scheduled") { store.open(.recurring, rule: r.id) }
                            }
                        }
                    }
                }
            }
        }
    }

    func check<Actions: View>(_ text: String, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill").foregroundStyle(Palette.acc)
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                actions()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.side))
    }
}
