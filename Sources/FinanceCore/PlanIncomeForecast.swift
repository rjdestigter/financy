import Foundation

/// The retirement plan's income in the forecast, CPP, OAS and plan incomes each month, and rent once the home's sold.
public enum PlanIncomeForecast {
    /// The plan's incomes through `through`, paid into the everyday account; none without one.
    public static func items(_ data: AppData, plan: RetirementPlan, today: Day, through: Day) -> [ProjectedItem] {
        guard let into = data.everydayAccount(plan) else { return [] }
        var state = RetirementForecastState(plan: plan, into: into.id)
        return incomes(data, plan: plan, into: into.id, today: today, through: through, state: &state)
    }

    /// Yours, then your partner's, each paid by their own age and on their own return, month by month, and counted
    /// toward each year's income in `state`.
    static func incomes(_ data: AppData, plan: RetirementPlan, into: UUID, today: Day, through: Day,
                        state r: inout RetirementForecastState) -> [ProjectedItem] {
        var items: [ProjectedItem] = []
        let everyone = [data.retirementBenefits(plan, today: today)] + (data.partnerBenefits(plan, today: today).map { [$0] } ?? [])
        let otherIncome = data.categories.first { $0.isIncome && $0.name == "Other income" }?.id
        var m = today.firstOfMonth
        while m <= through {
            // Paid by their age on the day it's paid, in today's dollars, and inflation put back on by exact time.
            // `key`: what the item's id is known by, a benefit's name or a plan income's own id, so no name a
            // plan income is given can be taken for CPP, OAS or rent, or for another income of the same name.
            func pay(_ who: Int, _ key: String, _ kind: ProjectedItem.RetirementKind, _ name: String, _ detail: String,
                     _ amountOn: (Day) -> Double, _ day: Int, _ taxable: Bool, pension: Bool, oas: Bool = false) {
                let date = Day(m.year, m.month, min(day, Day.daysIn(m.year, m.month)))
                guard date >= today, date <= through else { return }
                let yearly = amountOn(date)
                guard yearly > 0 else { return }
                let amount = Cents((yearly * 100 / 12 * r.inflated(date, today)).rounded())
                items.append(ProjectedItem(id: "retire|\(key)|\(who == 1 ? "partner|" : "")\(date)", date: date, nominal: date,
                                           name: who == 1 ? plan.partnerItem(name) : name, detail: detail,
                                           accountID: into, amount: amount, toAccountID: nil, categoryID: otherIncome,
                                           source: .retirement(kind), isEstimate: true, isTransfer: false, isLate: false, movedReason: nil))
                if taxable { r.add(who, date.year, taxed: true) { $0.taxable += amount } }
                if pension { r.add(who, date.year) { $0.pension += amount } }
                if oas { r.add(who, date.year) { $0.oas += amount } }
            }
            for (who, benefits) in everyone.enumerated() {
                let partner = who == 1
                pay(who, "CPP", .cpp(partner: partner), "CPP", "Canada Pension Plan, from your retirement plan",
                    { benefits.cpp(benefits.plan.age(on: $0)) }, 27, true, pension: false)
                pay(who, "OAS", .oas(partner: partner), "OAS", "Old Age Security, from your retirement plan",
                    { benefits.oas(benefits.plan.age(on: $0)) }, 27, true, pension: false, oas: true)
                for pen in benefits.plan.pensions {
                    let kind = ProjectedItem.RetirementKind.planIncome(partner: partner, taxable: pen.taxable, isPension: pen.isPension)
                    pay(who, RetirementForecastState.planIncomeKey(pen.id), kind, pen.name,
                        "Pension, from your retirement plan", { benefits.pension(pen, on: $0) }, 25, pen.taxable, pension: pen.isPension)
                }
            }
            m = m.adding(months: 1)
        }
        return items
    }

    /// Rent each month after the home's sold, rising with inflation, from the everyday account.
    static func rent(_ data: AppData, plan: RetirementPlan, sale: (date: Day, sale: HomeSale), into: UUID, today: Day,
                     through: Day) -> [ProjectedItem] {
        var items: [ProjectedItem] = []
        let rentCat = data.categories.first { !$0.isIncome && $0.name == "Rent" }?.id
        var m = sale.date.firstOfMonth.adding(months: 1)
        while m <= through {
            let f = pow(1 + plan.inflation, Double(today.days(until: m)) / 365.25)
            items.append(ProjectedItem(id: "retire|Rent|\(m)", date: m, nominal: m, name: "Rent",
                                       detail: "After selling your home, from your retirement plan",
                                       accountID: into, amount: -Cents((Double(sale.sale.rentMonthly) * f).rounded()), toAccountID: nil,
                                       categoryID: rentCat, source: .retirement(.rent), isEstimate: true, isTransfer: false,
                                       isLate: false, movedReason: nil))
            m = m.adding(months: 1)
        }
        return items
    }
}

extension RetirementForecastState {
    /// Counts work and other recurring income toward each year's tax. Pay, and take-home pay with no job behind it, is
    /// settled at source, so it only sets the bracket; anything else is taxed in full from the year you retire.
    mutating func countRecurringIncome(_ items: [ProjectedItem], data: AppData) {
        guard let plan else { return }
        let pots = Set(data.retirementAccounts(plan).map(\.id)), jobRules = data.jobRuleIDs
        let takeHome = data.takeHomePayIDs, salary = data.categoryID(role: .salary)
        let owners = Dictionary(data.rules.map { ($0.id, $0.owner) }, uniquingKeysWith: { a, _ in a })
        for it in items where it.amount > 0 && !it.isTransfer && !pots.contains(it.accountID) && !it.comesWithPay {
            guard case .rule(let id) = it.source else { continue }
            let y = it.date.year
            for (who, share) in plan.returns(owners[id] ?? nil) {
                func part(_ c: Cents) -> Cents { share == 1 ? c : Cents((Double(c) * share).rounded()) }
                if jobRules.contains(id), let lines = it.lines, !lines.isEmpty {
                    let gross = part(AppData.payGross(lines, salary: salary))
                    add(who, y) { $0.pay += gross }
                } else if takeHome.contains(id) {
                    add(who, y) { $0.pay += part(it.amount) }
                } else {
                    // Taxed in full from the year you retire (see `settleTax`), so that year is settled even with
                    // nothing else in it: no CPP, OAS, pension or withdrawal yet.
                    add(who, y, taxed: Day(y, 12, 31) >= plan.retireDay) { $0.other += part(it.amount) }
                }
            }
        }
    }
}

/// Working state for retirement income while the forecast runs: each year's taxable income and tax withheld, for the
/// April settle-up, and what has come out of each account.
struct RetirementForecastState {
    var plan: RetirementPlan?
    /// The everyday account, where income lands.
    var into: UUID?
    /// A year's income on one person's return.
    struct Income {
        var taxable: Cents = 0
        var pension: Cents = 0
        var oas: Cents = 0
        /// Other income that nothing's taken off.
        var other: Cents = 0
        /// Pay from a job, before anything's taken off it. Its own tax is taken off each pay.
        var pay: Cents = 0
    }
    /// Each year's income: yours, then your partner's.
    var income: [Int: [Income]] = [:]
    /// Years with retirement income to settle: from the plan's pensions, what's taken out of savings, or other income
    /// once you've retired.
    var taxedYears: Set<Int> = []
    var withheld: [Int: Cents] = [:]
    /// What has come out of each account, against its yearly minimum and maximum.
    var out = MoneyOut()

    init() {}
    init(plan: RetirementPlan, into: UUID) { self.plan = plan; self.into = into }

    /// What a plan income's forecast items are known by in their ids, `retire|pension|<id>|…`: its own id, not its name.
    static func planIncomeKey(_ id: UUID) -> String { "pension|\(id)" }

    /// A year's income for GIS and the provincial supplements, in today's dollars, for each person: income for tax
    /// less OAS, and pay.
    func testIncome(year: Int, today: Day) -> [(net: Double, pay: Double)] {
        let f = inflated(Day(year, 7, 1), today)
        return (income[year] ?? [Income(), Income()]).map { row in
            (Double(row.taxable + row.other + row.pay - row.oas) / 100 / f, Double(row.pay) / 100 / f)
        }
    }

    mutating func add(_ who: Int, _ year: Int, taxed: Bool = false, _ change: (inout Income) -> Void) {
        var row = income[year] ?? [Income(), Income()]
        change(&row[who])
        income[year] = row
        if taxed { taxedYears.insert(year) }
    }

    /// Today's dollars to dollars on a day.
    func inflated(_ d: Day, _ today: Day) -> Double {
        pow(1 + (plan?.inflation ?? 0), max(0, Double(today.days(until: d)) / 365.25))
    }

    /// Counts a withdrawal from `a` on `d` (see `MoneyOut.take`) toward the year's income. From an RRSP, RRIF, LIF or
    /// FHSA it's all income (pension income from 65 for the first three); from investments outside a plan, a quarter of
    /// it, for the growth in them. It goes on its owner's return, half on each for a joint account.
    mutating func count(_ taken: MoneyOut.Taken, from a: Account, on d: Day, plan: RetirementPlan?) {
        guard taken.isWithdrawal, taken.gross > 0, a.taxedShare > 0 else { return }
        let y = d.year, income = a.taxedWithdrawals ? taken.gross : taken.gross / 4
        func part(_ c: Cents, _ share: Double) -> Cents { share == 1 ? c : Cents((Double(c) * share).rounded()) }
        let pension = a.registration?.isPensionIncome == true && plan.map({ $0.age(of: a.holder, on: d) >= 65 }) == true
        for (who, share) in plan?.returns(a.holder) ?? [(0, 1)] {
            add(who, y, taxed: true) { $0.taxable += part(income, share); if pension { $0.pension += part(income, share) } }
        }
        withheld[y, default: 0] += taken.held
    }

    /// A retired year's tax, less what was held back, paid (or refunded) on April 30 of the next year. Nil when the
    /// year had no retirement income, or there's nothing to settle.
    func settleTax(year: Int, data: AppData, today: Day, through: Day) -> ProjectedItem? {
        guard let plan, let into, taxedYears.contains(year) else { return nil }
        let rules = plan.rules
        do {
            let due = Day(year + 1, 4, 30)
            guard due <= through, due >= today else { return nil }
            // Work in today's dollars, as the brackets are, then back.
            let f = inflated(Day(year, 7, 1), today)
            let end = Day(year, 12, 31)
            let rows = income[year] ?? [Income(), Income()]
            // Each person's own return. What's owed is what the rest adds on top of the pay. The pay's own tax came off
            // each pay, and any gap between that and this estimate isn't the withdrawal's doing, so it isn't billed
            // here. In a year before you retire the same goes for other income: the forecast takes it as it's entered
            // in every such year, so taking something out of an RRSP doesn't bring a bill for it.
            let people = (plan.partner == nil ? [0] : [0, 1]).map { who -> RetirementRules.ReturnYear in
                let row = rows[who]
                let pay = Double(row.pay) / 100 / f, other = Double(row.other) / 100 / f
                return RetirementRules.ReturnYear(income: Double(row.taxable) / 100 / f + other + pay,
                                                  pension: Double(row.pension) / 100 / f,
                                                  oas: Double(row.oas) / 100 / f, settled: pay + (end < plan.retireDay ? other : 0),
                                                  age: who == 0 ? plan.age(on: end) : plan.partner!.age(on: end))
            }
            let tables = PayrollTables.year(today.year, data.settings.home)
            let tax = RetirementRules.householdTax(people, split: plan.splitPension != false,
                                                   clawbackFrom: Double(rules.oasClawbackFrom) / 100, in: tables).tax
            let owing = Cents((tax * 100 * f).rounded()) - (withheld[year] ?? 0)
            guard abs(owing) >= 100 else { return nil }
            return ProjectedItem(id: "retire|tax|\(year)", date: due, nominal: due,
                                 name: owing > 0 ? "Income tax owing for \(year)" : "Tax refund for \(year)",
                                 detail: "The year's tax on your income beyond pay from a job, less what was held back, "
                                     + "from your retirement plan",
                                 accountID: into, amount: -owing, toAccountID: nil, categoryID: data.categoryID(role: .incomeTax),
                                 source: .retirement(.tax(year: year)), isEstimate: true, isTransfer: false, isLate: false,
                                 movedReason: nil)
        }
    }
}
