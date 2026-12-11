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

    /// With no plan, the same tax is held back from a set amount as from everything in the account.
    func withoutAPlan() {
        let each = [Amount.fixed, .everything].map { amount -> Cents in
            var (d, chequing, pot) = household(.rrsp, 2_000_000, plan: false)
            _ = schedule(&d, from: pot, to: chequing, 2_000_000, amount)
            return held(ProjectionEngine.project(d, today: today, months: 2))
        }
        expect(each == [tax(2_000_000), tax(2_000_000)], "\(each)")
    }
}
