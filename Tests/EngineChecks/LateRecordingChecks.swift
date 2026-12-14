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
        // Only the savings balance is newer: the side that arrives there is in it already, the side that leaves isn't.
        var arrived = start
        Manual.setBalance(arrived.accounts[1].id, to: 150_000, today: Day(2026, 12, 18), in: &arrived)
        arrived = open(arrived, today)
        expect(arrived.transactions.count == 2 && balances(arrived, today) == [450_000, 150_000], "\(balances(arrived, today))")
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

    /// Transfers worked out on their day: one of everything in savings, already made by hand or already in a newer
    /// balance, and one from an investment that's empty on its date, with something paid in two days later.
    func workedOutOnTheDay() {
        let today = Day(2026, 12, 30), due = Day(2026, 12, 16)
        let start = open(household { chequing, savings in
            var sweep = RecurringRule(name: "Sweep", direction: .transfer, amount: .fixed(0), schedule: Schedule(.once(due), start: due),
                                      accountID: savings, toAccountID: chequing)
            sweep.wholeBalance = true
            return [sweep]
        }, away)
        let (chequing, savings) = (start.accounts[0].id, start.accounts[1].id)
        var mine = start
        Manual.record(.init(kind: .transfer, accountID: savings, toAccountID: chequing, amount: 100_000, date: due.adding(days: 1),
                            payee: "Sweep", fulfils: .init(key: start.rules[0].id, nominal: due)), in: &mine)
        mine = open(mine, today)
        expect(mine.transactions.count == 2 && balances(mine, today) == [600_000, 0], "made by hand: \(recorded(mine))")
        var newer = start
        Manual.setBalance(savings, to: 20_000, today: due.adding(days: 2), in: &newer)
        newer = open(newer, today)
        expect(newer.transactions.isEmpty && balances(newer, today) == [500_000, 20_000], "newer balance: \(recorded(newer))")

        let chq = Account(name: "Chequing", kind: .chequing, balance: 500_000, balanceDate: Day(2026, 11, 30))
        let fund = Account(name: "Fund", kind: .investment, balance: 0, balanceDate: Day(2026, 11, 30))
        var d = AppData(accounts: [chq, fund], rules: [
            RecurringRule(name: "Draw", direction: .transfer, amount: .fixed(50_000), schedule: Schedule(.once(Day(2026, 12, 3)), start: Day(2026, 12, 3)),
                          accountID: fund.id, toAccountID: chq.id),
            RecurringRule(name: "Into the fund", direction: .transfer, amount: .fixed(100_000), schedule: Schedule(.once(Day(2026, 12, 5)), start: Day(2026, 12, 5)),
                          accountID: chq.id, toAccountID: fund.id)])
        for i in d.rules.indices { d.rules[i].autoRecordFrom = Day(2026, 12, 1) }
        d = open(d, away)
        var daily = d, day = away
        while day < today { day = day.adding(days: 1); AppStates.open(&daily, today: day) }
        let once = open(d, today)
        expect(recorded(once) == recorded(daily) && balances(once, today) == balances(daily, today),
               "\(recorded(once)) \(recorded(daily))")
        // What's in the fund doesn't decide whether it's recorded: it's recorded on its own date either way.
        expect(recorded(once).first == "2026-12-03 - Chequing Draw 50000", "\(recorded(once))")
    }

    /// A clock that's set back for a while doesn't change when the app was last open.
    func clockSetBack() {
        var d = open(rent(), away, Day(2027, 1, 10), Day(2020, 1, 1))
        d.rules[0].schedule.recurrence = .monthly(.day(20))
        d = open(d, Day(2027, 1, 11))
        expect(d.transactions.count == 2, "\(recorded(d))")
    }
}

extension LateRecordingChecks: CheckList {
    static var checks: [Check] {
        [
            ("recordedHoweverLate", { LateRecordingChecks().recordedHoweverLate() }),
            ("sameAsOpenedEveryDay", { LateRecordingChecks().sameAsOpenedEveryDay() }),
            ("onlySinceLastOpened", { LateRecordingChecks().onlySinceLastOpened() }),
            ("withStatementsAndBalances", { LateRecordingChecks().withStatementsAndBalances() }),
            ("workedOutOnTheDay", { LateRecordingChecks().workedOutOnTheDay() }),
            ("clockSetBack", { LateRecordingChecks().clockSetBack() }),
        ]
    }
}
