import Foundation
import FinanceCore

/// A card that's hardly used isn't out of date (#452): at $0 with nothing scheduled on it, an older statement can't
/// change the forecast. And a file of rows already imported still brings a newer balance day. Made-up households only.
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
        // A transfer onto it of a whole balance, or one made as needed: late, as the forecast can move money onto it.
        var whole = onto
        whole.wholeBalance = true
        var needed = onto
        needed.asNeeded = true
        // The last payment, on Sunday Dec 6 when the item ends, goes out the next business day, today: late.
        var shifted = onIt
        shifted.schedule = Schedule(.monthly(.day(6)), shift: .after, start: Day(2026, 11, 6), end: .on(Day(2026, 12, 6)))
        for r in [whole, needed, shifted] {
            var s = d
            s.rules = [r]
            expect(of(s, card)?.isLate == true, "\(r.name) \(String(describing: r.wholeBalance)) \(String(describing: r.asNeeded))")
        }
        // The last payment, Dec 15 when the item ends on Dec 20, moved to Dec 22: on Dec 21 it's still to come, so late.
        var moved = d
        var endsSoon = onIt
        endsSoon.schedule.end = .on(Day(2026, 12, 20))
        moved.rules = [endsSoon]
        guard case .success = moved.movePayment(rule: endsSoon.id, nominal: Day(2026, 12, 15), to: Day(2026, 12, 22), today: today) else {
            return expect(false, "couldn't move it")
        }
        expect(of(moved, card, on: Day(2026, 12, 21))?.isLate == true)
        // Once the match window past it has gone by, nothing's left: quiet.
        expect(of(moved, card, on: Day(2026, 12, 28))?.isLate == true && of(moved, card, on: Day(2026, 12, 29))?.isQuiet == true)
        // One that ended before today, one that's paused, and a one-time payment made in October with no end set:
        // nothing left to come, so still quiet.
        var ended = onIt
        ended.schedule.end = .on(Day(2026, 11, 30))
        var paused = onIt
        paused.isActive = false
        var once = onIt
        once.schedule = Schedule(.once(Day(2026, 10, 2)), start: Day(2026, 10, 2))
        for r in [ended, paused, once] {
            var s = d
            s.rules = [r]
            expect(of(s, card)?.isQuiet == true, "\(r.schedule) \(r.isActive)")
        }
        // A one-time charge set for Jan 15, 2028, more than a year off: still to come, so late.
        var farOff = onIt
        farOff.schedule = Schedule(.once(Day(2028, 1, 15)), start: Day(2026, 12, 1))
        var far = d
        far.rules = [farOff]
        expect(of(far, card)?.isLate == true, "a payment a year off")
        // The item's only payment left, on Dec 15, skipped: nothing to come, so quiet.
        var skipped = d
        var last = onIt
        last.schedule = Schedule(.once(Day(2026, 12, 15)), start: Day(2026, 12, 1))
        skipped.rules = [last]
        expect(of(skipped, card)?.isLate == true)
        Manual.skip(rule: last.id, nominal: Day(2026, 12, 15), in: &skipped)
        expect(of(skipped, card)?.isQuiet == true, "skipped")
        // A transfer onto it on Dec 3 already recorded, from chequing: nothing to come, so quiet.
        var paid = d
        var topUp = onto
        topUp.schedule = Schedule(.once(Day(2026, 12, 3)), start: Day(2026, 12, 1))
        paid.rules = [topUp]
        expect(of(paid, card)?.isLate == true)
        var t2 = Transaction(accountID: cheq.id, date: Day(2026, 12, 3), payee: "Made-up top-up", amount: -1_699, importHash: "made-up|3")
        t2.settle(.init(key: topUp.id, nominal: Day(2026, 12, 3)))
        t2.isTransfer = true
        paid.transactions.append(t2)
        expect(of(paid, card)?.isQuiet == true, "recorded")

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

    /// The card's statement downloaded again after a quiet month: every row is one already imported, and the balance
    /// is as of today. The balance day moves, so the card is up to date. The same file again changes nothing.
    func reExportMovesBalanceDay() {
        let (base, _, card) = household(owing: 2_500)
        var d = base
        d.transactions.removeAll { $0.accountID == card.id }
        func file(balanceDate: Day) -> [ParsedRow] {
            var r = ParsedRow(accountText: "card-0", date: lastRow, description: "Made-up row 2", amount: -2_500, index: 0)
            r.externalID = "ofx|card-0|made-up-2"
            r.balance = -2_500
            r.balanceDate = balanceDate
            return [r]
        }
        Importer.apply(file(balanceDate: lastRow), fileName: "made-up.ofx", to: &d, today: lastRow)
        expect(of(d, card)?.isLate == true)
        let setAt = d.account(card.id)?.balanceSetAt

        // The same file again: no new row, no balance change, and the import doesn't count for the account.
        var again = d
        let same = Importer.apply(file(balanceDate: lastRow), fileName: "made-up.ofx", to: &again, today: today).record
        expect(same.added == 0 && same.duplicates == 1 && same.accountIDs == [], "\(same)")
        expect(again.account(card.id)?.balanceSetAt == setAt && again.account(card.id)?.balanceDate == lastRow)

        // Downloaded today: the statement's balance is as of Dec 6, so the card is through Dec 6 and not late.
        var later = d
        let r = Importer.apply(file(balanceDate: Day(2026, 12, 6)), fileName: "made-up.ofx", to: &later, today: today).record
        expect(r.added == 0 && r.accountIDs == [card.id], "\(r)")
        expect(of(later, card)?.through == Day(2026, 12, 6) && of(later, card)?.isLate == false, "\(String(describing: of(later, card)))")
        expect(later.account(card.id)?.balance == -2_500)
    }

    /// A typed-in charge dated before the balance day keeps counting when the same old file is imported again.
    func typedInSurvivesSameFile() {
        let (base, _, card) = household(owing: 2_500)
        var d = base
        d.transactions.removeAll { $0.accountID == card.id }
        var row = ParsedRow(accountText: "card-0", date: lastRow, description: "Made-up row 2", amount: -2_500, index: 0)
        row.externalID = "ofx|card-0|made-up-2"
        row.balance = -2_500
        Importer.apply([row], fileName: "made-up.ofx", to: &d, today: lastRow)
        d.accounts[1].balanceSetAt = Day(2026, 10, 9).date
        var t = Transaction(accountID: card.id, date: Day(2026, 10, 7), payee: "Typed in", amount: -1_000)
        t.recordedAt = Day(2026, 10, 10).date
        d.transactions.append(t)
        let before = ProjectionEngine.currentBalance(d.account(card.id)!, d.transactions, today: today)
        expect(before == -3_500, "\(before)")
        Importer.apply([row], fileName: "made-up.ofx", to: &d, today: today)
        expect(ProjectionEngine.currentBalance(d.account(card.id)!, d.transactions, today: today) == before)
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
                let onIt = d.rules.filter { $0.isActive && ($0.accountID == x.accountID || $0.toAccountID == x.accountID) }
                let cal = BusinessCalendar(years: (day.year - 1)...(day.year + 2), settings: d.settings)
                expect(onIt.allSatisfy { $0.occurrences(from: day, through: day.adding(days: 366), calendar: cal).isEmpty }, "\(x) on \(day)")
            }
            for a in d.accounts {
                expect(!d.lateBehind(a.id, in: f).contains { $0.isQuiet }, "\(a.name) on \(day)")
            }
        }
        expect(quietDays > 0, "the unused card was never quiet")
    }

    /// The demo household given the same made-up file twice: the second time leaves every balance and entry, and the
    /// total, as they were.
    func sameFileAgainMovesNothing() {
        let start = AppStates.today
        let base = Demo.make(today: start)
        // A made-up file for every account with an import key, imported once, then again.
        let rows = base.accounts.enumerated().compactMap { i, a -> ParsedRow? in
            guard let key = a.importKey, a.wealthsimpleID == nil else { return nil }
            var r = ParsedRow(accountText: key, date: start.adding(days: -1), description: "Made-up row \(i)", amount: -1_234, index: i)
            r.externalID = "made-up|\(i)"
            r.balance = a.balance - 1_234
            r.balanceDate = start
            return r
        }
        expect(!rows.isEmpty)
        var once = base
        Importer.apply(rows, fileName: "made-up.ofx", to: &once, today: start)
        var again = once
        Importer.apply(rows, fileName: "made-up.ofx", to: &again, today: start)
        let total = { (d: AppData) in d.accounts.reduce(Cents(0)) { $0 + ProjectionEngine.currentBalance($1, d.transactions, today: start) } }
        expect(again.accounts == once.accounts, "\(zip(again.accounts, once.accounts).filter { $0 != $1 })")
        // Pay and mortgage lines are made again on every import, with new ids; the entries themselves stay.
        let entries = { (d: AppData) in d.transactions.map { "\($0.id)|\($0.date)|\($0.amount)|\($0.accountID)" } }
        expect(entries(again) == entries(once), "the same file again changed an entry")
        expect(total(again) == total(once))
    }
}

extension QuietCardChecks: CheckList {
    static var checks: [Check] {
        [
            ("example", { QuietCardChecks().example() }),
            ("invariant", { QuietCardChecks().invariant() }),
            ("reExportMovesBalanceDay", { QuietCardChecks().reExportMovesBalanceDay() }),
            ("typedInSurvivesSameFile", { QuietCardChecks().typedInSurvivesSameFile() }),
            ("sameFileAgainMovesNothing", { QuietCardChecks().sameFileAgainMovesNothing() }),
        ]
    }
}
