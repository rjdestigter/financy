import SwiftUI
import Charts
import FinanceCore

/// Retirement: whether your money lasts, counting every account, given what you want to live on. The screen itself is
/// `RetirementPlanScreen`; this file has the set-up and the sections further down it (selling the home, government
/// pensions, your savings until you stop, what it's all based on, and the plan's own settings).
struct RetirementView: View {
    @Environment(Store.self) private var store

    var body: some View {
        if let plan = store.data.resolvedRetirement {
            if plan.isAutomatic {
                RetirementPlanScreen(plan: plan)
            } else {
                // A plan from before automatic ones (they're switched when the app opens, so this is only a safety net).
                Color.clear.onAppear {
                    var d = store.data
                    d.makeRetirementAutomatic(today: store.today)
                    d.makeOneForecast(today: store.today)
                    d.makeMovesScheduled(today: store.today)
                    store.data = d
                }
            }
        } else {
            RetirementSetup()
        }
    }
}

extension RetirementForecast {
    /// What to call the everyday accounts: the one by name, or all of them.
    var cashName: String {
        switch cashAccounts.count {
        case 1: cashAccounts[0]
        case 2: "\(cashAccounts[0]) and \(cashAccounts[1])"
        default: "your everyday accounts"
        }
    }
    var cashTitle: String { cashName.prefix(1).uppercased() + cashName.dropFirst() }
    /// The verb for `cashName`: "is" for one account, "are" for several.
    func cashVerb(_ one: String, _ many: String) -> String { cashAccounts.count == 1 ? one : many }
}

// MARK: - Notices

// MARK: - Set up

/// Shown before there's a plan: the one thing the forecast can't guess is when you were born.
struct RetirementSetup: View {
    @Environment(Store.self) private var store
    private let birthState = State<Day>(initialValue: Day(1990, 1, 1))
    private let retireState = State<Int>(initialValue: 65)

    var body: some View {
        Page {
            VStack(alignment: .leading, spacing: 6) {
                Text("Plan your retirement").font(Typo.hero).foregroundStyle(Palette.ink)
                Text("Say what you want to live on, and see whether your money lasts, counting every account. "
                     + "It starts from your accounts, your scheduled items and your pay. Every item runs by its own dates. Money moves between accounts only by transfers you schedule, and the plan flags where one is missing.")
                    .font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 560, alignment: .leading)
            }
            FieldGrid(columns: 3) {
                Field(label: "Date of birth") { DayPicker(title: "Date of birth", day: birthState.projectedValue) }
                Field(label: "Stop working at", hint: "You can drag this on the timeline afterwards") {
                    Stepper("\(retireState.wrappedValue)", value: retireState.projectedValue, in: 50...75).monospacedDigit()
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            HStack {
                Button("Start My Plan") {
                    let plan = RetirementPlan(birth: birthState.wrappedValue, retireAge: retireState.wrappedValue)
                    var d = store.data
                    d.retirement = plan
                    // Your main job ends the day before that birthday, unless it has a last day already.
                    if d.payrollRule != nil, d.lastDayOfWork == nil, plan.birthday(plan.retireAge) > store.today {
                        d.setLastDayOfWork(plan.lastDay(before: plan.retireAge))
                    }
                    // So does pay that's only a deposit from your statements, with no job behind it.
                    d.endTakeHomePay(before: plan.retireAge, plan: plan, today: store.today)
                    d.makeRetirementAutomatic(today: store.today)
                    d.makeOneForecast(today: store.today)
                    d.makeMovesScheduled(today: store.today)
                    d.retirement?.oneForecastNotes = nil
                    store.data = d
                }
                .buttonStyle(.borderedProminent)
                Text("You can change everything afterwards.").font(Typo.secondary).foregroundStyle(Palette.faint)
            }
        }
        .navigationTitle("Plan")
    }
}

// MARK: - Steppers

struct AgeStepper: View {
    @Binding var value: Int
    var range: ClosedRange<Int>
    var body: some View {
        Stepper(value: $value, in: range) {
            Text("\(value)").font(Typo.bodySemibold).monospacedDigit().frame(minWidth: 28, alignment: .leading)
        }
        .fixedSize()
    }
}

// MARK: - Charts

// MARK: - Tables

struct PotTable: View {
    var forecast: RetirementForecast

    var body: some View {
        let cols: [(String, CGFloat)] = [("Today", 100), ("Going in", 100), ("Taken out", 100), ("Growth", 100),
                                        ("As scheduled", 120), ("Today's dollars", 120)]
        VStack(spacing: 0) {
            HStack {
                ColumnHeader(text: "Account").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(cols, id: \.0) { ColumnHeader(text: $0.0, alignment: .trailing).frame(width: $0.1, alignment: .trailing) }
            }
            .padding(.bottom, 6)
            Hairline()
            if forecast.pots.isEmpty {
                Text("No accounts count towards retirement yet. Choose them under Your plan.")
                    .font(Typo.body).foregroundStyle(Palette.mute).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
            }
            ForEach(forecast.pots) { pot in
                row(name: pot.name, tag: pot.registration?.rawValue.uppercased(), rate: pot.rate,
                    values: [pot.today, pot.goingIn, -pot.takenOut, pot.growth, pot.accountID == nil ? nil : pot.nominalAtRetirement, pot.atRetirement],
                    widths: cols.map(\.1))
                Hairline()
            }
            let t = forecast.pots
            row(name: "Total", tag: nil, rate: nil,
                values: [t.reduce(0) { $0 + $1.today }, t.reduce(0) { $0 + $1.goingIn }, -t.reduce(0) { $0 + $1.takenOut },
                         t.reduce(0) { $0 + $1.growth }, t.reduce(0) { $0 + $1.nominalAtRetirement }, forecast.atRetirement],
                widths: cols.map(\.1), bold: true)
            Text("Going in and taken out are the scheduled items and transfers listed under What this is based on. Growth is each account's rate on its balance. “As scheduled” is the balance on the day you retire; today's dollars takes off \(PercentField.render(forecast.plan.inflation))% inflation a year, so it's what that would buy now.")
                .font(Typo.secondary).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        }
    }

    func row(name: String, tag: String?, rate: Double?, values: [Cents?], widths: [CGFloat], bold: Bool = false) -> some View {
        HStack {
            HStack(spacing: 8) {
                Text(name).font(bold ? Typo.bodySemibold : Typo.body).foregroundStyle(Palette.ink)
                if let tag { Tag(text: tag) }
                if let rate { Text(PercentField.render(rate) + "%").font(Typo.secondary).foregroundStyle(Palette.faint) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                Text(v.map { $0 == 0 && i > 0 && i < 4 ? "—" : Money.format($0, decimals: false) } ?? "—")
                    .font(i == values.count - 1 ? Typo.bodySemibold : Typo.body)
                    .frame(width: widths[i], alignment: .trailing)
            }
        }
        .font(Typo.body).monospacedDigit().foregroundStyle(Palette.ink)
        .frame(height: Metrics.compactRow)
    }
}

struct GovernmentPensions: View {
    @Binding var plan: RetirementPlan
    var forecast: RetirementForecast

    var body: some View {
        let cpp = forecast.years.first { $0.age == plan.cppStartAge }?.cpp ?? 0
        let oas = forecast.years.first { $0.age == plan.oasStartAge }?.oas ?? 0
        VStack(alignment: .leading, spacing: 18) {
            StatStrip {
                KeyStat(label: "CPP from \(plan.cppStartAge)", value: Money.format(cpp, decimals: false) + " a year",
                        note: forecast.cppIsEstimate ? "Estimated from your pay" : "From your statement: \(Money.format(forecast.cppAt65 / 12, decimals: false)) a month at 65")
                KeyStat(label: "OAS from \(plan.oasStartAge)", value: Money.format(oas, decimals: false) + " a year",
                        note: "10% more from 75")
            }
            FieldGrid(columns: 3) {
                Field(label: "CPP a month if started at 60", hint: "From Estimated Monthly CPP Benefits, in My Service Canada Account") {
                    CentsField(title: "CPP at 60", cents: Binding(get: { plan.cppMonthlyAt60 ?? 0 }, set: { plan.cppMonthlyAt60 = $0 > 0 ? $0 : nil }))
                }
                Field(label: "CPP a month if started at 65", hint: "Leave all three empty to estimate it from your pay") {
                    CentsField(title: "CPP at 65", cents: Binding(get: { (plan.cppAt65 ?? 0) / 12 }, set: { plan.cppAt65 = $0 > 0 ? $0 * 12 : nil }))
                }
                Field(label: "CPP a month if started at 70", hint: "With all three, other starting ages fall between them") {
                    CentsField(title: "CPP at 70", cents: Binding(get: { plan.cppMonthlyAt70 ?? 0 }, set: { plan.cppMonthlyAt70 = $0 > 0 ? $0 : nil }))
                }
                Field(label: "Start CPP at", hint: "60 to 70. Also the start of its bar on the timeline") {
                    AgeStepper(value: $plan.cppStartAge, range: 60...70)
                }
                Field(label: "Start OAS at", hint: "65 to 70") {
                    AgeStepper(value: $plan.oasStartAge, range: 65...70)
                }
                Field(label: "Years in Canada after 18, by 65", hint: "Full OAS needs 40") {
                    AgeStepper(value: $plan.yearsInCanada, range: 10...47)
                }
            }
        }
    }
}

// MARK: - What this is based on

/// Every input, grouped by where it comes from, with a way to change it.
struct RetirementSources: View {
    @Environment(Store.self) private var store
    var forecast: RetirementForecast
    @Binding var plan: RetirementPlan

    var body: some View {
        let f = forecast
        let data = store.data
        VStack(alignment: .leading, spacing: 26) {
            group("Your accounts", link: ("Settings", .settings)) {
                ForEach(f.pots.filter { $0.accountID != nil }) { pot in
                    let a = pot.accountID.flatMap(data.account)
                    let rates = RateScenario.allCases.map { s in a?.rate(s).map { PercentField.render($0) + "%" } ?? "—" }.joined(separator: " / ")
                    let ranged = a?.kind.hasScenarioRates ?? true
                    line(pot.name, "\(Money.format(pot.today, decimals: false)) now"
                         + (pot.balanceDate.map { " (balance as of \($0.medium))" } ?? "")
                         + (ranged ? " · grows \(rates) a year, conservative / expected / optimistic"
                                   : " · earns \(a?.rate(.expected).map { PercentField.render($0) + "%" } ?? "nothing") a year in every forecast"))
                }
            }
            group("Scheduled items into and out of them until you retire", link: ("Scheduled", .recurring)) {
                if f.flows.isEmpty {
                    line("None", "Nothing scheduled goes in or comes out, so they only grow. Add a scheduled transfer to count regular saving.")
                }
                ForEach(f.flows) { fl in
                    HStack(alignment: .firstTextBaseline) {
                        line(fl.name, "\(Money.format(abs(fl.each), decimals: false)) \(fl.total > 0 ? "into" : "out of") \(data.account(fl.accountID)?.name ?? "?")"
                             + (fl.otherAccountID.flatMap(data.account).map { fl.total > 0 ? " from \($0.name)" : " to \($0.name)" } ?? "")
                             + ", \(fl.count) times, \(fl.first.monthYear) to \(fl.last.monthYear): \(Money.format(abs(fl.total), decimals: false)) in all")
                        if let id = fl.ruleID { LinkButton(title: "Open") { store.open(.recurring, rule: id) } }
                    }
                }
            }
            group("Your pay", link: ("Pay", .pay)) {
                line("Your job", data.lastDayOfWork.map { "Pay stops after your last day, \($0.medium), at \(plan.age(on: $0))." }
                     ?? "No last day set on Pay, so pay carries on.")
                if let pay = data.payroll {
                    line("Raises", pay.yearlyRaise.map { "\(PercentField.render($0))% a year from your last pay statement on, until you retire. In today's dollars that's " + ($0 > plan.inflation ? "a little more each year." : $0 < plan.inflation ? "a little less each year." : "the same.") }
                         ?? "None: forecast pays stay at today's salary. Set a yearly raise on Pay.")
                    line("Payroll RRSP", pay.rrspAccountID.flatMap(data.account).map { "Yours and your employer's, from each pay, into \($0.name) until your last day." }
                         ?? "Not counted: choose the account on Pay.")
                }
                if let others = data.otherJobs, !others.isEmpty {
                    line(others.count == 1 ? "Your other job" : "Your other jobs", others.map { j -> String in
                        let r = data.rule(j.ruleID)
                        let end: Day? = r.flatMap { if case .on(let d) = $0.schedule.end { d } else { nil } }
                        return j.employer + (r.map { " from \($0.schedule.start.monthYear)" } ?? "") + (end.map { " to \($0.monthYear)" } ?? "")
                    }.joined(separator: "; ") + ". Pays are worked out on Pay, with what's taken off each one, and taxed with the rest of the year's income.")
                }
                line("Take-home pay", f.takeHome.map { "\(Money.format($0, decimals: false)) a year (the middle of your last six statements). For comparing with what you want to live on." }
                     ?? "No pay statements yet.")
                if let e = f.cppEstimate {
                    line("CPP estimate", "Gross pay \(Money.format(Money.cents(e.grossYearly), decimals: false)) a year × \(Int((plan.rules.careerPayShare * 100).rounded()))% for a career average = \(Int((e.earningsShare * 100).rounded()))% of the \(Money.format(Money.cents(e.ympe), decimals: false)) limit (YMPE), for \(e.years) of 39 years (working from \(plan.rules.careerStartAge) to \(min(plan.retireAge, plan.cppStartAge, 65))) → \(Money.format(Money.cents(e.at65), decimals: false)) a year at 65. Your statement's figure is better: enter it under Government pensions.")
                } else {
                    line("CPP", "\(Money.format(f.cppAt65, decimals: false)) a year at 65, from your statement")
                }
            }
            group("Pensions and other income", link: nil) {
                if plan.pensions.isEmpty { line("None", "Add a workplace pension under Your plan.") }
                ForEach(plan.pensions) { pen in
                    line(pen.name, "\(Money.format(pen.annual, decimals: false)) a year from \(pen.fromAge)"
                         + (pen.indexation >= 1 ? ", rising with inflation" : pen.indexation > 0 ? ", rising by \(Int((pen.indexation * 100).rounded()))% of inflation" : ", not indexed")
                         + (pen.taxable ? (pen.isPension ? ", taxed as a pension" : ", taxed, not a pension") : ", not taxed")
                         + (pen.source.map { ". \($0)" } ?? ""))
                }
            }
            group("Built into the app", link: nil) {
                line("Tax", "Federal and \(PayrollTables.year(store.today.year, data.settings.home).taxedBy.name) brackets and credits for \(store.today.year), from the payroll tables, with the age amount (65+) and the pension income amount. TFSA withdrawals aren't taxed; RRSP, RRIF, LIF and FHSA withdrawals are; a quarter of other withdrawals counts, for the growth in them."
                     + (plan.partner == nil ? "" : " You and \(plan.partnerName) each have your own return, with pension income split between you when it lowers your tax together."))
                line("CPP rules", "0.6% less for each month started before 65 (from 60), 0.7% more for each month after (to 70); 39 of 47 contributory years count.")
                line("OAS rules", "A 40th of the full amount for each year in Canada after 18; 0.6% more for each month started after 65 (to 70); 10% more from 75; paid back at 15% of income over the threshold.")
                line("GIS and seniors' benefits", "The Guaranteed Income Supplement at the October to December 2026 rates, for anyone getting OAS, by the year before's income less OAS and part of any pay (a couple's together). "
                     + (["AB": "the Alberta Seniors Benefit", "ON": "Ontario's GAINS", "SK": "Saskatchewan's Seniors Income Plan"][data.settings.home.rawValue].map { "Also \($0), by the same income. " }
                        ?? "\(data.settings.home.name)'s own benefit for seniors isn't built in yet. ")
                     + "None of it is taxed. The Allowance, for a partner aged 60 to 64, isn't included.")
                line("One forecast", "Every year on this screen is read from the same forecast as Cash flow and the calendar, run to \(plan.lifeExpectancy): your income items until their end dates, what you live on and the money the plan moves, CPP, OAS and pensions by age, and selling the home. Savings grow at each account's \(f.scenario.label.lowercased()) rate the whole way. Amounts are turned into today's dollars at \(PercentField.render(plan.inflation))% inflation.")
                line("Work income", f.workEnds.map { "Pay and other scheduled income, before tax, until each item's end date; the last ends \($0.medium)." } ?? "Pay and other scheduled income, before tax. None of it has an end date, so it carries on.")
                line("Not included", "TFSA and RRSP contribution room, and the tax on RRSP withdrawals before 65 beyond the brackets.")
            }
            AssumptionsEditor(plan: $plan)
        }
    }

    @ViewBuilder func group<C: View>(_ title: String, link: (String, Screen)?, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                GroupLabel(text: title)
                Spacer()
                if let link { LinkButton(title: "Change in \(link.0)") { store.open(link.1) } }
            }
            content()
        }
    }

    func line(_ label: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(Typo.bodyMedium).foregroundStyle(Palette.ink).frame(width: 190, alignment: .leading)
            Text(text).font(Typo.body).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The figures the forecast takes as given, editable. Each shows the built-in value as its prompt.
struct AssumptionsEditor: View {
    @Binding var plan: RetirementPlan

    var body: some View {
        let d = RetirementAssumptions()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                GroupLabel(text: "Figures you can change")
                Spacer()
                if plan.assumptions != nil { LinkButton(title: "Use the built-in figures") { plan.assumptions = nil } }
            }
            FieldGrid(columns: 3) {
                Field(label: "Inflation", hint: "A year. The Bank of Canada aims for 2%.") {
                    PercentField(value: $plan.inflation).frame(width: 110)
                }
                Field(label: "Most CPP at 65", hint: "A year (built in: \(Money.format(d.cppMaxAt65, decimals: false)) for 2026)") {
                    CentsField(title: "Most CPP at 65", cents: $plan.rules.cppMaxAt65)
                }
                Field(label: "Full OAS", hint: "A year from 65 (built in: \(Money.format(d.oasFull, decimals: false)))") {
                    CentsField(title: "Full OAS", cents: $plan.rules.oasFull)
                }
                Field(label: "OAS clawback from", hint: "Net income a year (built in: \(Money.format(d.oasClawbackFrom, decimals: false)))") {
                    CentsField(title: "OAS clawback threshold", cents: $plan.rules.oasClawbackFrom)
                }
                Field(label: "CPP estimate: started working at", hint: "Only used without a statement figure") {
                    AgeStepper(value: $plan.rules.careerStartAge, range: 16...35)
                }
                Field(label: "CPP estimate: career pay", hint: "Against today's, for lower pay early on") {
                    PercentField(value: $plan.rules.careerPayShare).frame(width: 110)
                }
            }
        }
    }
}

struct PlanSettings: View {
    @Environment(Store.self) private var store
    @Binding var plan: RetirementPlan

    var body: some View {
        let counted = Set(store.data.retirementAccounts(plan).map(\.id))
        let candidates = store.data.accounts.filter { $0.kind.earns || $0.kind == .investment }
        VStack(alignment: .leading, spacing: 24) {
            FieldGrid(columns: 3) {
                Field(label: "Date of birth") { DayPicker(title: "Date of birth", day: $plan.birth) }
                Field(label: "Plan to", hint: "Planning to a later age is more careful: the money has to last longer") {
                    AgeStepper(value: $plan.lifeExpectancy, range: max(plan.age(on: store.today) + 1, 70)...105)
                }
                if store.data.lastDayOfWork == nil, plan.oneForecast != true {
                    // No job with a last day: the plan takes over on a birthday instead.
                    Field(label: "The plan takes over at", hint: "With no last day at a job, what you live on and the automatic moves start on this birthday") {
                        AgeStepper(value: Binding(get: { store.data.retirement?.retireAge ?? plan.retireAge },
                                                  set: { v in store.tryRetirement("when the plan takes over") { $0.retirement?.retireAge = v; return [] } }),
                                   range: 40...80)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                GroupLabel(text: plan.isAutomatic ? "Accounts under Your savings until you stop working" : "Accounts saved for retirement")
                if plan.isAutomatic {
                    Text("Which accounts that table follows. Every account counts toward whether your money lasts, ticked or not.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(candidates) { a in
                    Toggle(isOn: Binding(get: { counted.contains(a.id) }, set: { on in
                        var ids = counted
                        if on { ids.insert(a.id) } else { ids.remove(a.id) }
                        plan.accounts = store.data.accounts.map(\.id).filter { ids.contains($0) }
                    })) {
                        HStack(spacing: 8) {
                            Text(a.name).font(Typo.body)
                            if let r = a.registration { Tag(text: r.rawValue.uppercased()) }
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    GroupLabel(text: "Workplace pensions and other income")
                    Spacer()
                    LinkButton(title: "Add", systemImage: "plus") {
                        plan.pensions.append(RetirementIncome(name: "Pension", annual: 0, fromAge: plan.retireAge))
                    }
                }
                if plan.pensions.isEmpty {
                    Text("In today's dollars, as your pension statement gives it. A defined benefit pension from work, a rental, a part-time job: anything paid a set amount each year.")
                        .font(Typo.secondary).foregroundStyle(Palette.faint)
                }
                PensionRows(pensions: $plan.pensions)
            }

            HStack {
                LinkButton(title: "Start over") { store.data.retirement = nil }
                Text("Clears this plan; your accounts aren't changed.").font(Typo.secondary).foregroundStyle(Palette.faint)
            }
        }
    }
}

/// Workplace pensions and other set income, one row each: yours, or your partner's.
struct PensionRows: View {
    @Binding var pensions: [RetirementIncome]

    var body: some View {
        ForEach($pensions) { $pen in
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    Input(placeholder: "Name", text: $pen.name).frame(maxWidth: 220)
                    CentsField(title: "A year", cents: $pen.annual).frame(width: 120)
                    Text("a year from").font(Typo.secondary).foregroundStyle(Palette.mute)
                    AgeStepper(value: $pen.fromAge, range: 50...80)
                    Picker("Indexing", selection: Binding(get: { pen.indexation }, set: { pen.indexShare = $0; pen.indexed = $0 >= 1 })) {
                        Text("Fully indexed").tag(1.0)
                        Text("60% of inflation").tag(0.6)
                        Text("50% of inflation").tag(0.5)
                        Text("Not indexed").tag(0.0)
                    }
                    .menuField(width: 160)
                    .help("How much it rises with inflation, before and after it starts. Some public-sector plans add 60% of inflation; many private plans add none.")
                    Toggle("Taxed", isOn: $pen.taxable).toggleStyle(.checkbox)
                    Toggle("Pension", isOn: Binding(get: { pen.isPension }, set: { pen.pension = $0 })).toggleStyle(.checkbox)
                        .disabled(!pen.taxable)
                        .help("A workplace pension or an annuity: it gets the pension income amount, and from 65 up to half of it can go on a partner's return. Untick it for rent, a part-time job or other income.")
                    Spacer()
                    Button { pensions.removeAll { $0.id == pen.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).foregroundStyle(Palette.mute).help("Remove")
                }
                if let note = pen.source { Text(note).font(Typo.label).foregroundStyle(Palette.faint) }
            }
        }
    }
}

// MARK: - Your partner

/// A spouse or common-law partner: their CPP, OAS and pensions by their own age, on their own return.
struct PartnerEditor: View {
    @Environment(Store.self) private var store
    @Binding var plan: RetirementPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let p = plan.partner {
                let partner = Binding(get: { plan.partner ?? p }, set: { plan.partner = $0 })
                let b = store.data.partnerBenefits(plan, today: store.today)
                let name = plan.partnerName
                StatStrip {
                    KeyStat(label: "\(name)'s CPP from \(p.cppStartAge)",
                            value: Money.format(Money.cents(b?.cppFromStart ?? 0), decimals: false) + " a year",
                            note: p.cppAt65 == nil ? "None typed in" : "In today's dollars")
                    KeyStat(label: "\(name)'s OAS from \(p.oasStartAge)",
                            value: Money.format(Money.cents(b?.oas(min(max(p.oasStartAge, 65), 70)) ?? 0), decimals: false) + " a year",
                            note: "10% more from 75")
                }
                FieldGrid(columns: 3) {
                    Field(label: "Name") { Input(placeholder: "Name", text: partner.name) }
                    Field(label: "Date of birth") { DayPicker(title: "Partner's date of birth", day: partner.birth) }
                    Field(label: "CPP a month if started at 65", hint: "From their My Service Canada Account. Empty: none") {
                        CentsField(title: "Partner's CPP at 65", cents: Binding(get: { (p.cppAt65 ?? 0) / 12 },
                                                                                 set: { partner.wrappedValue.cppAt65 = $0 > 0 ? $0 * 12 : nil }))
                    }
                    Field(label: "Start CPP at", hint: "60 to 70") { AgeStepper(value: partner.cppStartAge, range: 60...70) }
                    Field(label: "Start OAS at", hint: "65 to 70") { AgeStepper(value: partner.oasStartAge, range: 65...70) }
                    Field(label: "Years in Canada after 18, by 65", hint: "Full OAS needs 40") {
                        AgeStepper(value: partner.yearsInCanada, range: 10...47)
                    }
                }
                Toggle(isOn: Binding(get: { plan.splitPension != false }, set: { plan.splitPension = $0 ? nil : false })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Split pension income when it lowers your tax").font(Typo.body)
                        Text("Up to half of either one's workplace pension, and from 65 their RRIF withdrawals, can go on the other's return. The forecast moves as much as lowers your tax together, each year.")
                            .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        GroupLabel(text: "\(name)'s workplace pensions and other income")
                        Spacer()
                        LinkButton(title: "Add", systemImage: "plus") {
                            partner.wrappedValue.pensions.append(RetirementIncome(name: "Pension", annual: 0, fromAge: 65))
                        }
                    }
                    PensionRows(pensions: partner.pensions)
                }
                Text("Mark the accounts that are theirs in Settings, and their pay and other income in Scheduled: what comes out of them, and that income, goes on their return. The plan still runs to your age.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                HStack {
                    LinkButton(title: "Remove \(name)") { plan.partner = nil; plan.splitPension = nil }
                    Text("Accounts and income marked theirs count as yours again.").font(Typo.secondary).foregroundStyle(Palette.faint)
                }
            } else {
                Text("A spouse or common-law partner: their CPP, OAS and pensions, and the accounts and income that are theirs, each taxed on their own return, with pension income split between you when it lowers your tax.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                LinkButton(title: "Add a partner", systemImage: "plus") {
                    plan.partner = Partner(name: "", birth: plan.birth)
                }
            }
        }
    }
}

// MARK: - Selling your home

struct HomeSaleControls: View {
    @Environment(Store.self) private var store
    @Binding var plan: RetirementPlan
    var forecast: RetirementForecast

    var body: some View {
        let data = store.data
        let homes = data.accounts.filter { $0.kind.isAsset }
        VStack(alignment: .leading, spacing: 16) {
            Toggle(isOn: Binding(get: { plan.homeSale != nil }, set: { on in
                plan.homeSale = on ? homes.first.map { HomeSale(homeAccountID: $0.id, age: max(plan.retireAge + 1, 80)) } : nil
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sell my home").font(Typo.bodyMedium)
                    Text(homes.isEmpty
                         ? "Add your home as an asset account in Settings first: its value and growth rate are what it sells for."
                         : "On your birthday at that age: its forecast value, less selling costs and anything left on the mortgage, goes into an account (tax-free, as your main home). The mortgage and the items you pick below stop, and rent starts.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .disabled(homes.isEmpty && plan.homeSale == nil)

            if let hs = plan.homeSale {
                let sale = Binding(get: { plan.homeSale ?? hs }, set: { plan.homeSale = $0 })
                FieldGrid(columns: 3) {
                    Field(label: "Home") {
                        Picker("Home", selection: sale.homeAccountID) {
                            ForEach(homes) { Text($0.name).tag($0.id) }
                        }
                        .menuField(width: 200)
                    }
                    Field(label: "Sell on", hint: "You'll be \(plan.age(on: plan.saleDay(hs)))") {
                        DayPicker(title: "Sell on", day: Binding(get: { plan.saleDay(hs) }, set: { d in
                            var p = plan
                            let day = max(d, store.today.adding(days: 1)), age = p.age(on: day)
                            p.homeSale?.date = day
                            p.homeSale?.age = age
                            plan = p
                        }))
                    }
                    Field(label: "Selling costs", hint: "Commission, legal fees and moving, of the price") {
                        PercentField(value: sale.sellingCosts).frame(width: 90)
                    }
                    Field(label: "Money goes into") {
                        Picker("Money goes into", selection: Binding(get: { data.homeSaleAccount(plan)?.id }, set: { plan.homeSale?.intoAccountID = $0 })) {
                            ForEach(data.accounts.filter { !$0.kind.isAsset && $0.kind != .mortgage && $0.kind != .creditCard && $0.kind != .loan }) {
                                Text($0.name).tag(Optional($0.id))
                            }
                        }
                        .menuField(width: 200)
                    }
                    Field(label: "Rent a month", hint: "In today's dollars, rising with inflation. Leave at 0 for none.") {
                        CentsField(title: "Rent a month", cents: sale.rentMonthly).frame(width: 130)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    GroupLabel(text: "Stops when it's sold")
                    let candidates = data.rules.filter { $0.isActive && $0.direction == .expense }.sorted { $0.name < $1.name }
                    Text("Costs of owning the home: property tax, utilities, home insurance. The mortgage stops on its own.")
                        .font(Typo.secondary).foregroundStyle(Palette.faint)
                    FlowColumns(items: candidates) { r in
                        Toggle(r.name, isOn: Binding(get: { hs.stops.contains(r.id) }, set: { on in
                            plan.homeSale?.stops.removeAll { $0 == r.id }
                            if on { plan.homeSale?.stops.append(r.id) }
                        }))
                        .toggleStyle(.checkbox).font(Typo.body)
                    }
                }

                if let into = data.homeSaleAccount(plan), into.id == data.everydayAccount(plan)?.id, data.extraAccount(plan) == nil {
                    Text("The money would stay in \(into.name) and wouldn't grow. Choose a savings or investment account for it here, or where extra goes under How money moves.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                }
                if let o = forecast.homeSale {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "house.fill").foregroundStyle(Palette.acc)
                        Text("Sold for about \(Money.format(o.price, decimals: false)) in \(o.date.monthYear), less \(Money.format(o.costs, decimals: false)) in costs"
                             + (o.mortgageLeft > 0 ? " and \(Money.format(o.mortgageLeft, decimals: false)) left on the mortgage" : "")
                             + ": \(Money.format(o.proceeds, decimals: false)) into \(o.intoAccountID.flatMap(data.account)?.name ?? "savings") (\(Money.format(o.proceedsToday, decimals: false)) in today's dollars), with \(forecast.scenario.label.lowercased()) growth. It's added to your savings at \(plan.age(on: o.date))."
                             + (hs.rentMonthly > 0 ? " Rent of \(Money.format(hs.rentMonthly, decimals: false)) a month in today's dollars starts the month after, as part of what you spend." : ""))
                            .font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accSoft))
                }
            }
        }
    }
}

/// Items laid out in three columns, for a list of checkboxes.
struct FlowColumns<Item: Identifiable, Content: View>: View {
    var items: [Item]
    @ViewBuilder var content: (Item) -> Content
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 6) {
            ForEach(items) { content($0) }
        }
        .frame(maxWidth: 720, alignment: .leading)
    }
}
