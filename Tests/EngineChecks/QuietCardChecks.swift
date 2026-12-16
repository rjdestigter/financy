import Foundation
import FinanceCore

/// A card that's hardly used isn't out of date (#452): at $0 with nothing scheduled on it, an older statement can't
/// change the forecast. Made-up households only.
struct QuietCardChecks {
    let today = Day(2026, 12, 7)
    /// 60 days before `today`.
    let lastRow = Day(2026, 10, 8)

    /// Chequing with a recent statement, and a store card it pays by habit whose last row and balance are 60 days old.
    func household(owing: Cents = 0) -> (data: AppData, cheq: Account, card: Account) {
        let cheq = Account(name: "Chequing", kind: .chequing, balance: 250_000, balanceDate: Day(2026, 12, 4), importKey: "cheq-0")
        var card = Account(name: "Store Mastercard", kind: .creditCard, balance: -owing, balanceDate: lastRow, importKey: "card-0")
        card.paidFrom = cheq.id
        card.cardHabit = .payAsYouGo(lagDays: 3)
        let rows = [Transaction(accountID: cheq.id, date: Day(2026, 12, 1), payee: "Made-up row 1", amount: -1_000, importHash: "made-up|1"),
                    Transaction(accountID: card.id, date: lastRow, payee: "Made-up row 2", amount: -2_500, importHash: "made-up|2")]
        return (AppData(accounts: [cheq, card], transactions: rows), cheq, card)
    }

    func of(_ d: AppData, _ a: Account, on day: Day? = nil) -> AccountFreshness? {
        d.freshness(today: day ?? today).first { $0.accountID == a.id }
    }

    /// A card is quiet only at exactly $0, with nothing scheduled on or onto it and the budget's spending elsewhere.
    func example() {
        let (d, cheq, card) = household()
        let f = of(d, card)
        // 60 days old, past 31 days and 7 days' leeway, but at $0 with nothing scheduled: not late, not named.
        expect(f?.age == 60 && f?.isLate == false && f?.isQuiet == true && f?.through == lastRow, "\(String(describing: f))")
        expect(d.lateBehind(cheq.id, in: d.freshness(today: today)).isEmpty)

        // The same card with a balance owing, or in credit: still late, and named under chequing's forecast.
        for balance: Cents in [-4_200, 1_500] {
            var owing = d
            owing.accounts[1].balance = balance
            expect(of(owing, card)?.isLate == true && of(owing, card)?.isQuiet == false, "balance \(balance)")
            expect(owing.lateBehind(cheq.id, in: owing.freshness(today: today)).map(\.accountID) == [card.id], "balance \(balance)")
        }
        // A charge typed in since the statement counts toward what's owing.
        var typed = d
        var t = Transaction(accountID: card.id, date: Day(2026, 12, 2), payee: "Typed in", amount: -3_000)
        t.recordedAt = Day(2026, 12, 2).date
        typed.transactions.append(t)
        expect(of(typed, card)?.isLate == true)

        // Chequing with no new rows for 60 days: still late; only a card can be quiet.
        var oldCheq = d
        oldCheq.accounts[0].balance = 0
        oldCheq.accounts[0].balanceDate = lastRow
        oldCheq.transactions[0].date = lastRow
        expect(of(oldCheq, cheq)?.isLate == true && of(oldCheq, cheq)?.isQuiet == false)

        // Something scheduled on the card, or paid onto it, from today on: late.
        let start = Day(2026, 11, 15)
        func rule(_ name: String, _ direction: Direction, from: UUID, to: UUID? = nil, start: Day) -> RecurringRule {
            RecurringRule(name: name, direction: direction, amount: .fixed(1_699), schedule: Schedule(.monthly(.day(15)), start: start),
                          accountID: from, toAccountID: to)
        }
        let onIt = rule("Made-up streaming", .expense, from: card.id, start: start)
        let onto = rule("Made-up top-up", .transfer, from: cheq.id, to: card.id, start: start)
        let later = rule("Made-up gym", .expense, from: card.id, start: Day(2027, 1, 5))
        for r in [onIt, onto, later] {
            var s = d
            s.rules = [r]
            expect(of(s, card)?.isLate == true, r.name)
        }
        // One that ended before today, or is paused, or is paid as needed, isn't in the forecast: still quiet.
        var ended = onIt
        ended.schedule.end = .on(Day(2026, 11, 30))
        var paused = onIt
        paused.isActive = false
        var asNeeded = onIt
        asNeeded.asNeeded = true
        for r in [ended, paused, asNeeded] {
            var s = d
            s.rules = [r]
            expect(of(s, card)?.isQuiet == true, "\(r.name) \(r.schedule.end) \(r.isActive)")
        }
        // The budget's day-to-day spending goes on it: late.
        var budget = d
        budget.settings.budgetAccountID = card.id
        expect(of(budget, card)?.isLate == true)
        // Still waiting for its first balance: the $0 isn't known, so late.
        var waiting = d
        waiting.accounts[1].waitingForBalance = true
        expect(of(waiting, card)?.isLate == true)

        // On the boundary: 38 days old is neither late nor quiet, 39 is quiet.
        expect(of(d, card, on: Day(2026, 11, 15))?.isQuiet == false && of(d, card, on: Day(2026, 11, 15))?.isLate == false)
        expect(of(d, card, on: Day(2026, 11, 16))?.isQuiet == true && of(d, card, on: Day(2026, 11, 16))?.isLate == false)
    }

    /// The demo household on every third day for a year, as it is and with its pay-as-you-go card paid off and left
    /// unused: late or quiet exactly when older than the cycle plus its leeway, never both; a quiet account is a card at
    /// $0 with nothing scheduled on it; the headline never names a quiet one.
    func invariant() {
        let start = AppStates.today
        let base = Demo.make(today: start)
        var unused = base
        if let i = unused.accounts.firstIndex(where: { if case .payAsYouGo? = $0.cardHabit { true } else { false } }) {
            let id = unused.accounts[i].id
            unused.accounts[i].balance = 0
            unused.transactions.removeAll { $0.accountID == id && $0.date > unused.accounts[i].balanceDate.adding(days: -90) }
            unused.rules.removeAll { $0.accountID == id || $0.toAccountID == id }
            if unused.settings.budgetAccountID == id { unused.settings.budgetAccountID = nil }
        }
        var quietDays = 0
        for (d, k) in [base, unused].flatMap({ d in stride(from: 0, through: 365, by: 3).map { (d, $0) } }) {
            let day = start.adding(days: k)
            let f = d.freshness(today: day)
            for x in f {
                let overdue = x.state == .statements && (x.age ?? 0) > x.cycleDays + AccountFreshness.grace(x.cycleDays)
                expect((x.isLate || x.isQuiet) == overdue && !(x.isLate && x.isQuiet), "\(x) on \(day)")
                guard x.isQuiet else { continue }
                quietDays += 1
                let a = d.account(x.accountID)
                expect(a?.kind == .creditCard && a.map { ProjectionEngine.currentBalance($0, d.transactions, today: day) } == 0, "\(x) on \(day)")
                expect(!d.rules.contains { $0.accountID == x.accountID || $0.toAccountID == x.accountID }, "\(x) on \(day)")
            }
            for a in d.accounts {
                expect(!d.lateBehind(a.id, in: f).contains { $0.isQuiet }, "\(a.name) on \(day)")
            }
        }
        expect(quietDays > 0, "the unused card was never quiet")
    }
}

extension QuietCardChecks: CheckList {
    static var checks: [Check] {
        [
            ("example", { QuietCardChecks().example() }),
            ("invariant", { QuietCardChecks().invariant() }),
        ]
    }
}
