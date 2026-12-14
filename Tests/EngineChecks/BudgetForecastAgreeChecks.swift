import Foundation
import FinanceCore

/// The Budget and the forecast agree on a month's day-to-day plans: which categories share the plan above them, when
/// a $0 plan is on purpose, and what counts as day-to-day scheduled (a payment with no category does; money moved into
/// savings doesn't). The rule has homes in `BudgetMonth.envelopes` over the categories `BudgetEngine.groups` builds,
/// which the forecast's later months use too (`BudgetEngine.dayToDayPlans`), and in the plan sheet's estimate line
/// (`BudgetSheets.swift`). These write down how they agree today, so the next change to one can tell what it moved.
/// Made-up households only.
///
/// How they're compared, for each month the forecast covers: the Budget's month (`BudgetEngine.month`) is worked into
/// what the forecast should spend of each plan, by the forecast's own arithmetic, and set beside what the forecast's
/// "Budget: day to day" items do spend, line by line (`Spends`). So what's compared is what each side starts from:
/// the plans, who shares them, the amounts, and what's scheduled day to day in and outside them.
///
/// Left out, on purpose:
/// - Plans rising with inflation. The forecast grows them only from a year out (whole years since this month), and
///   these forecasts cover four months, so every plan is at its own amount. The spending estimate is a fixed amount
///   that isn't set to rise, so it comes to the same each month.
/// - Spending at your pace. That needs a week of the month gone by and spending ahead of plan; today is the 4th and
///   nothing is spent day to day, and each check says so (`paceExtra == 0`).
///
/// Not reached: the plan sheet's line (`BudgetSheets.estimateLine`) is in the app target, which these checks can't
/// reach. Its "planned at nothing on purpose" is the forecast's month-level test with the plan being typed counted in.
///
/// Rules already pinned elsewhere, so not copied here: each month's own plans and a month planned at nothing
/// (`BudgetForecastChecks.eachMonthsOwnPlans`), what's not planned yet (`NotPlannedYetChecks`), a payment with no
/// category on this month's Budget (`NoCategoryScheduledChecks`).
struct BudgetForecastAgreeChecks {
    /// The 4th: under a week into the month, so the forecast never spends at your pace.
    let today = Day(2026, 12, 4)
    let dec = Day(2026, 12, 1), jan = Day(2027, 1, 1), feb = Day(2027, 2, 1), mar = Day(2027, 3, 1)
    var months: [Day] { [dec, jan, feb, mar] }

    struct Household {
        var data: AppData
        var household, groceries, takeout, pharmacy, fun, kids, classes: UUID
        var estimate, parking, toSavings, swim: UUID
    }

    /// Household ($800, planned as a whole: Groceries, Takeout and Pharmacy inside it have no plan of their own, and
    /// Takeout is planned at $0 for January on purpose), Fun ($200) and Kids ($300, with Classes inside it). A $1,500
    /// spending estimate with no category, $60 parking with no category, $500 a month into savings filed under
    /// Groceries, and two $40 takeout nights, January 16 and February 16. With `classes`, $180 swim classes on the
    /// 3rd under Classes: from January, or (`termOnly`) all year at $180 from January through June and $0 the rest.
    func household(classes: Bool = false, termOnly: Bool = false) -> Household {
        let start = Day(2026, 9, 1)
        let chq = Account(name: "Chequing", kind: .chequing, balance: 900_000, balanceDate: today)
        let sav = Account(name: "Savings", kind: .savings, balance: 500_000, balanceDate: today)
        var d = AppData(accounts: [chq, sav], categories: [
            FinanceCore.Category(name: "Household", group: "Household", monthlyBudget: 80_000),
            FinanceCore.Category(name: "Fun", group: "Fun", monthlyBudget: 20_000),
            FinanceCore.Category(name: "Kids", group: "Kids", monthlyBudget: 30_000),
            FinanceCore.Category(name: "Salary", group: "Salary", isIncome: true)])
        func id(_ n: String) -> UUID { d.categories.first { $0.name == n }!.id }
        let groceries = d.addCategory(name: "Groceries", under: id("Household"))!
        let takeout = d.addCategory(name: "Takeout", under: id("Household"))!
        let pharmacy = d.addCategory(name: "Pharmacy", under: id("Household"))!
        let classesID = d.addCategory(name: "Classes", under: id("Kids"))!
        d.setPlan(takeout, to: 0, month: jan, onlyThisMonth: true)
        func monthly(_ day: Int, from: Day = start) -> Schedule { Schedule(.monthly(.day(day)), start: from) }
        let pay = RecurringRule(name: "Pay", direction: .income, amount: .fixed(400_000), schedule: monthly(15),
                                accountID: chq.id, categoryID: id("Salary"))
        let estimate = RecurringRule(name: "Everyday spending", direction: .expense, amount: .fixed(150_000),
                                     schedule: monthly(1), accountID: chq.id, isEstimate: true)
        let parking = RecurringRule(name: "Parking", direction: .expense, amount: .fixed(6_000), schedule: monthly(10),
                                    accountID: chq.id)
        let toSavings = RecurringRule(name: "To savings", direction: .transfer, amount: .fixed(50_000), schedule: monthly(20),
                                      accountID: chq.id, toAccountID: sav.id, categoryID: groceries)
        // On two dates, not a repeating payment, so Takeout stays day to day.
        let nights = RecurringRule(name: "Takeout night", direction: .expense, amount: .fixed(4_000),
                                   schedule: Schedule(.dates([Day(2027, 1, 16), Day(2027, 2, 16)]), start: start),
                                   accountID: chq.id, categoryID: takeout)
        let swim = RecurringRule(name: "Swim classes", direction: .expense,
                                 amount: termOnly ? .seasonal([SeasonPeriod(1, 6, 18_000), SeasonPeriod(7, 12, 0)]) : .fixed(18_000),
                                 schedule: monthly(3, from: termOnly ? start : jan), accountID: chq.id, categoryID: classesID)
        d.rules = [pay, estimate, parking, toSavings, nights] + (classes ? [swim] : [])
        return Household(data: d, household: id("Household"), groceries: groceries, takeout: takeout, pharmacy: pharmacy,
                         fun: id("Fun"), kids: id("Kids"), classes: classesID, estimate: estimate.id, parking: parking.id,
                         toSavings: toSavings.id, swim: swim.id)
    }

    func forecast(_ d: AppData, months: Int = 4) -> Projection { ProjectionEngine.project(d, today: today, months: months) }
    func budget(_ d: AppData, _ p: Projection, _ m: Day) -> BudgetMonth { BudgetEngine.month(d, projection: p, month: m) }

    // MARK: - The two sides

    /// What's spent of each day-to-day plan in a month, by the category the plan is set on, and what's not planned yet.
    struct Spends: Equatable {
        var plans: [UUID: Cents] = [:]
        var notPlanned: Cents = 0
    }

    /// What the forecast spends: its "Budget: day to day" items for the month, by line. Each week's item is dated by
    /// the week it's for (`nominal`), which is in the month.
    func forecastSpends(_ p: Projection, _ m: Day) -> Spends {
        var s = Spends()
        for it in p.items where it.source == .budget && it.nominal.firstOfMonth == m {
            for l in it.lines ?? [] {
                if let c = l.categoryID { s.plans[c, default: 0] += l.amount }
                else if l.name == "Not planned yet" { s.notPlanned += l.amount }
                else { expect(false, "a line that isn't a plan or not planned yet: \(l.name)") }
            }
        }
        return s
    }

    /// What the forecast should spend, by the Budget's month `m`: each plan's own envelope, at what's left of it, and
    /// what the plans don't cover of the estimate, less what's spent and scheduled day to day outside them. The same
    /// arithmetic as `budgetSpending`, from the Budget's figures.
    func budgetSpends(_ b: BudgetMonth, estimate: Cents) -> Spends {
        let plans = b.envelopes.filter { $0.planned > 0 }
        let planned = plans.reduce(0) { $0 + $1.planned }
        let inPlans = plans.reduce(0) { $0 + min(max($1.spent + $1.scheduled, 0), $1.planned) }
        let outside = max(b.dayToDaySpent + b.dayToDayScheduled - inPlans, 0)
        return Spends(plans: Dictionary(uniqueKeysWithValues: plans.compactMap { $0.left > 0 ? ($0.id, $0.left) : nil }),
                      notPlanned: planned > 0 ? max(max(estimate - planned, 0) - outside, 0) : 0)
    }

    /// Where the two sides part, month by month (December to March unless `months` says), in words:
    /// "2027-01-01 Kids: Budget 30000, forecast 12000".
    func differences(_ d: AppData, _ p: Projection, months: [Day]? = nil) -> [String] {
        guard let s = p.budgetSpending else { return ["the forecast doesn't follow the budget"] }
        expect(s.paceExtra == 0, "nothing here spends at your pace: \(s.paceExtra)")
        func name(_ id: UUID) -> String { d.category(id)?.name ?? "\(id)" }
        var out: [String] = []
        for m in months ?? self.months {
            let want = budgetSpends(budget(d, p, m), estimate: s.estimatePerMonth), got = forecastSpends(p, m)
            for c in Set(want.plans.keys).union(got.plans.keys).sorted(by: { name($0) < name($1) })
            where want.plans[c] != got.plans[c] {
                out.append("\(m) \(name(c)): Budget \(want.plans[c] ?? 0), forecast \(got.plans[c] ?? 0)")
            }
            if want.notPlanned != got.notPlanned {
                out.append("\(m) not planned yet: Budget \(want.notPlanned), forecast \(got.notPlanned)")
            }
        }
        return out
    }

    // MARK: - Checks

    /// This month the forecast starts from the Budget's own month: the same plans, the same day-to-day categories, and
    /// what's left of each plan.
    func thisMonth() {
        let h = household()
        let p = forecast(h.data), b = budget(h.data, p, dec)
        guard let s = p.budgetSpending else { return expect(false, "the plans run the forecast") }
        expect(s.plannedThisMonth == b.dayToDayPlanned && s.plannedThisMonth == 130_000, "\(s.plannedThisMonth) \(b.dayToDayPlanned)")
        expect(Set(s.dayToDayCategories) == Set(b.allNodes.filter { $0.kind == .dayToDay }.map(\.id)), "the same day-to-day categories")
        // Household, Fun and Kids in full; $200 of the estimate not planned, less the $60 parking.
        let got = forecastSpends(p, dec)
        expect(got == Spends(plans: [h.household: 80_000, h.fun: 20_000, h.kids: 30_000], notPlanned: 14_000), "\(got)")
        expect(differences(h.data, p).isEmpty, "\(differences(h.data, p))")
    }

    /// Each later month the forecast works its own plans out, and they come to the Budget's for that month.
    func laterMonths() {
        let h = household()
        let p = forecast(h.data)
        expect(differences(h.data, p).isEmpty, "\(differences(h.data, p))")
        // Every month has plans, so the estimate isn't forecast in any of them.
        expect(p.budgetSpending?.firstMonthWithoutPlans == nil && !p.items.contains { $0.source == .rule(h.estimate) })
    }

    /// Categories with no plan of their own share the plan above them on both sides: February's $40 takeout night,
    /// filed under Takeout, comes off Household's $800.
    func groupSharesOnePlan() {
        let h = household()
        let p = forecast(h.data), b = budget(h.data, p, feb)
        let plan = b.envelopes.first { $0.id == h.household }
        expect(plan?.categories == [h.household, h.groceries, h.takeout, h.pharmacy] && plan?.planned == 80_000
               && plan?.scheduled == 4_000, "\(String(describing: plan))")
        expect(!b.envelopes.contains { [h.groceries, h.takeout, h.pharmacy].contains($0.id) }, "no rows of their own")
        expect(forecastSpends(p, feb).plans[h.household] == 76_000, "\(forecastSpends(p, feb))")
    }

    /// Takeout planned at $0 for January on purpose keeps a plan of its own on both sides, so January's takeout night
    /// isn't taken out of Household's plan: it's spending outside the plans, and comes off what's not planned yet.
    func zeroOnPurposeKeepsItsOwnRow() {
        let h = household()
        let p = forecast(h.data), b = budget(h.data, p, jan)
        let own = b.envelopes.first { $0.id == h.takeout }
        expect(own?.inBudget == true && own?.planned == 0 && own?.categories == [h.takeout] && own?.scheduled == 4_000,
               "\(String(describing: own))")
        expect(b.envelopes.first { $0.id == h.household }?.categories == [h.household, h.groceries, h.pharmacy])
        // $200 not planned, less the $60 parking and the $40 night.
        let got = forecastSpends(p, jan)
        expect(got.plans[h.household] == 80_000 && got.plans[h.takeout] == nil && got.notPlanned == 10_000, "\(got)")
        expect(differences(h.data, p).isEmpty, "\(differences(h.data, p))")
    }

    /// A whole month planned at nothing on purpose (February, each plan set to $0 for that month) is a plan on both
    /// sides: the Budget lists $0 plans, and the forecast spends nothing, not the estimate. Plans taken away from March
    /// on aren't on purpose: the Budget lists none, and the forecast spends the estimate itself.
    func monthAtNothingOnPurpose() {
        var h = household()
        for c in [h.household, h.fun, h.kids] { h.data.setPlan(c, to: 0, month: feb, onlyThisMonth: true) }
        for c in [h.household, h.fun, h.kids] { h.data.setPlan(c, to: 0, month: mar, onlyThisMonth: false) }
        let p = forecast(h.data)
        let f = budget(h.data, p, feb), m = budget(h.data, p, mar)
        expect(f.dayToDayPlanned == 0 && Set(f.inBudget.map(\.id)) == [h.household, h.fun, h.kids], "\(f.inBudget.map(\.id))")
        expect(forecastSpends(p, feb) == Spends() && !p.items.contains { $0.source == .rule(h.estimate) && $0.date.firstOfMonth == feb },
               "February spends nothing")
        expect(m.dayToDayPlanned == 0 && m.inBudget.isEmpty, "\(m.inBudget.map(\.id))")
        expect(p.budgetSpending?.firstMonthWithoutPlans == mar && forecastSpends(p, mar) == Spends()
               && p.items.contains { $0.source == .rule(h.estimate) && $0.date.firstOfMonth == mar }, "March spends the estimate")
        // December and January keep their plans, and agree; February and March have none to spend on either side.
        expect(differences(h.data, p).isEmpty, "\(differences(h.data, p))")
    }

    /// A scheduled payment with no category counts as day to day on both sides: the $60 parking is in the Budget's
    /// day-to-day scheduled each month, and the forecast spends $60 less of what's not planned yet for it.
    func noCategoryCounts() {
        let h = household()
        var none = h.data
        none.rules.removeAll { $0.id == h.parking }
        let p = forecast(h.data), q = forecast(none)
        for m in months {
            let with = budget(h.data, p, m), without = budget(none, q, m)
            expect(with.uncategorizedScheduled == 6_000 && with.dayToDayScheduled - without.dayToDayScheduled == 6_000,
                   "\(m): \(with.uncategorizedScheduled), \(without.dayToDayScheduled) to \(with.dayToDayScheduled)")
            expect(forecastSpends(q, m).notPlanned - forecastSpends(p, m).notPlanned == 6_000,
                   "\(m): \(forecastSpends(q, m).notPlanned) to \(forecastSpends(p, m).notPlanned)")
        }
        expect(differences(none, q).isEmpty, "\(differences(none, q))")
    }

    /// Money moved into savings isn't day-to-day spending on either side, whatever it's filed under: the $500 a month
    /// filed under Groceries is set aside on the Budget and comes off nothing in the forecast.
    func savingsIsNotDayToDay() {
        let h = household()
        var none = h.data
        none.rules.removeAll { $0.id == h.toSavings }
        let p = forecast(h.data), q = forecast(none)
        for m in months {
            let b = budget(h.data, p, m)
            expect(b.savingsTotal == 50_000 && b.dayToDayScheduled == budget(none, q, m).dayToDayScheduled
                   && b.allNodes.first { $0.id == h.groceries }?.ownScheduled == 0, "\(m): \(b.savingsTotal) \(b.dayToDayScheduled)")
            expect(forecastSpends(p, m) == forecastSpends(q, m), "\(m): \(forecastSpends(p, m))")
        }
    }

    /// Classes from January make Classes Bills and fixed on both sides, so they agree. That's from December already,
    /// before the first class: the Budget counts a repeating payment that hasn't started yet when it decides a
    /// category's kind (`AppData.regularMonthly`).
    func classesFromJanuaryAgree() {
        let h = household(classes: true)
        let p = forecast(h.data)
        for m in months {
            expect(budget(h.data, p, m).allNodes.first { $0.id == h.classes }?.kind == .fixed, "\(m)")
        }
        expect(budget(h.data, p, jan).envelopes.first { $0.id == h.kids }?.categories == [h.kids])
        expect(differences(h.data, p).isEmpty, "\(differences(h.data, p))")
    }

    /// #168: each later month is planned with its own kinds on both sides. Classes that cost $180 from January through
    /// June and nothing the rest of the year are day to day in December, sharing Kids' $300, and Bills and fixed from
    /// January. So January's Kids and Classes come to $480 on both sides: Kids' $300 for Kids alone, and the class.
    func kindsByMonth() {
        let h = household(classes: true, termOnly: true)
        let p = forecast(h.data)
        let dec = budget(h.data, p, self.dec), jan = budget(h.data, p, self.jan)
        expect(dec.allNodes.first { $0.id == h.classes }?.kind == .dayToDay, "day to day in December")
        expect(jan.allNodes.first { $0.id == h.classes }?.kind == .fixed, "Bills and fixed in January")
        expect(jan.envelopes.first { $0.id == h.kids }?.categories == [h.kids], "January's Kids plan is for Kids alone")
        let kids = jan.allNodes.first { $0.id == h.kids }
        expect(kids?.planned == 48_000 && kids?.ownPlanned == 30_000, "the Budget: \(String(describing: kids?.planned))")
        let swim = p.items.filter { $0.source == .rule(h.swim) && $0.date.firstOfMonth == self.jan }.reduce(0) { $0 - $1.amount }
        let kidsPlan = forecastSpends(p, self.jan).plans[h.kids] ?? 0
        expect(swim == 18_000 && kidsPlan == 30_000, "the forecast: Kids \(kidsPlan), the class \(swim)")
        expect(differences(h.data, p).isEmpty, "\(differences(h.data, p))")
    }

    /// The kids' household with Classes planned at $200 on its own, $180 classes in December only (monthly, $0 the rest
    /// of the year) and a $100 monthly spending estimate filed under Classes. Classes is Bills and fixed in December, so
    /// the plans don't replace the estimate, and day to day from January.
    func keptEstimateHousehold() -> Household {
        var h = household()
        h.data.setPlan(h.classes, to: 20_000, month: dec, onlyThisMonth: false)
        let chq = h.data.accounts[0].id, start = Day(2026, 9, 1)
        let december = SeasonPeriod(12, 12, 18_000), rest = SeasonPeriod(1, 11, 0)
        h.data.rules += [
            RecurringRule(name: "Holiday classes", direction: .expense, amount: .seasonal([rest, december]),
                          schedule: Schedule(.monthly(.day(10)), start: start), accountID: chq, categoryID: h.classes),
            RecurringRule(name: "Class extras", direction: .expense, amount: .fixed(10_000),
                          schedule: Schedule(.monthly(.day(1)), start: start), accountID: chq, categoryID: h.classes,
                          isEstimate: true)]
        return h
    }

    /// An estimate the plans don't replace stays in the forecast, and a later month's plan spends only what it leaves:
    /// January's Classes plan of $200 has the $100 estimate scheduled against it, so both sides spend $100 more.
    func keptEstimateComesOffItsPlan() {
        let h = keptEstimateHousehold()
        let p = forecast(h.data)
        let dec = budget(h.data, p, self.dec), jan = budget(h.data, p, self.jan)
        expect(dec.allNodes.first { $0.id == h.classes }?.kind == .fixed, "Bills and fixed in December")
        let plan = jan.envelopes.first { $0.id == h.classes }
        expect(plan?.planned == 20_000 && plan?.scheduled == 10_000, "the Budget: \(String(describing: plan))")
        let extras = p.items.filter { $0.name == "Class extras" && $0.date.firstOfMonth == self.jan }.reduce(0) { $0 - $1.amount }
        let classes = forecastSpends(p, self.jan).plans[h.classes] ?? 0
        expect(extras == 10_000 && classes == 10_000, "the forecast: the estimate \(extras), the plan \(classes)")
        expect(differences(h.data, p).isEmpty, "\(differences(h.data, p))")
    }

    /// For every later month an 11-month forecast covers in full (plans don't rise with inflation yet), what it spends of
    /// each plan is what that month's Budget has left of it, and what's not planned yet agrees too: with classes from
    /// January, with classes for the school term only (kinds that change in January and again in July), with neither, and
    /// with an estimate the plans don't replace (`keptEstimateHousehold`).
    func everyMonthsPlansAreTheBudgets() {
        let later = (1...10).map { dec.adding(months: $0) }
        for (name, h) in [("no classes", household()), ("classes", household(classes: true)),
                          ("term only", household(classes: true, termOnly: true)), ("kept estimate", keptEstimateHousehold())] {
            let p = forecast(h.data, months: 11)
            expect(differences(h.data, p, months: later).isEmpty, "\(name): \(differences(h.data, p, months: later))")
        }
    }
}

extension BudgetForecastAgreeChecks: CheckList {
    static var checks: [Check] {
        [
            ("thisMonth", { BudgetForecastAgreeChecks().thisMonth() }),
            ("laterMonths", { BudgetForecastAgreeChecks().laterMonths() }),
            ("groupSharesOnePlan", { BudgetForecastAgreeChecks().groupSharesOnePlan() }),
            ("zeroOnPurposeKeepsItsOwnRow", { BudgetForecastAgreeChecks().zeroOnPurposeKeepsItsOwnRow() }),
            ("monthAtNothingOnPurpose", { BudgetForecastAgreeChecks().monthAtNothingOnPurpose() }),
            ("noCategoryCounts", { BudgetForecastAgreeChecks().noCategoryCounts() }),
            ("savingsIsNotDayToDay", { BudgetForecastAgreeChecks().savingsIsNotDayToDay() }),
            ("classesFromJanuaryAgree", { BudgetForecastAgreeChecks().classesFromJanuaryAgree() }),
            ("kindsByMonth", { BudgetForecastAgreeChecks().kindsByMonth() }),
            ("keptEstimateComesOffItsPlan", { BudgetForecastAgreeChecks().keptEstimateComesOffItsPlan() }),
            ("everyMonthsPlansAreTheBudgets", { BudgetForecastAgreeChecks().everyMonthsPlansAreTheBudgets() }),
        ]
    }
}
