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
