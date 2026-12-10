import Foundation
import FinanceCore

/// Alberta's tax tables for 2026, which these checks' figures were worked out with.
private let ab = PayrollTables.year(2026, .alberta)

struct RetirementTests {
    /// CPP and OAS follow the start-age rules.
    func governmentPensions() {
        expect(abs(RetirementRules.cpp(at65: 10_000, start: 60) - 6_400) < 0.01, "CPP at 60 is 36% less")
        expect(abs(RetirementRules.cpp(at65: 10_000, start: 70) - 14_200) < 0.01, "CPP at 70 is 42% more")
        expect(RetirementRules.oas(age: 64, start: 65, years: 40, full: 9_150) == 0)
        expect(abs(RetirementRules.oas(age: 65, start: 65, years: 40, full: 9_150) - 9_150) < 0.01)
        expect(abs(RetirementRules.oas(age: 70, start: 70, years: 40, full: 9_150) - 9_150 * 1.36) < 0.01, "OAS at 70 is 36% more")
        expect(abs(RetirementRules.oas(age: 75, start: 65, years: 20, full: 9_150) - 9_150 * 0.5 * 1.1) < 0.01, "half for 20 years, 10% more at 75")
        expect(RetirementRules.tax(taxable: 15_000, pensionIncome: 0, age: 66, in: ab) == 0, "low income in retirement pays no tax")
        // The CPP estimate measures pay against the year's YMPE: this year's, or the newest built after that.
        func ympe(_ y: Int) -> Double { RetirementRules.cppEstimate(grossYearly: 50_000, stopWorking: 65, start: 65, year: y, rules: RetirementAssumptions()).ympe }
        expect(ympe(2026) == PayrollTables.year(2026, .alberta).ympe && ympe(2027) == 76_700 && ympe(2031) == 76_700, "\(ympe(2026)) \(ympe(2027))")
        expect(RetirementRules.tax(taxable: 60_000, pensionIncome: 2_000, age: 66, in: ab) < RetirementRules.tax(taxable: 60_000, pensionIncome: 0, age: 60, in: ab))
    }

    /// The demo's plan: savings grow, last to the end and not past it, and more saving or better returns help.
    func demoPlan() {
        let today = Day(2026, 12, 5)
        var d = legacyDemo(today: today)
        d.retirement?.homeSale = nil   // checked on its own below
        guard let plan = d.resolvedRetirement else { expect(false, "demo has a plan"); return }
        func forecast(_ s: RateScenario) -> RetirementForecast {
            let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today), scenario: s)
            return d.retirementForecast(plan, today: today, projection: p, scenario: s)
        }
        let f = forecast(.expected)
        expect(f.currentAge == 39, "age \(f.currentAge)")
        expect(plan.retireDay == Day(2049, 5, 1) && plan.retireAge == 62, "retired from the first withdrawal: \(plan.retireDay)")
        expect(f.pots.count == 3, "pots \(f.pots.map(\.name))")
        expect(f.payrollGaps.isEmpty, "the demo puts its payroll contributions in")
        expect(f.flows.contains { $0.name == "TFSA contribution" } && f.flows.contains { $0.name == "Payroll RRSP contribution" }, "flows \(f.flows.map(\.name))")
        expect(f.atRetirement > f.pots.reduce(0) { $0 + $1.today }, "grows")
        expect(f.pots.allSatisfy { $0.nominalAtRetirement >= $0.atRetirement }, "today's dollars are less than scheduled ones")
        expect(f.years.first?.age == 39 && f.years.last?.age == 92)
        func year(_ a: Int) -> RetirementYear { f.years.first { $0.age == a }! }
        // Withdrawals by period, in today's dollars: $2,600 a month from 62, $2,000 from 65.
        expect(abs(year(63).savings - 2_600 * 12 * 100) < 2_600 * 12, "63: \(year(63).savings)")
        expect(abs(year(66).savings - 2_000 * 12 * 100) < 2_000 * 12, "66: \(year(66).savings)")
        expect(year(50).work > 0 && year(63).work == 0, "work until 62: \(year(50).work), \(year(63).work)")
        expect(year(64).cpp == 0 && year(66).cpp > 0, "CPP from 65")
        expect(year(66).oas == 0 && year(68).oas > 0, "OAS from 67")
        let pen = year(63).pensions, later = year(80).pensions
        expect(pen < Money.cents(6_480) && pen > Money.cents(3_500) && later < pen, "an unindexed pension buys less over time, from now: \(pen)")
        expect(f.retired.allSatisfy { $0.tax >= 0 } && year(63).tax > 0)
        expect(f.steadyMonthly > 100_000, "steady \(f.steadyMonthly)")
        let low = forecast(.conservative), high = forecast(.optimistic)
        expect(low.atRetirement < f.atRetirement && f.atRetirement < high.atRetirement)
        expect((low.accountsEmptyAt ?? 999) <= (f.accountsEmptyAt ?? 999) && (f.accountsEmptyAt ?? 999) <= (high.accountsEmptyAt ?? 999),
               "worse returns empty the accounts sooner: \(String(describing: low.accountsEmptyAt)) \(String(describing: f.accountsEmptyAt))")
        expect(low.leftAtEnd <= f.leftAtEnd && f.leftAtEnd <= high.leftAtEnd, "less left with worse returns")
        expect(low.averageAfterTax <= f.averageAfterTax)
    }

    /// Savings follow the recurring items exactly as Long term does: contributions that start later and stop, a
    /// withdrawal before retiring, and one after it, which the screen's own draw replaces. Nothing counts twice.
    func followsRecurringItems() {
        let today = Day(2026, 12, 5)
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        var rrsp = Account(name: "RRSP", kind: .investment, balance: 1_000_000, balanceDate: today)
        rrsp.registration = .rrsp
        rrsp.interestRate = 0
        d.accounts.append(rrsp)
        func monthly(_ start: Day, _ end: Day?) -> Schedule {
            Schedule(.monthly(.day(1)), start: start, end: end.map { .on($0) } ?? .never)
        }
        // $100 a month for 2028 and 2029, then $200 a month out from 2035, and $300 a month out from 2041.
        d.rules.append(RecurringRule(name: "Save", direction: .transfer, amount: .fixed(10_000), schedule: monthly(Day(2028, 1, 1), Day(2029, 12, 31)),
                                     accountID: chq, toAccountID: rrsp.id))
        d.rules.append(RecurringRule(name: "Early draw", direction: .transfer, amount: .fixed(20_000), schedule: monthly(Day(2035, 1, 1), Day(2035, 12, 31)),
                                     accountID: rrsp.id, toAccountID: chq))
        d.rules.append(RecurringRule(name: "Pension", direction: .transfer, amount: .fixed(30_000), schedule: monthly(Day(2041, 1, 1), nil),
                                     accountID: rrsp.id, toAccountID: chq))
        var plan = RetirementPlan(birth: Day(1975, 6, 15), retireAge: 65, inflation: 0)
        plan.accounts = [rrsp.id]
        let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today))
        let f = d.retirementForecast(plan, today: today, projection: p, scenario: .expected)
        let pot = f.pots[0]
        expect(pot.goingIn == 24 * 10_000, "in \(pot.goingIn)")
        expect(pot.takenOut == 12 * 20_000, "out \(pot.takenOut)")
        expect(pot.nominalAtRetirement == 1_000_000 + 24 * 10_000 - 12 * 20_000, "at retirement \(pot.nominalAtRetirement)")
        expect(pot.atRetirement == pot.nominalAtRetirement, "no inflation, so the same")
        expect(f.flows.map(\.name).sorted() == ["Early draw", "Save"], "flows \(f.flows.map(\.name))")
        expect(f.replacedAfter.map(\.name) == ["Pension"], "after \(f.replacedAfter.map(\.name))")
        // With inflation, the same amount is worth less by then.
        plan.inflation = 0.02
        let g = d.retirementForecast(plan, today: today, projection: p, scenario: .expected)
        expect(g.pots[0].nominalAtRetirement == pot.nominalAtRetirement && g.pots[0].atRetirement < pot.atRetirement)
    }

    /// Drawing on savings in the forecast: accounts in turn, tax held back from RRSP withdrawals, the rest settled in
    /// April, and nothing taken from an account once it's empty.
    func drawdownInTheForecast() {
        let today = Day(2026, 12, 5)
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        var rrsp = Account(name: "RRSP", kind: .investment, balance: 1_000_000, balanceDate: today); rrsp.registration = .rrsp
        var tfsa = Account(name: "TFSA", kind: .investment, balance: 5_000_000, balanceDate: today); tfsa.registration = .tfsa
        rrsp.interestRate = 0; tfsa.interestRate = 0
        d.accounts += [rrsp, tfsa]
        var plan = RetirementPlan(birth: Day(1966, 1, 15), retireAge: 61, inflation: 0)
        plan.drawdown = RetirementDrawdown(periods: [DrawdownPeriod(from: Day(2027, 1, 15), monthly: 300_000)], risesWithInflation: false,
                                           intoAccountID: chq, day: 1)
        d.retirement = plan
        let p = ProjectionEngine.project(d, today: today, months: 24)
        let draws = p.items.filter { $0.source == .retirement && $0.isTransfer }
        // The first draw is Feb 1, 2027 (after the Jan 15 retirement); the RRSP's $10,000 lasts three and a third.
        expect(draws.first?.date == Day(2027, 2, 1), "first \(String(describing: draws.first?.date))")
        let fromRRSP = draws.filter { $0.accountID == rrsp.id }, fromTFSA = draws.filter { $0.accountID == tfsa.id }
        expect(fromRRSP.count == 4 && fromRRSP[0].amount == -270_000, "rrsp \(fromRRSP.map(\.amount))")
        expect(fromRRSP.last?.amount == -90_000, "the last RRSP draw is what's left, less 10%: \(String(describing: fromRRSP.last?.amount))")
        expect(fromTFSA.first?.date == Day(2027, 5, 1) && fromTFSA.first?.amount == -200_000, "the TFSA makes up the rest the same day")
        expect(p.balance(rrsp.id, on: Day(2028, 1, 1)) == 0)
        let held = p.items.filter { $0.name == "Tax held back" }.reduce(0) { $0 + $1.amount }
        expect(held == -100_000, "10% of $10,000: \(held)")
        // 2027: $10,000 of RRSP income is under the basic personal amount, so the $1,000 held back comes back.
        let settle = p.items.first { $0.id == "retire|tax|2027" }
        expect(settle?.date == Day(2028, 4, 30) && settle!.amount == 100_000, "refund \(String(describing: settle?.amount))")
        expect(!p.items.contains { $0.name == "CPP" }, "CPP waits for 65")
        // The cash account gets $3,000 a month in all.
        let into = draws.filter { $0.date == Day(2027, 5, 1) }.reduce(0) { $0 - $1.amount }
        expect(into == 290_000, "May: \(into)")
    }

    /// Jobs end on their own dates and withdrawals follow their periods; nothing hangs on a retirement age. CPP and
    /// OAS start by age, with or without withdrawals. A second job's income counts as work income, and is taxed.
    func jobsAndPeriodsStandAlone() {
        let today = Day(2026, 12, 5)
        var d = legacyDemo(today: today)
        let p = ProjectionEngine.project(d, today: today, months: 12 * 27)
        let payID = d.payroll!.ruleID!
        expect(p.items.contains { $0.source == .rule(payID) && $0.date > Day(2049, 1, 1) }, "paid to the end")
        expect(!p.items.contains { $0.source == .rule(payID) && $0.date > Day(2049, 4, 30) }, "no pay after the last day")
        let draws = p.items.filter { $0.id.hasPrefix("retire|draw|") }
        expect(draws.first?.date == Day(2049, 5, 1), "first draw \(String(describing: draws.first?.date))")
        func month(_ y: Int, _ m: Int) -> Double {
            let held = p.items.filter { $0.id.hasPrefix("retire|held|") && $0.date.year == y && $0.date.month == m }.reduce(0) { $0 - $1.amount }
            let net = draws.filter { $0.date.year == y && $0.date.month == m }.reduce(0) { $0 - $1.amount }
            return Double(net + held) / pow(1.021, Double(today.days(until: Day(y, m, 1))) / 365.25)
        }
        expect(abs(month(2050, 6) - 260_000) < 1_000 && abs(month(2053, 6) - 200_000) < 1_000, "periods: \(month(2050, 6)) \(month(2053, 6))")
        expect(p.items.first { $0.id.hasPrefix("retire|CPP|") }?.date.year == 2052, "CPP at 65")
        // No withdrawals: nothing drawn, CPP still paid, and the day you retire is the day after the job.
        var none = d
        none.retirement!.drawdown = nil
        expect(none.resolvedRetirement!.retireDay == Day(2049, 5, 1))
        let q = ProjectionEngine.project(none, today: today, months: 12 * 27)
        expect(!q.items.contains { $0.id.hasPrefix("retire|draw|") } && q.items.contains { $0.id.hasPrefix("retire|CPP|") })
        // A part-time job from 62 to 67: work income those years, taxed with the rest.
        func forecast(_ data: AppData) -> RetirementForecast {
            let plan = data.resolvedRetirement!
            let p = ProjectionEngine.project(data, today: today, months: data.retirementProjectionMonths(plan, today: today))
            return data.retirementForecast(plan, today: today, projection: p, scenario: .expected)
        }
        let before = forecast(d)
        d.rules.append(RecurringRule(name: "Part-time", direction: .income, amount: .fixed(300_000),
                                     schedule: Schedule(.monthly(.day(1)), start: Day(2049, 5, 1), end: .on(Day(2054, 4, 30))),
                                     accountID: d.accounts.first { $0.kind == .chequing }!.id))
        let after = forecast(d)
        func y(_ f: RetirementForecast, _ a: Int) -> RetirementYear { f.years.first { $0.age == a }! }
        let w = y(after, 64).work - y(before, 64).work
        expect(w > 1_800_000 && w < 3_600_000, "about $36,000 a year, less in today's dollars, at 64: \(w)")
        expect(y(after, 68).work == y(before, 68).work, "ended by 68")
        // (Withdrawals at 64 come from a savings account, which aren't income, so the job's what's taxed.)
        expect(y(after, 64).tax > y(before, 64).tax, "taxed")
        expect(after.workEnds == Day(2054, 4, 30))
        // Asking for far too much: the retirement accounts are emptied, and the years after show what wasn't paid. The money
        // isn't gone, though: it piled up in chequing.
        var greedy = d
        greedy.retirement!.drawdown!.periods = [DrawdownPeriod(from: Day(2049, 5, 1), monthly: 2_000_000)]
        let g = forecast(greedy)
        let out = g.accountsEmptyAt ?? 0
        expect(g.runsOut == nil && g.buildUp != nil && (g.buildUp?.perYear ?? 0) > 10_000_000,
               "it builds up in chequing: \(String(describing: g.buildUp))")
        expect(y(g, out + 1).money == y(g, out + 1).balance + y(g, out + 1).cash && y(g, out + 1).cash > y(g, 63).cash, "counted")
        expect(out > 62 && out < 92, "runs out \(out)")
        expect(y(g, out + 1).short > 1_000_000 && y(g, 63).short == 0 && g.totalShort > 0, "short \(y(g, out + 1).short)")
        expect(y(g, 63).planned == 2_000_000 * 12, "planned \(y(g, 63).planned)")
        expect(before.totalShort == 0 && before.leftAtEnd > 0, "short \(before.totalShort) left \(before.leftAtEnd)")
    }

    /// Each pay puts its RRSP contributions (yours and your employer's) into the chosen account, and stops with the job.
    func payrollRRSPFromPay() {
        let today = Day(2026, 12, 5)
        var d = legacyDemo(today: today)
        let acct = d.payroll!.rrspAccountID!
        d.setLastDayOfWork(Day(2028, 4, 30))
        let stop = Day(2028, 5, 1)
        let p = ProjectionEngine.project(d, today: today, months: 36)
        let c = p.items.filter { $0.id.hasPrefix("payrollRRSP|") }
        let pays = p.items.filter { $0.source == .rule(d.payroll!.ruleID!) && $0.accountID != acct }
        expect(!c.isEmpty && c.count == pays.count, "one per pay: \(c.count) vs \(pays.count)")
        expect(c.allSatisfy { $0.accountID == acct && $0.amount > 0 && $0.date < stop })
        let gross = d.payroll!.gross(on: today)
        let rate = d.payroll!.rrspRate + d.payroll!.employerRRSPRate
        expect(abs(Double(c[0].amount) - Double(gross) * rate) < Double(gross) * rate * 0.1, "about \(rate) of gross: \(c[0].amount)")
        // It counts in the retirement forecast as money going in, and there's no gap notice.
        let plan = d.resolvedRetirement!
        let f = d.retirementForecast(plan, today: today, projection: ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today)), scenario: .expected)
        expect(f.payrollGaps.isEmpty)
        expect(f.flows.contains { $0.accountID == acct && $0.total > 0 }, "a flow into the group RRSP")
        // Turned off, they're gone.
        d.payroll!.rrspAccountID = nil
        expect(!ProjectionEngine.project(d, today: today, months: 12).items.contains { $0.id.hasPrefix("payrollRRSP|") })
    }

    /// Skipping a pay skips the RRSP contribution that comes off it too, and restoring the pay brings it back.
    func skippedPayAddsNoRRSP() {
        let today = Day(2026, 12, 5)
        var d = Demo.make(today: today)
        let before = ProjectionEngine.project(d, today: today, months: 3)
        guard let c = before.items.first(where: { $0.id.hasPrefix("payrollRRSP") && $0.date > today }),
              case .rule(let rule) = c.source else { expect(false, "the demo has a payroll RRSP"); return }
        Manual.skip(rule: rule, nominal: c.nominal, in: &d)
        let p = ProjectionEngine.project(d, today: today, months: 3)
        expect(p.skipped.contains { $0.id == "\(rule)|\(c.nominal)" }, "the pay is skipped")
        let left = p.items.filter { $0.source == .rule(rule) && $0.nominal == c.nominal }
        expect(left.isEmpty, "skipped pay on \(c.nominal) still adds: \(left.map { "\($0.name) \($0.amount)" })")
        expect(p.balance(c.accountID, on: c.date) == before.balance(c.accountID, on: c.date).map { $0 - c.amount },
               "the RRSP is \(Money.format(c.amount)) lower that day")
        Manual.unskip(rule: rule, nominal: c.nominal, in: &d)
        expect(ProjectionEngine.project(d, today: today, months: 3).items.contains { $0.id == c.id }, "restored, it's back")
    }

    /// Raises: forecast pays grow each January after the last statement.
    func yearlyRaises() {
        let today = Day(2026, 12, 5)
        var d = legacyDemo(today: today)
        d.payroll!.yearlyRaise = 0.03
        let pays = d.pays(through: Day(2029, 1, 31)).values.filter { !$0.isStatement }.map(\.pay).sorted { $0.payDate < $1.payDate }
        let dec = pays.last { $0.payDate.year == 2026 }!.gross, jan27 = pays.first { $0.payDate.year == 2027 }!.gross
        let jan29 = pays.first { $0.payDate.year == 2029 }!.gross
        expect(abs(Double(jan27) / Double(dec) - 1.03) < 0.001, "3% in 2027: \(dec) → \(jan27)")
        expect(abs(Double(jan29) / Double(dec) - 1.03 * 1.03 * 1.03) < 0.001, "three raises by 2029: \(jan29)")
        d.payroll!.yearlyRaise = nil
        let flat = d.pays(through: Day(2028, 1, 31)).values.filter { !$0.isStatement && $0.pay.payDate.year == 2028 }.map(\.pay.gross)
        expect(flat.allSatisfy { $0 == dec }, "no raise: the same")
    }

    /// Selling the home: proceeds less costs and mortgage into the account, the home and mortgage go to zero, rent
    /// starts, and the chosen items stop.
    func homeSale() {
        let today = Day(2026, 12, 5)
        var d = legacyDemo(today: today)
        d.retirement!.homeSale!.age = 42   // 2029-04-14, with the mortgage still owing
        let hs = d.retirement!.homeSale!
        let saleDay = Day(2029, 4, 14)
        let p = ProjectionEngine.project(d, today: today, months: 36)
        let sold = p.items.first { $0.name == "Home sold" }, proceeds = p.items.first { $0.name == "Home sale" }
        expect(sold?.date == saleDay && proceeds?.accountID == hs.intoAccountID, "sold \(String(describing: sold?.date))")
        let o = d.homeSaleOutcome(d.resolvedRetirement!, today: today, scenario: p.scenario)!
        expect(o.mortgageLeft > 0, "mortgage left \(o.mortgageLeft)")
        expect(abs(Double(-(sold?.amount ?? 0)) - Double(o.price)) < Double(o.price) * 0.002, "price \(String(describing: sold?.amount)) vs \(o.price)")
        expect(abs((proceeds?.amount ?? 0) - o.proceeds) < o.price / 500, "proceeds \(String(describing: proceeds?.amount)) vs \(o.proceeds)")
        expect(p.balance(hs.homeAccountID, on: saleDay.adding(days: 3)) == 0, "home gone")
        expect(p.balance(d.mortgage!.accountID, on: saleDay.adding(days: 3)) == 0, "mortgage gone")
        expect(!p.items.contains { $0.source == .mortgagePayment && $0.date >= saleDay }, "no mortgage payments after")
        expect(hs.stops.allSatisfy { id in !p.items.contains { $0.source == .rule(id) && $0.date >= saleDay } }, "utilities stop")
        let rent = p.items.filter { $0.name == "Rent" }
        expect(rent.first?.date == Day(2029, 5, 1) && rent.allSatisfy { $0.amount < -380_000 }, "rent from May, inflated: \(String(describing: rent.first?.amount))")
        // The retirement forecast adds the proceeds at the sale age, and charges rent after.
        d.retirement!.homeSale!.age = 82
        let plan = d.resolvedRetirement!
        let f = d.retirementForecast(plan, today: today, projection: ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today)), scenario: .expected)
        var none = d
        none.retirement!.homeSale = nil
        let g = none.retirementForecast(none.resolvedRetirement!, today: today, projection: ProjectionEngine.project(none, today: today, months: none.retirementProjectionMonths(plan, today: today)), scenario: .expected)
        let at83 = f.years.first { $0.age == 83 }!, without83 = g.years.first { $0.age == 83 }!
        expect(at83.balance > without83.balance, "more savings after the sale: \(at83.balance) vs \(without83.balance)")
        expect(abs(at83.rent - 380_000 * 12) < 380_000 * 12 / 50 && f.homeSale != nil, "rent \(at83.rent)")
    }

    /// A deferred pension indexed to part of inflation: worth a little less in today's dollars by the time
    /// it starts, and less each year after; a fully indexed one keeps its value.
    func partlyIndexedPension() {
        var plan = RetirementPlan(birth: Day(1980, 3, 10), retireAge: 65)
        plan.pensions = [RetirementIncome(name: "Partial", annual: 200_000, fromAge: 65, indexed: false, indexShare: 0.6),
                         RetirementIncome(name: "Full", annual: 100_000, fromAge: 65)]
        var d = Seed.blank(today: Day(2026, 12, 5))
        let today = Day(2026, 12, 5)
        d.retirement = plan
        let f = d.retirementForecast(plan, today: today, projection: ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today)), scenario: .expected)
        let at65 = f.years.first { $0.age == 65 }!.pensions - 100_000, at85 = f.years.first { $0.age == 85 }!.pensions - 100_000
        // 18 years at 40% of 2.1% lost: about 0.86.
        expect(at65 > 167_000 && at65 < 176_000, "partly indexed at 65 \(at65)")
        expect(at85 < at65 && at85 > 138_000, "partly indexed at 85 \(at85)")
        expect(f.years.first { $0.age == 64 }!.pensions == 0)
    }

    /// A plan stays in the data file, and an older file without one still opens.
    func savesAndLoads() throws {
        var d = Seed.blank(today: Day(2026, 12, 5))
        d.retirement = RetirementPlan(birth: Day(1980, 6, 1), pensions: [RetirementIncome(name: "DB", annual: 1_000_000, fromAge: 65)])
        let back = try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(d))
        expect(back.retirement == d.retirement)
        d.retirement = nil
        expect(try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(d)).retirement == nil)
    }
}

/// `swift run EngineChecks retirement`: what the Retirement screen will say about the demo.
func retirementReport() {
    let today = Day(2026, 12, 5)
    let d = Demo.make(today: today)
    let plan = d.resolvedRetirement!
    let names = Dictionary(d.accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    for s in RateScenario.allCases {
        let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today), scenario: s)
        let f = d.retirementForecast(plan, today: today, projection: p, scenario: s)
        print(s, f.runsOutAt.map { "runs out at \($0)" } ?? "lasts, with \(f.leftAtEnd / 100) left", "· takes over", f.takeover?.medium ?? "never",
              "· cpp65", f.cppAt65 / 100)
        if s == .expected {
            for y in f.years where [39, 50, 61, 62, 65, 67, 75, 82, 85, 92].contains(y.age) {
                let from = y.taken.filter { $0.value > 0 }.map { "\(names[$0.key] ?? "?") \($0.value / 100)" }.sorted().joined(separator: ", ")
                print("  ", y.age, "spend", y.spending / 100, "work", y.work / 100, "cpp", y.cpp / 100, "oas", y.oas / 100, "pen", y.pensions / 100,
                      "tax", y.tax / 100, "from savings", y.savings / 100, "[\(from)]", "put away", y.putAway / 100, "all", y.money / 100)
            }
        }
    }
    print("most I can spend:", d.mostICanSpend(today: today, scenario: .expected).map { "\($0 / 100) a month more" } ?? "doesn't last at any amount",
          "· earliest stop:", d.earliestStop(today: today, scenario: .expected).map(String.init) ?? "none")
}

/// `swift run EngineChecks audit <data file>`: how long the forecasts take on a real file, and what retirement sees.
func auditReport(_ path: String) {
    guard var d = try? DataFile(url: URL(fileURLWithPath: path)).load() else { print("no file"); return }
    d.migrate()
    guard let plan = d.resolvedRetirement else { print("no plan"); return }
    let today = Day.today()
    let months = d.retirementProjectionMonths(plan, today: today)
    let t0 = Date()
    let p = ProjectionEngine.project(d, today: today, months: months, scenario: d.settings.rateScenario ?? .expected)
    print("projection", months, "months:", Date().timeIntervalSince(t0), "s,", p.items.count, "items")
    let f = d.retirementForecast(plan, today: today, projection: p, scenario: d.settings.rateScenario ?? .expected)
    for pot in f.pots { print(pot.name, "now", pot.today / 100, "in", pot.goingIn / 100, "out", pot.takenOut / 100, "growth", pot.growth / 100,
                              "at retire", pot.nominalAtRetirement / 100, "today's $", pot.atRetirement / 100) }
    for fl in f.flows { print("flow", fl.name, fl.each / 100, "x", fl.count, fl.first, fl.last) }
    for fl in f.replacedAfter { print("after", fl.name, fl.each / 100, fl.first) }
    print("gaps", f.payrollGaps.map { "\($0.name) \($0.perPay / 100)" }, "goal", f.goal / 100, "takeHome", (f.takeHome ?? 0) / 100, "avg", f.averageAfterTax / 100)
    print("retire", plan.retireDay, plan.retireAge, "periods", plan.drawdown?.schedule.map { "\($0.from) \($0.monthly / 100)" } ?? [], "workEnds", String(describing: f.workEnds),
          "accountsEmpty", String(describing: f.accountsEmpty), "runsOut", String(describing: f.runsOut), "steady", f.steadyMonthly / 100)
    print("cash", f.cashAccounts, "belowZero", String(describing: f.cashBelowZero), "buildUp", f.buildUp.map { "\($0.fromAge)-\($0.toAge) \($0.perYear / 100)/yr to \($0.reaches / 100), \($0.monthlyToLevel / 100)/mo" } ?? "none",
          "left", f.leftAtEnd / 100, "peak", f.peak.map { "\($0.age) \($0.money / 100)" } ?? "-")
    for y in f.years where y.age % 5 == 0 || y.age == plan.retireAge {
        print("  ", y.age, "work", y.work / 100, "sav", y.savings / 100, "cpp", y.cpp / 100, "oas", y.oas / 100, "pen", y.pensions / 100, "tax", y.tax / 100, "net", y.afterTax / 100, "bal", y.balance / 100, "cash", y.cash / 100)
    }
    // Everyday accounts at each age, in today's dollars: where rising spending and a second job's pay land.
    let potNames = Set(f.pots.map(\.name))
    let cash = d.accounts.filter { a in [.chequing, .savings].contains(a.kind) && !potNames.contains(a.name) }
    for age in stride(from: plan.age(on: today) + 1, through: plan.lifeExpectancy, by: 5) {
        let day = plan.birthday(age)
        let real = pow(1 + plan.inflation, Double(today.days(until: day)) / 365.25)
        print("   cash at", age, cash.map { "\($0.name) \(Int(Double(p.balance($0.id, on: day) ?? 0) / real / 100))" })
    }

}

