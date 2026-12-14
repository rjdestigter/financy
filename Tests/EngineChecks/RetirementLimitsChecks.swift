import Foundation
import FinanceCore

/// What can and has to come out of registered accounts: a LIF's yearly maximum, a LIRA's nothing, a RRIF's minimum
/// with no tax held back on it, and the days the money's short.
struct RetirementLimitsChecks {
    let auto = AutoPlanChecks()
    var today: Day { auto.today }

    /// Out of each account, gross, a year: the withdrawals and the tax held back on them.
    func outflow(_ d: AppData, _ p: Projection, _ id: UUID, _ year: Int) -> Cents {
        -(auto.taken(d, p, from: id) + p.items.filter { $0.id.hasPrefix("retire|held|") && $0.accountID == id })
            .filter { $0.date.year == year }.reduce(0) { $0 + $1.amount }
    }

    /// A LIF lets out at most its yearly maximum: what's in it as the year starts times the 6%-to-90 factor for the
    /// owner's age then. The RRIF with the same money gives more when the plan needs it.
    func lifMaximum() {
        let f = RetirementRules.lifMaximumFactor
        expect(abs(f(65) - 0.0738) < 0.00005 && abs(f(55) - 0.0651) < 0.00005 && abs(f(80) - 0.1282) < 0.00005, "the 6% factors: \(f(65)) \(f(55)) \(f(80))")
        expect(f(89) == 1 && f(90) == 1 && f(95) == 1, "all of it from 89")
        func with(_ reg: Registration) -> (data: AppData, id: UUID, plan: RetirementPlan, p: Projection) {
            let (d, _, _, rrsp, _) = auto.household(monthly: 500_000, as: reg)
            let (plan, p, _) = auto.run(d)
            return (d, rrsp, plan, p)
        }
        let (d, lif, plan, p) = with(.lif)
        var capped = false
        for y in today.year...2059 {
            let start = y == today.year ? today : Day(y - 1, 12, 31)
            let most = Cents((Double(max(p.balance(lif, on: start) ?? 0, 0)) * f(plan.age(on: y == today.year ? today : Day(y, 1, 1)))).rounded())
            let out = outflow(d, p, lif, y)
            expect(out <= most, "\(y): \(out) out of the LIF, at most \(most)")
            if out > 0 && out == most { capped = true }
        }
        expect(capped, "the plan needed more than the maximum some year")
        let (e, rrif, _, q) = with(.rrif)
        expect((today.year...2059).contains { outflow(e, q, rrif, $0) > outflow(d, p, lif, $0) }, "a RRIF lets more out")
    }

    /// A LIRA isn't money that can be spent: with the rest gone, the plan is short even with a LIRA full.
    func lockedIn() {
        let (d, chq, savings, rrsp, tfsa) = auto.household(monthly: 900_000, as: .lira)
        let (_, p, _) = auto.run(d)
        guard let first = p.shortfalls.first else { expect(false, "short"); return }
        let lira = p.balance(rrsp, on: first) ?? 0
        let spendable = [chq, savings, tfsa].reduce(0) { $0 + (p.balance($1, on: first) ?? 0) }
        expect(lira == 70_000_000 && spendable < 0, "short with the LIRA full: \(first), \(lira), \(spendable)")
        expect(first < Day(2032, 1, 1), "once the rest is gone, not years later: \(first)")
    }

    /// A LIF is money that can be spent only up to the year's maximum: with nothing else left, the plan is short once
    /// that's used up, not years later when the overdraft passes what's still in it (#220).
    func lifPastMaximum() {
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        d.accounts[0].balance = 500_000
        d.accounts[0].balanceDate = today
        d.accounts[0].interestRate = 0
        var a = Account(name: "LIF", kind: .investment, balance: 50_000_000, balanceDate: today)
        a.registration = .lif
        a.interestRate = 0
        d.accounts.append(a)
        d.addLivingCosts(600_000, from: Day(2027, 1, 1), account: chq, today: today)
        d.addAsNeeded(into: chq, from: [a.id], extra: nil, start: Day(2027, 1, 1))
        var plan = RetirementPlan(birth: Day(1956, 1, 1), retireAge: 65, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: 70, yearsInCanada: 0)
        plan.inflation = 0
        plan.moves = AutoMoves(cushion: 300_000)
        d.retirement = plan
        let (_, p, f) = auto.run(d)
        // At 71 the maximum is 8.45% of $500,000, about $42,274: with $5,000 in Chequing, $6,000 a month lasts to August.
        let first = p.shortfalls.first
        let overdrawn = p.daily[chq]!.first { $0.balance < 0 }?.day
        expect(overdrawn.map { $0 < Day(2027, 9, 1) } ?? false, "Chequing overdrawn in 2027: \(String(describing: overdrawn))")
        expect(first != nil && first == overdrawn, "short the day Chequing is overdrawn: \(String(describing: first))")
        expect(first.map { (p.balance(a.id, on: $0) ?? 0) > 40_000_000 } ?? false, "with most of the LIF still in it")
        expect(f.runsOut.map { $0 < Day(2027, 9, 1) } ?? false, "and the plan runs out then: \(String(describing: f.runsOut))")
    }

    /// With nothing moved by rule, your own withdrawals from a RRIF count toward the year's minimum whenever they
    /// fall: the plan spreads only the rest over the months, and nothing's held back on what the minimum still owes.
    func ownWithdrawals() {
        let minimum = Cents((70_000_000.0 / 33).rounded())
        func minimumMonths(_ p: Projection, _ id: UUID) -> Set<Int> {
            Set(p.items.filter { $0.id.hasPrefix("retire|draw|\(id)") && $0.id.hasSuffix("|minimum") && $0.date.year == 2027 }.map(\.date.month))
        }
        func with(_ on: Day, _ amount: Cents = 1_000_000) -> (rrif: UUID, rule: UUID, p: Projection, data: AppData) {
            var (d, chq, _, rrsp, _) = auto.household(as: .rrif)
            let rule = RecurringRule(name: "From the RRIF", direction: .transfer, amount: .fixed(amount),
                                     schedule: Schedule(.monthly(.day(on.day)), start: on, end: .on(on)), accountID: rrsp, toAccountID: chq)
            d.rules.append(rule)
            let (_, p, _) = auto.run(d)
            return (rrsp, rule.id, p, d)
        }
        // At 57 the minimum is a 33rd: $21,212 of $700,000, so $10,000 in January is all inside it.
        let (rrif, rule, early, d) = with(Day(2027, 1, 15))
        let own = early.items.filter { $0.source == .rule(rule) }
        expect(own.count == 1 && own[0].amount == -1_000_000, "all of it reaches the bank: \(own.map(\.amount))")
        expect(!early.items.contains { $0.id.hasPrefix("retire|held|") && $0.date.year == 2027 }, "nothing held back in 2027")
        expect(outflow(d, early, rrif, 2027) + 1_000_000 == minimum, "with it, the year's minimum in all: \(outflow(d, early, rrif, 2027))")
        expect(minimumMonths(early, rrif) == Set(1...12), "the rest of it spread over the year")
        // In December: the rest of the minimum still comes out month by month before it, and none of it is taxed.
        let (other, _, late, e) = with(Day(2027, 12, 10))
        expect(minimumMonths(late, other) == Set(1...12), "a minimum each month before it: \(minimumMonths(late, other).sorted())")
        expect(outflow(e, late, other, 2027) + 1_000_000 == minimum, "and no more than the minimum in all: \(outflow(e, late, other, 2027))")
        expect(!late.items.contains { $0.id.hasPrefix("retire|held|") && $0.date.year == 2027 }, "nothing held back on it either")
        // More than the minimum in December covers the year by itself: nothing more comes out, and tax is held back on
        // what's past the minimum.
        let (big, bigRule, more, g) = with(Day(2027, 12, 10), 3_000_000)
        expect(minimumMonths(more, big).isEmpty && outflow(g, more, big, 2027) == RetirementDrawdown.withholding(3_000_000 - minimum),
               "covered by it, held back past the minimum: \(outflow(g, more, big, 2027))")
        expect(more.items.contains { $0.source == .rule(bigRule) && $0.amount == -(3_000_000 - RetirementDrawdown.withholding(3_000_000 - minimum)) })
    }

    /// Taking money out for spending: what's still owing of the year's minimum has nothing held back, so only the
    /// rest is grossed up for the bank's tax.
    func grossUpPastMinimum() {
        typealias D = RetirementDrawdown
        expect(D.grossFor(net: 100_000, untaxed: 250_000) == 100_000, "inside the minimum, no more than needed")
        expect(D.grossFor(net: 300_000, untaxed: 100_000) == 100_000 + D.grossFor(net: 200_000), "past it, the rest grossed up")
        expect(D.grossFor(net: 300_000, untaxed: -5) == D.grossFor(net: 300_000), "nothing owing")
        for (net, free) in [(300_000, 100_000), (2_000_000, 500_000), (40_000, 0)] as [(Cents, Cents)] {
            let gross = D.grossFor(net: net, untaxed: free)
            expect((0...1).contains(gross - D.withholding(gross - free) - net), "\(net) from \(gross), a cent over at most")
        }
    }

    /// A day the plan's short is a day the everyday account ends overdrawn, after the day's minimum and GIS are in.
    func shortDays() {
        // Spending more than the savings outside the RRIF, with no transfers: only the RRIF's minimum, a month
        // at a time, comes in.
        var (d, chq, _, _, _) = auto.household(monthly: 900_000, rrsp: 250_000_000, as: .rrif)
        d.rules.removeAll { $0.asNeeded == true }
        let (_, p, _) = auto.run(d)
        let daily = p.daily[chq]!
        expect(p.shortfalls.allSatisfy { daily[today.days(until: $0)].balance < 0 }, "each short day ends overdrawn")
        let other = auto.household(monthly: 900_000)
        let (_, q, _) = auto.run(other.data)
        expect(!q.shortfalls.isEmpty && q.shortfalls.allSatisfy { q.daily[other.chq]![today.days(until: $0)].balance < 0 }, "when it runs out too")
    }
}

extension RetirementLimitsChecks: CheckList {
    static var checks: [Check] {
        [
            ("lifMaximum", { RetirementLimitsChecks().lifMaximum() }),
            ("lockedIn", { RetirementLimitsChecks().lockedIn() }),
            ("lifPastMaximum", { RetirementLimitsChecks().lifPastMaximum() }),
            ("ownWithdrawals", { RetirementLimitsChecks().ownWithdrawals() }),
            ("grossUpPastMinimum", { RetirementLimitsChecks().grossUpPastMinimum() }),
            ("shortDays", { RetirementLimitsChecks().shortDays() }),
        ]
    }
}
