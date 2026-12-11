import Foundation
import FinanceCore

/// Items set to record themselves, when Financy isn't opened for a while: what's recorded on coming back is what
/// would have been with the app opened every day, and nothing else.
struct LateRecordingChecks {
    /// The last day the app's opened before being away.
    let away = Day(2026, 12, 2)

    /// Chequing with $5,000 and savings with $1,000, and the items given, set to record themselves from December 1.
    func household(_ rules: (_ chequing: UUID, _ savings: UUID) -> [RecurringRule]) -> AppData {
        let chequing = Account(name: "Chequing", kind: .chequing, balance: 500_000, balanceDate: Day(2026, 11, 30), importKey: "CHQ-1")
        let savings = Account(name: "Savings", kind: .savings, balance: 100_000, balanceDate: Day(2026, 11, 30), importKey: "SAV-1")
        var d = AppData(accounts: [chequing, savings], rules: rules(chequing.id, savings.id))
        for i in d.rules.indices { d.rules[i].autoRecordFrom = Day(2026, 12, 1) }
        return d
    }

    func rent() -> AppData {
        household { chequing, _ in
            [RecurringRule(name: "Rent", direction: .expense, amount: .fixed(150_000),
                           schedule: Schedule(.monthly(.day(3)), start: Day(2026, 1, 1)), accountID: chequing, matchText: ["rent"])]
        }
    }

    /// The data after the app's been opened on each of these days.
    func open(_ d: AppData, _ days: Day...) -> AppData {
        var d = d
        for day in days { AppStates.open(&d, today: day) }
        return d
    }

    func balances(_ d: AppData, _ today: Day) -> [Cents] {
        d.accounts.map { ProjectionEngine.currentBalance($0, d.transactions, today: today) }
    }

    /// What's recorded, without the ids: the day, the payment it stands for, the account and the amount.
    func recorded(_ d: AppData) -> [String] {
        d.transactions.map { t in
            "\(t.date) \(t.fulfills.map(\.description) ?? "-") \(d.account(t.accountID)?.name ?? "") \(t.payee) \(t.amount)"
        }.sorted()
    }

    /// Rent due December 3 is recorded on its date however long it is until the app's opened again.
    func recordedHoweverLate() {
        for late in [1, 6, 7, 10, 20] {
            let today = Day(2026, 12, 3).adding(days: late)
            let d = open(rent(), away, today)
            expect(recorded(d) == ["2026-12-03 2026-12-03 Chequing Rent -150000"], "\(late) days late: \(recorded(d))")
            expect(balances(d, today) == [350_000, 100_000], "\(late) days late: \(balances(d, today))")
        }
    }

    /// Ten weeks away come to the same as opening the app every day: every date of every item, on the day it was
    /// made, with one skipped, dates moved off weekends, two on one date, an estimate, and a transfer of whatever's there.
    func sameAsOpenedEveryDay() {
        let back = Day(2027, 2, 12)
        var start = household { chequing, savings in
            var gym = RecurringRule(name: "Gym", direction: .expense, amount: .fixed(2_000),
                                    schedule: Schedule(.weekly(weeks: 1, anchor: Day(2026, 12, 4)), start: Day(2026, 12, 4)), accountID: chequing)
            gym.isEstimate = true
            var sweep = RecurringRule(name: "Sweep", direction: .transfer, amount: .fixed(0),
                                      schedule: Schedule(.once(Day(2027, 1, 20)), start: Day(2027, 1, 20)), accountID: savings, toAccountID: chequing)
            sweep.wholeBalance = true
            return [gym, sweep,
                    RecurringRule(name: "Pay", direction: .income, amount: .fixed(210_000),
                                  schedule: Schedule(.twiceMonthly(.day(15), .last), shift: .before, start: Day(2026, 1, 1)), accountID: chequing),
                    RecurringRule(name: "Sitter", direction: .expense, amount: .fixed(4_000),
                                  schedule: Schedule(.dates([Day(2026, 12, 19), Day(2026, 12, 19)]), shift: .after, start: Day(2026, 1, 1)), accountID: chequing),
                    RecurringRule(name: "Savings", direction: .transfer, amount: .fixed(50_000),
                                  schedule: Schedule(.monthly(.day(16)), shift: .after, start: Day(2026, 1, 1)), accountID: chequing, toAccountID: savings),
                    RecurringRule(name: "Rent", direction: .expense, amount: .fixed(150_000),
                                  schedule: Schedule(.monthly(.day(3)), start: Day(2026, 1, 1)), accountID: chequing)]
        }
        Manual.skip(rule: start.rules[5].id, nominal: Day(2027, 1, 3), in: &start)
        start = open(start, away)
        expect(start.transactions.isEmpty)
        var daily = start, day = away
        while day < back { day = day.adding(days: 1); AppStates.open(&daily, today: day) }
        let once = open(start, back)
        expect(recorded(once) == recorded(daily), "\(Set(recorded(once)).symmetricDifference(recorded(daily)).sorted())")
        expect(balances(once, back) == balances(daily, back), "\(balances(once, back)) \(balances(daily, back))")
        let counts = Dictionary(grouping: once.transactions.filter { $0.amount < 0 || $0.payee == "Pay" }, by: \.payee).mapValues(\.count)
        // The fifth pay is February 15's, a holiday, paid on the 12th.
        expect(counts == ["Rent": 2, "Gym": 11, "Sweep": 1, "Pay": 5, "Sitter": 2, "Savings": 2], "\(counts)")
        // Opened again the same day, none of them is recorded twice.
        expect(recorded(open(once, back)) == recorded(once), "recorded again")
    }

    /// Nothing from before the app was last open is gone back for: what wasn't recorded then wasn't due, or was paused
    /// or deleted.
    func onlySinceLastOpened() {
        let today = Day(2027, 3, 20)
        // Turned on in March: not January's or February's.
        var late = rent()
        late.rules[0].autoRecordFrom = Day(2027, 3, 1)
        late = open(late, away, today)
        expect(recorded(late) == ["2027-03-03 2027-03-03 Chequing Rent -150000"], "\(recorded(late))")
        // Paused over the winter, with the app in use, then turned on again.
        var paused = rent()
        paused.rules[0].isActive = false
        paused = open(paused, away, Day(2027, 1, 10), today)
        paused.rules[0].isActive = true
        paused = open(paused, today, today.adding(days: 1))
        expect(paused.transactions.isEmpty, "\(recorded(paused))")
        // Moved to another day of the month once it was recorded: the new day isn't missed in the months before.
        var moved = open(rent(), away, Day(2027, 1, 10), today)
        expect(moved.transactions.count == 4, "\(recorded(moved))")
        moved.rules[0].schedule.recurrence = .monthly(.day(10))
        expect(open(moved, today, today.adding(days: 1)).transactions.count == 4, "the new day in earlier months")
        // One that's deleted stays deleted.
        if let first = moved.transactions.first { Manual.delete(first.id, in: &moved) }
        expect(open(moved, today, today.adding(days: 15)).transactions.count == 3)
        // A file from before the app kept track doesn't say when it was last open: the first time, only the payments
        // still in the forecast are recorded, as before.
        expect(open(rent(), today).transactions.isEmpty, "gone back in an older file")
        expect(open(rent(), Day(2026, 12, 9)).transactions.count == 1)
    }

    /// One that's in a statement already, or in a balance that's newer than it, isn't recorded beside it. A statement
    /// or a balance that comes after one was recorded late doesn't count it twice.
    func withStatementsAndBalances() {
        let today = Day(2026, 12, 30)
        let start = open(household { chequing, savings in
            [RecurringRule(name: "Savings", direction: .transfer, amount: .fixed(50_000),
                           schedule: Schedule(.monthly(.day(16)), start: Day(2026, 1, 1)), accountID: chequing, toAccountID: savings,
                           matchText: ["to savings"])]
        }, away)
        func row(_ account: String, _ amount: Cents, balance: Cents?) -> ParsedRow {
            ParsedRow(accountText: account, date: Day(2026, 12, 17), description: "TRANSFER TO SAVINGS", amount: amount, balance: balance)
        }
        // In a statement already.
        var paid = start
        _ = Importer.apply([row("CHQ-1", -50_000, balance: nil)], fileName: "paid.csv", to: &paid, today: today)
        paid = open(paid, today)
        expect(paid.transactions.count == 1, "\(recorded(paid))")
        // In the balance already.
        var newer = start
        Manual.setBalance(newer.accounts[0].id, to: 450_000, today: Day(2026, 12, 18), in: &newer)
        newer = open(newer, today)
        expect(newer.transactions.isEmpty && balances(newer, today)[0] == 450_000, "\(recorded(newer))")
        // Recorded late, then both accounts' statements come in.
        var after = open(start, today)
        expect(after.transactions.count == 2 && balances(after, today) == [450_000, 150_000], "\(recorded(after))")
        _ = Importer.apply([row("CHQ-1", -50_000, balance: 450_000), row("SAV-1", 50_000, balance: 150_000)], fileName: "both.csv", to: &after, today: today)
        expect(after.transactions.count == 2 && after.transactions.allSatisfy { !$0.isManual }, "\(recorded(after))")
        expect(balances(after, today) == [450_000, 150_000], "\(balances(after, today))")
        // Recorded late, then a balance is set by hand.
        var byHand = open(start, today)
        Manual.setBalance(byHand.accounts[0].id, to: 445_000, today: today, in: &byHand)
        byHand = open(byHand, today.adding(days: 1))
        expect(balances(byHand, today) == [445_000, 150_000], "\(balances(byHand, today))")
    }

    /// A clock that's set back for a while doesn't change when the app was last open.
    func clockSetBack() {
        var d = open(rent(), away, Day(2027, 1, 10), Day(2020, 1, 1))
        d.rules[0].schedule.recurrence = .monthly(.day(20))
        d = open(d, Day(2027, 1, 11))
        expect(d.transactions.count == 2, "\(recorded(d))")
    }
}
