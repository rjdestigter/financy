import Foundation
import FinanceCore

/// The demo household's credit cards (#237): what each owes agrees with what's been bought on it and paid off.
struct DemoCardChecks {
    let today = Day(2026, 12, 7)

    func card(_ data: AppData, _ name: String) -> Account? { data.accounts.first { $0.name == name } }
    /// What was bought on the card in these days, payments left out.
    func bought(_ data: AppData, _ id: UUID, after: Day, through: Day) -> Cents {
        data.transactions.filter { $0.accountID == id && $0.amount < 0 && $0.date > after && $0.date <= through }
            .reduce(0) { $0 + $1.amount }
    }

    /// The Visa's 18 Nov statement is still unpaid, so it owes that statement and everything bought since. The
    /// forecast pays the statement on Fri 11 Dec, its due date of Sat 12 Dec moved back, and the rest in January.
    func visaOwesItsStatementAndSince() {
        let data = Demo.make(today: today)
        guard let visa = card(data, "Rewards Visa") else { expect(false, "no Visa"); return }
        let statement = bought(data, visa.id, after: Day(2026, 10, 18), through: Day(2026, 11, 18))
        let since = bought(data, visa.id, after: Day(2026, 11, 18), through: today)
        // $1,798.83 on the 18 Nov statement and $1,808.05 since: $3,606.88 owed.
        expect(statement == -179_883 && since == -180_805 && visa.balance == statement + since, "\(statement) \(since) \(visa.balance)")
        let pays = ProjectionEngine.project(data, today: today, months: 2).items.filter { $0.source == .cardPayment(visa.id) }
        expect(pays.first?.date == Day(2026, 12, 11) && pays.first?.amount == statement, "\(pays.map { ($0.date, $0.amount) })")
        expect(pays.dropFirst().first?.date == Day(2027, 1, 12), "\(pays.map(\.date))")
    }

    /// Invariant: on any day, each demo card owes exactly what its entries add up to, from an empty card at the
    /// start of the demo. Checked on month ends, the Visa's statement and due days, and a day in February.
    func cardsOweTheirEntries() {
        let days = [Day(2026, 12, 7), Day(2026, 11, 30), Day(2026, 12, 31), Day(2027, 2, 28), Day(2026, 11, 18), Day(2026, 11, 12),
                    Day(2026, 10, 31)]
        for day in days {
            let data = Demo.make(today: day)
            for name in ["Rewards Visa", "Cashback Mastercard"] {
                guard let account = card(data, name) else { expect(false, "no \(name)"); continue }
                let sum = data.transactions.filter { $0.accountID == account.id }.reduce(0) { $0 + $1.amount }
                expect(account.balance == sum && account.balance <= 0, "\(day) \(name): \(account.balance) vs \(sum)")
            }
        }
    }
}

extension DemoCardChecks: CheckList {
    static var checks: [Check] {
        [
            ("visaOwesItsStatementAndSince", { DemoCardChecks().visaOwesItsStatementAndSince() }),
            ("cardsOweTheirEntries", { DemoCardChecks().cardsOweTheirEntries() }),
        ]
    }
}
