import Foundation
import FinanceCore

/// One forecast: nothing is replaced when you stop working. Every recurring item runs by its own dates.
struct OneForecastChecks {
    let today = Day(2026, 12, 5)
    let base = AutoPlanChecks()

    /// The timeline shows the same items as Recurring, by their own dates.
    func timeline() {
        var (d, chq, _, _, _) = base.household(monthly: 100_000)
        let house = Account(name: "House", kind: .asset, balance: 40_000_000, balanceDate: today)
        d.accounts.append(house)
        d.rules.append(RecurringRule(name: "Cleaning", direction: .expense, amount: .fixed(10_000),
                                     schedule: Schedule(.monthly(.day(5)), start: today, end: .on(Day(2033, 5, 31))), accountID: chq))
        d.rules.append(RecurringRule(name: "Power", direction: .expense, amount: .fixed(15_000), schedule: Schedule(.monthly(.day(6)), start: today), accountID: chq))
        var hs = HomeSale(homeAccountID: house.id, age: 75, stops: d.rules.filter { ["Cleaning", "Power"].contains($0.name) }.map(\.id))
        hs.date = Day(2044, 6, 15)
        d.retirement?.homeSale = hs
        // With no end date, it runs for the rest of the plan.
        d.rules[d.rules.firstIndex { $0.name == "Groceries" }!].schedule.end = .never
        let (plan, p, f) = base.run(d)
        expect(plan.saleDay(plan.homeSale!) == Day(2044, 6, 15) && f.homeSale?.date == Day(2044, 6, 15), "sold on its date, not a birthday")
        let bars = d.retirementTimeline(plan, today: today, forecast: f, projection: p)
        func bar(_ n: String) -> TimelineBar? { bars.first { $0.name == n } }
        expect(bar("Cleaning")?.to == Day(2033, 5, 31) && bar("Cleaning")?.endAges != nil, "its own end date wins over the sale")
        expect(bar("Power")?.to == Day(2044, 6, 14) && bar("Power")?.endAges == nil && bar("Power")?.note == "Until the home's sold")
        expect(bar("Groceries")?.noEnd == true && bar("Power")?.noEnd == false && bar("Car lease")?.noEnd == false)
        expect(d.openEndedExpenses(plan).map(\.name).sorted() == ["Groceries", "Gym"], "\(d.openEndedExpenses(plan).map(\.name))")
        expect(bar("Salary")?.income == true && bar("Power")?.income == false)
        let transfers = Set(d.rules.filter { $0.direction == .transfer }.map(\.id))
        expect(!bars.contains { $0.ruleID.map(transfers.contains) ?? false }, "transfers are drawn on the account lanes: \(bars.map(\.name))")
        // Saying it's for life settles it.
        let i = d.rules.firstIndex { $0.name == "Groceries" }!
        d.rules[i].runsForLife = true
        expect(d.openEndedExpenses(plan).map(\.name) == ["Gym"])
    }

    /// CPP from the statement's three figures, and the two helpers.
    func pensionsAndHelpers() {
        var (d, chq, _, _, _) = base.household(monthly: 100_000)
        // Two jobs, neither the main one: your jobs end when the later one does.
        let side = RecurringRule(name: "Side job", direction: .income, amount: .fixed(50_000),
                                 schedule: Schedule(.monthly(.day(20)), start: today, end: .on(Day(2028, 6, 30))), accountID: chq)
        d.rules.append(side)
        d.payroll = PayrollProfile(employer: "Side", ruleID: side.id)
        d.addJob(PayrollProfile(employer: "Work", ruleID: d.rules.first { $0.name == "Salary" }!.id))
        expect(d.lastDayOfWork == Day(2029, 12, 31) && d.jobsEnd(today: today) == Day(2030, 1, 1))
        d.retirement?.cppAt65 = 1_440_000
        d.retirement?.cppMonthlyAt60 = 78_000
        d.retirement?.cppMonthlyAt70 = 173_000
        func cpp(_ start: Int) -> Double {
            d.retirement?.cppStartAge = start
            return d.retirementBenefits(d.resolvedRetirement!, today: today).cpp(start)
        }
        expect(cpp(60) == 9_360 && cpp(65) == 14_400 && cpp(70) == 20_760, "\(cpp(60)) \(cpp(65)) \(cpp(70))")
        expect(abs(cpp(62) - (9_360 + (14_400 - 9_360) * 2 / 5)) < 0.01 && abs(cpp(68) - (14_400 + (20_760 - 14_400) * 3 / 5)) < 0.01, "between them")
        d.retirement?.cppMonthlyAt70 = nil
        expect(abs(cpp(60) - 14_400 * 0.64) < 0.01, "without all three, the usual 0.6% a month")
        // The most you can spend is an expense you could add; the earliest your jobs can end moves every job.
        let room = d.roomToSpend(today: today, scenario: .expected)
        expect(room != nil && room! % 5_000 == 0, "\(String(describing: room))")
        if let room, room > 0, let r = d.extraSpending(room, plan: d.resolvedRetirement!, today: today) {
            expect(r.schedule.start == Day(2030, 1, 1) && r.direction == .expense, "from the day your jobs end")
            var more = d
            more.rules.append(r)
            expect(more.moneyLasts(today: today, scenario: .expected) == true)
            var tooMuch = d
            tooMuch.rules.append(d.extraSpending(room + 10_000, plan: d.resolvedRetirement!, today: today)!)
            expect(tooMuch.moneyLasts(today: today, scenario: .expected) == false, "and no more than that")
        }
        var early = d
        expect(early.endJobs(byAge: 59).sorted() == ["Salary"] && early.rules.first { $0.name == "Salary" }?.schedule.end == .on(Day(2028, 12, 31))
               && early.rules.first { $0.name == "Side job" }?.schedule.end == .on(Day(2028, 6, 30)), "only the jobs that ran later move")
    }

    /// The demo household comes as one forecast.
    func demo() {
        let d = Demo.make(today: today)
        let (plan, p, f) = base.run(d)
        expect(f.runsOut == nil && f.leftAtEnd > 0, "lasts with expected returns: \(f.leftAtEnd)")
        expect(p.items.contains { $0.source == .budget && $0.date >= Day(2060, 1, 1) }, "day-to-day spending carries on")
        let asNeeded = Set(d.rules.filter { $0.asNeeded == true }.map(\.id))
        func moved(_ it: ProjectedItem) -> Bool { if case .rule(let id) = it.source { asNeeded.contains(id) } else { false } }
        expect(p.items.contains { moved($0) && $0.date < Day(2030, 1, 1) }, "extra is put away while working")
        // A shorter forecast shows the same moves as the long one.
        let short = ProjectionEngine.project(d, today: today, months: 12)
        let end = today.adding(months: 10)
        func moves(_ x: Projection) -> [String] { x.items.filter { ($0.source.retirement != nil || moved($0)) && $0.date <= end }.map { "\($0.id) \($0.amount)" } }
        expect(moves(short) == moves(p) && !moves(short).isEmpty, "the calendar and Retirement agree")
    }
}

extension OneForecastChecks: CheckList {
    static var checks: [Check] {
        [
            ("timeline", { OneForecastChecks().timeline() }),
            ("pensionsAndHelpers", { OneForecastChecks().pensionsAndHelpers() }),
            ("demo", { OneForecastChecks().demo() }),
        ]
    }
}
