import FinanceCore
import Foundation

/// Money leaving an account in the forecast: what's a withdrawal, what's locked in, and what happens when it runs out.
struct WithdrawalChecks {
    let today = Day(2026, 12, 5)
    let january = Day(2027, 1, 10)

    /// A made-up person of 60 with $10,000 in chequing, one investment, and nothing growing or coming in.
    func household(_ registration: Registration?, _ balance: Cents, plan: Bool = true) -> (data: AppData, chequing: UUID, pot: UUID) {
        var d = Seed.blank(today: today)
        d.accounts[0].balance = 1_000_000
        d.accounts[0].balanceDate = today
        d.accounts[0].interestRate = 0
        if plan {
            var p = RetirementPlan(birth: Day(1966, 1, 1), retireAge: 60, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: 70,
                                   yearsInCanada: 0)
            p.inflation = 0
            p.moves = AutoMoves(cushion: 300_000)
            d.retirement = p
        }
        let chequing = d.accounts[0].id
        let pot = add(to: &d, "Pot", .investment, balance, registration)
        return (d, chequing, pot)
    }

    func add(to d: inout AppData, _ name: String, _ kind: AccountKind, _ balance: Cents, _ registration: Registration? = nil) -> UUID {
        var a = Account(name: name, kind: kind, balance: balance, balanceDate: today)
        a.registration = registration
        a.interestRate = 0
        d.accounts.append(a)
        return a.id
    }

    enum Amount: CaseIterable { case fixed, everything, asNeeded }

    /// Schedules a transfer, or a bill when `to` is nil, and gives its id.
    func schedule(_ d: inout AppData, from: UUID, to: UUID?, _ cents: Cents = 0, _ amount: Amount = .fixed, on day: Day? = nil, monthly: Bool = false) -> UUID {
        let day = day ?? january
        var r = RecurringRule(name: to == nil ? "Bill" : "Transfer", direction: to == nil ? .expense : .transfer, amount: .fixed(cents),
                              schedule: Schedule(monthly ? .monthly(.day(day.day)) : .once(day), start: day), accountID: from, toAccountID: to)
        r.wholeBalance = amount == .everything ? true : nil
        r.asNeeded = amount == .asNeeded ? true : nil
        d.rules.append(r)
        return r.id
    }

    func held(_ p: Projection) -> Cents { -p.items.filter { $0.id.hasPrefix("retire|held|") }.reduce(0) { $0 + $1.amount } }
    func tax(_ gross: Cents) -> Cents { RetirementDrawdown.withholding(gross) }

    /// $5,000 a month out of an investment holding $12,000: two full ones, the $2,000 that's left, then nothing. Taxed
    /// on $12,000, not on every one scheduled. Savings can still go below zero, as that's how the forecast warns.
    func stopsAtZero() {
        for registration in [Registration.rrsp, .tfsa, nil] as [Registration?] {
            var (d, chequing, pot) = household(registration, 1_200_000)
            let rule = schedule(&d, from: pot, to: chequing, 500_000, monthly: true)
            let p = ProjectionEngine.project(d, today: today, months: 12)
            let gross = p.items.filter { $0.source == .rule(rule) }.map { -$0.amount + -(p.items.first { [id = $0.id] in $0.id == "retire|held|\(id)" }?.amount ?? 0) }
            expect(gross == [500_000, 500_000, 200_000], "\(String(describing: registration)): \(gross)")
            expect(p.balance(pot, on: p.through) == 0, "left at \(p.balance(pot, on: p.through) ?? -1)")
            expect((p.balance(chequing, on: Day(2027, 4, 1)) ?? 0) == 2_200_000 - held(p), "chequing has what arrived")
            expect(held(p) == (registration == .rrsp ? 2 * tax(500_000) + tax(200_000) : 0), "held back \(held(p))")
        }
        var (d, chequing, _) = household(nil, 0)
        let savings = add(to: &d, "Savings", .savings, 100_000)
        _ = schedule(&d, from: savings, to: chequing, 75_000, monthly: true)
        let p = ProjectionEngine.project(d, today: today, months: 4)
        expect((p.balance(savings, on: p.through) ?? 0) < 0, "savings is \(p.balance(savings, on: p.through) ?? 0)")
    }

    /// A bill still gets paid when the investment it's paid from can't: from the everyday account, all of it.
    func billElsewhere() {
        var (d, chequing, pot) = household(nil, 120_000)
        let rule = schedule(&d, from: pot, to: nil, 100_000, monthly: true)
        let p = ProjectionEngine.project(d, today: today, months: 4)
        let paid = p.items.filter { $0.source == .rule(rule) }
        expect(paid.count >= 3 && paid.allSatisfy { $0.amount == -100_000 }, "each in full: \(paid.map(\.amount))")
        expect(paid.map(\.accountID) == [pot] + Array(repeating: chequing, count: paid.count - 1), "the first from the investment, then chequing")
        expect(p.balance(pot, on: p.through) == 20_000, "the investment keeps what couldn't cover it")
    }

    /// Money out of an RRSP is a withdrawal wherever it goes: tax is held back and it's that year's income. Into
    /// another account of that kind it isn't.
    func whereverItGoes() {
        for amount in [Amount.fixed, .everything] {
            for (name, kind, registration, owed, isWithdrawal) in [("TFSA", .investment, .tfsa, 0, true), ("Plain", .investment, nil, 0, true),
                                                                   ("Card", .creditCard, nil, -2_500_000, true), ("Loan", .loan, nil, -2_500_000, true),
                                                                   ("RRIF", .investment, .rrif, 0, false), ("RRSP", .investment, .rrsp, 0, false)]
                as [(String, AccountKind, Registration?, Cents, Bool)] {
                var (d, _, pot) = household(.rrsp, 2_000_000)
                let to = add(to: &d, name, kind, owed, registration)
                _ = schedule(&d, from: pot, to: to, 2_000_000, amount)
                let p = ProjectionEngine.project(d, today: today, months: 18)
                let expected = isWithdrawal ? tax(2_000_000) : 0
                expect(held(p) == expected, "\(name), \(amount): held back \(held(p)), not \(expected)")
                expect(p.balance(pot, on: january) == 0, "\(name), \(amount): all of it left")
                if kind != .creditCard { expect(p.balance(to, on: january) == owed + 2_000_000 - expected, "\(name), \(amount): what arrived") }
                let y = d.retirementForecast(d.resolvedRetirement!, today: today, projection: p, scenario: .expected).years.first { $0.year == 2027 }!
                expect((y.tax > 0) == isWithdrawal, "\(name), \(amount): tax for 2027 is \(y.tax)")
            }
        }
        // A bill is paid in full, with the tax taken on top.
        var (d, chequing, pot) = household(.rrsp, 5_000_000)
        let bill = schedule(&d, from: pot, to: nil, 2_000_000)
        let p = ProjectionEngine.project(d, today: today, months: 2)
        expect(p.items.first { $0.source == .rule(bill) }?.amount == -2_000_000 && held(p) > 0, "the bill, and \(held(p)) held back")
        expect(p.balance(pot, on: january) == 3_000_000 - held(p) && p.balance(chequing, on: january) == 1_000_000, "all out of the RRSP")
    }

    /// A LIF's yearly maximum applies wherever the money goes.
    func maximumAnywhere() {
        for amount in [Amount.fixed, .everything] {
            var (d, _, pot) = household(.lif, 10_000_000)
            let plain = add(to: &d, "Plain", .investment, 0)
            _ = schedule(&d, from: pot, to: plain, 10_000_000, amount)
            let p = ProjectionEngine.project(d, today: today, months: 2)
            let out = 10_000_000 - (p.balance(pot, on: january) ?? 0)
            let most = Cents((Double(p.balance(pot, on: Day(2026, 12, 31)) ?? 0) * RetirementRules.lifMaximumFactor(age: 61)).rounded())
            expect(out > 0 && out <= most, "\(amount): \(out) out, at most \(most)")
        }
    }

    /// A loan takes what's left on it and no more, with the tax on top when it's paid from an RRSP.
    func paysOffALoan() {
        var (d, _, pot) = household(.rrsp, 5_000_000)
        let loan = add(to: &d, "Loan", .loan, -1_200_000)
        let rule = schedule(&d, from: pot, to: loan, 1_000_000, monthly: true)
        let p = ProjectionEngine.project(d, today: today, months: 6)
        let paid = p.items.filter { $0.source == .rule(rule) }.map { -$0.amount }
        expect(paid == [1_000_000 - tax(1_000_000), 200_000 + tax(1_000_000)], "\(paid)")
        expect(p.balance(loan, on: p.through) == 0, "paid off")
        expect(p.balance(pot, on: p.through) == 5_000_000 - 1_200_000 - held(p), "and no more came out of the RRSP")
    }

    /// A LIRA is locked in: nothing of yours takes money out of it until it's moved to a LIF. (#91)
    func lockedIn() {
        for amount in Amount.allCases {
            var (d, chequing, pot) = household(.lira, 5_000_000)
            let rule = schedule(&d, from: pot, to: chequing, 500_000, amount, monthly: true)
            _ = schedule(&d, from: chequing, to: nil, 900_000)
            expect(d.isLockedIn(d.rules.first { $0.id == rule }!), "\(amount): Scheduled says so")
            let p = ProjectionEngine.project(d, today: today, months: 6)
            expect(p.balance(pot, on: p.through) == 5_000_000, "\(amount): \(p.balance(pot, on: p.through) ?? -1) left of it")
            expect(!p.items.contains { $0.source == .rule(rule) }, "\(amount): and nothing's listed")
        }
        // A bill set to be paid from it comes out of the everyday account.
        var (d, chequing, pot) = household(.lira, 5_000_000)
        _ = schedule(&d, from: pot, to: nil, 400_000)
        let p = ProjectionEngine.project(d, today: today, months: 2)
        expect(p.balance(pot, on: p.through) == 5_000_000 && p.balance(chequing, on: p.through) == 600_000, "the bill is paid from chequing")
        // To a LIF it all goes, with no tax.
        var (e, _, lira) = household(.lira, 5_000_000)
        let lif = add(to: &e, "LIF", .investment, 0, .lif)
        let move = schedule(&e, from: lira, to: lif, 0, .everything)
        let q = ProjectionEngine.project(e, today: today, months: 1 + 1)
        expect(!e.isLockedIn(e.rules.first { $0.id == move }!) && q.balance(lif, on: january) == 5_000_000 && held(q) == 0, "into a LIF")
    }

    /// With no plan, the same tax is held back from a set amount as from everything in the account.
    func withoutAPlan() {
        let each = [Amount.fixed, .everything].map { amount -> Cents in
            var (d, chequing, pot) = household(.rrsp, 2_000_000, plan: false)
            _ = schedule(&d, from: pot, to: chequing, 2_000_000, amount)
            return held(ProjectionEngine.project(d, today: today, months: 2))
        }
        expect(each == [tax(2_000_000), tax(2_000_000)], "\(each)")
    }

    /// Looking a month ahead sees everything in savings coming, so the RRSP isn't touched for a bill it will cover.
    func seesWhatIsComing() {
        for (amount, needed) in [(Amount.fixed, false), (.everything, false), (nil, true)] as [(Amount?, Bool)] {
            var (d, chequing, pot) = household(.rrsp, 10_000_000)
            let savings = add(to: &d, "Savings", .savings, 2_000_000)
            _ = schedule(&d, from: pot, to: chequing, 0, .asNeeded)
            _ = schedule(&d, from: chequing, to: nil, 1_200_000, on: Day(2027, 1, 20))
            if let amount { _ = schedule(&d, from: savings, to: chequing, 2_000_000, amount, on: Day(2027, 1, 15)) }
            let p = ProjectionEngine.project(d, today: today, months: 3)
            expect(((p.balance(pot, on: january) ?? 0) < 10_000_000) == needed, "\(String(describing: amount)): \(p.balance(pot, on: january) ?? 0) in the RRSP")
        }
    }

    /// With no bank account to pay it instead, a bill the investment can't pay is left unpaid and the day is short. The
    /// money in a LIRA stays, and an investment doesn't go below zero. With only savings, they pay it.
    func nobodyCanPay() {
        for (registration, balance) in [(Registration.lira, 5_000_000), (nil, 100_000)] as [(Registration?, Cents)] {
            for withSavings in [false, true] {
                var (d, chequing, pot) = household(registration, balance, plan: false)
                d.accounts.removeAll { $0.id == chequing }
                let savings = withSavings ? add(to: &d, "Savings", .savings, 1_000_000) : nil
                let bill = schedule(&d, from: pot, to: nil, 400_000)
                let p = ProjectionEngine.project(d, today: today, months: 2)
                expect(p.balance(pot, on: p.through) == balance, "\(p.balance(pot, on: p.through) ?? -1) left of \(balance)")
                expect(p.shortfalls.contains(january) == !withSavings, "short: \(p.shortfalls)")
                expect(p.items.first { $0.source == .rule(bill) }?.accountID == savings, "paid from savings, or not at all")
            }
        }
    }

    /// Only what a loan will really take counts toward a RRIF's minimum: payments scheduled past the last one don't, so
    /// the rest of the minimum still comes out.
    func minimumAfterALoan() {
        for (owing, each, paymentDay) in [(100_000, 150_000, 10), (890_000, 80_000, 28)] as [(Cents, Cents, Int)] {
            var (d, _, pot) = household(.rrif, 30_000_000)
            let loan = add(to: &d, "Loan", .loan, -owing)
            _ = schedule(&d, from: pot, to: loan, each, on: Day(2027, 1, paymentDay), monthly: true)
            let p = ProjectionEngine.project(d, today: today, months: 18)
            let minimum = Cents((30_000_000 * RetirementRules.rrifFactor(age: 61)).rounded())
            let out = 30_000_000 - (p.balance(pot, on: Day(2027, 12, 31)) ?? 0)
            expect(p.balance(loan, on: p.through) == 0 && out == minimum, "\(out) came out in 2027, not \(minimum)")
        }
    }

    /// A spending estimate paid from a RRIF counts toward the year's minimum wherever the forecast ends.
    func estimateAfterTheEnd() {
        let minimums = [6, 20].map { months -> Int in
            var (d, _, pot) = household(.rrif, 30_000_000)
            _ = schedule(&d, from: pot, to: nil, 150_000, monthly: true)
            d.rules[d.rules.count - 1].isEstimate = true
            let p = ProjectionEngine.project(d, today: today, months: months)
            return p.items.filter { $0.id.hasPrefix("retire|draw|") && $0.date < Day(2027, 6, 1) }.count
        }
        expect(minimums == [0, 0], "\(minimums)")
    }

    /// A home sale in the month ahead counts when its money goes into savings first and everything there then moves on.
    func homeSaleThroughSavings() {
        var (d, chequing, pot) = household(.rrsp, 10_000_000)
        let savings = add(to: &d, "Savings", .savings, 0), home = add(to: &d, "Home", .asset, 30_000_000)
        var sale = HomeSale(homeAccountID: home, age: 61, intoAccountID: savings)
        sale.date = Day(2027, 1, 13)
        d.retirement?.homeSale = sale
        _ = schedule(&d, from: pot, to: chequing, 0, .asNeeded)
        _ = schedule(&d, from: savings, to: chequing, 0, .everything, on: Day(2027, 1, 15))
        _ = schedule(&d, from: chequing, to: nil, 1_200_000, on: Day(2027, 1, 20))
        let p = ProjectionEngine.project(d, today: today, months: 3)
        expect((p.balance(chequing, on: Day(2027, 1, 20)) ?? 0) > 20_000_000, "the sale's money reaches chequing")
        expect(p.balance(pot, on: p.through) == 10_000_000, "\(p.balance(pot, on: p.through) ?? 0) in the RRSP")
    }

    /// A top-up in December is income that lowers January's GIS, and it's big enough to cover that too.
    func topUpLowersGIS() {
        var (d, chequing, pot) = household(.rrsp, 20_000_000)
        var plan = RetirementPlan(birth: Day(1957, 1, 1), retireAge: 60, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: 65,
                                  yearsInCanada: 40)
        plan.inflation = 0
        plan.moves = AutoMoves(cushion: 300_000)
        d.retirement = plan
        _ = schedule(&d, from: pot, to: chequing, 0, .asNeeded, on: Day(2027, 12, 28))
        _ = schedule(&d, from: chequing, to: nil, 6_000_000, on: Day(2028, 1, 27))
        let p = ProjectionEngine.project(d, today: today, months: 16)
        let gis = [Day(2027, 12, 27), Day(2028, 1, 27)].map { day in p.items.first { $0.name == "GIS" && $0.date == day }?.amount ?? 0 }
        expect(gis[1] < gis[0], "GIS goes down: \(gis)")
        let after = p.balance(chequing, on: Day(2028, 1, 27)) ?? 0
        expect(after >= 300_000 - 100 && p.balance(pot, on: Day(2027, 12, 28)) != 20_000_000, "chequing is left at \(after)")
    }

    /// Day-to-day spending paid from an RRSP counts the same on Plan whether it comes from the budget or an estimate.
    func budgetFromAnRRSP() {
        let h = BudgetPlanChecks().household()
        var d = h.data
        d.retirement = household(.rrsp, 0).data.retirement
        let pot = add(to: &d, "Pot", .investment, 20_000_000, .rrsp)
        d.rules.append(RecurringRule(name: "Day-to-day spending", direction: .expense, amount: .fixed(15_000),
                                     schedule: Schedule(.weekly(weeks: 1, anchor: Day(2026, 9, 5)), start: Day(2026, 9, 1)),
                                     accountID: pot, isEstimate: true))
        let plan = d.resolvedRetirement!
        let p = ProjectionEngine.project(d, today: today, months: 24)
        let spent = p.items.filter { $0.source == .budget && $0.accountID == pot }
        expect(!spent.isEmpty, "the budget is paid from the RRSP")
        let f = d.retirementForecast(plan, today: today, projection: p, scenario: .expected)
        let out = p.items.filter { $0.accountID == pot && $0.amount < 0 && plan.age(on: $0.date) == f.years[1].age }.reduce(0) { $0 - $1.amount }
        expect(out > 0 && abs((f.years[1].taken[pot] ?? 0) - out) <= 60, "\(f.years[1].taken[pot] ?? 0) on Plan, \(out) in the forecast")
        expect(f.years[1].tax > 0, "and it's taxed")
    }
}

extension WithdrawalChecks: CheckList {
    static var checks: [Check] {
        [
            ("stopsAtZero", { WithdrawalChecks().stopsAtZero() }),
            ("billElsewhere", { WithdrawalChecks().billElsewhere() }),
            ("whereverItGoes", { WithdrawalChecks().whereverItGoes() }),
            ("maximumAnywhere", { WithdrawalChecks().maximumAnywhere() }),
            ("paysOffALoan", { WithdrawalChecks().paysOffALoan() }),
            ("lockedIn", { WithdrawalChecks().lockedIn() }),
            ("withoutAPlan", { WithdrawalChecks().withoutAPlan() }),
            ("seesWhatIsComing", { WithdrawalChecks().seesWhatIsComing() }),
            ("nobodyCanPay", { WithdrawalChecks().nobodyCanPay() }),
            ("minimumAfterALoan", { WithdrawalChecks().minimumAfterALoan() }),
            ("estimateAfterTheEnd", { WithdrawalChecks().estimateAfterTheEnd() }),
            ("homeSaleThroughSavings", { WithdrawalChecks().homeSaleThroughSavings() }),
            ("topUpLowersGIS", { WithdrawalChecks().topUpLowersGIS() }),
            ("budgetFromAnRRSP", { WithdrawalChecks().budgetFromAnRRSP() }),
        ]
    }
}
