import Foundation
import FinanceCore

/// A day or a week at a glance: balances going in and coming out, and what moved them.
struct SnapshotChecks {
    let today = Day(2026, 12, 5) // a Saturday

    /// For every account but the mortgage (which moves by principal, not by the payment), the balance going in plus
    /// everything in the list for it comes to the balance coming out: in a past week, this week and a later one.
    func balancesAddUp() {
        let d = Demo.make(today: today)
        let p = ProjectionEngine.project(d, today: today)
        let mortgage = d.mortgage?.accountID
        for start in [Day(2026, 11, 2), today.startOfWeek(firstWeekday: 7), Day(2027, 1, 10), today, Day(2026, 11, 20)] {
            let end = start == today || start == Day(2026, 11, 20) ? start : start.adding(days: 6)
            let s = SnapshotEngine.snapshot(d, p, from: start, through: end)
            for a in d.accounts where a.id != mortgage {
                guard let b = s.balance(a.id), let open = b.opening, let close = b.closing else {
                    expect(false, "\(a.name) has balances \(start)"); continue
                }
                let moved = s.entries.filter { $0.kind != .skipped }.reduce(0) { sum, e in
                    sum + (e.accountID == a.id ? e.amount : e.toAccountID == a.id ? -e.amount : 0)
                }
                expect(open + moved == close, "\(a.name) \(start)…\(end): \(open) + \(moved) ≠ \(close)")
            }
        }
        // Today's balance going out is the forecast's, which the rest of the app shows.
        let s = SnapshotEngine.snapshot(d, p, from: today, through: today)
        for a in d.accounts { expect(s.balance(a.id)?.closing == p.balance(a.id, on: today), "\(a.name) today") }
        expect(s.containsToday && !s.isPast && !s.isFuture, "today")
    }

    /// A past day's balance matches the bank's when the statement has one, and the mortgage follows its schedule.
    func pastBalances() {
        var d = Demo.make(today: today)
        let chequing = d.accounts.first { $0.kind == .chequing }!
        let p = ProjectionEngine.project(d, today: today)
        // Work out what the bank would have said after each past day, from today's balance back.
        let past = d.transactions.filter { $0.accountID == chequing.id && $0.date < today }.sorted { $0.date < $1.date }
        expect(past.count > 10, "demo has chequing history")
        let day = past[past.count / 2].date
        let later = d.transactions.filter { $0.accountID == chequing.id && $0.date > day && $0.date <= today }.reduce(0) { $0 + $1.amount }
        let s = SnapshotEngine.snapshot(d, p, from: day, through: day)
        expect(s.balance(chequing.id)?.closing == chequing.balance - later, "chequing on \(day): \(String(describing: s.balance(chequing.id)?.closing))")
        // Before the history starts, the balance isn't known.
        let first = past.first!.date.adding(days: -3)
        let early = SnapshotEngine.snapshot(d, p, from: first, through: first)
        expect(early.balance(chequing.id)?.closing == nil, "no history that far back")
        // A balance set later counts typed-in entries after it the same way the app does.
        let i = d.accounts.firstIndex { $0.id == chequing.id }!
        d.accounts[i].balanceDate = today.adding(days: -2)
        d.accounts[i].balance = 100_000
        let p2 = ProjectionEngine.project(d, today: today)
        let s2 = SnapshotEngine.snapshot(d, p2, from: today.adding(days: -2), through: today.adding(days: -2))
        expect(s2.balance(chequing.id)?.closing == 100_000, "the day the balance was set: \(String(describing: s2.balance(chequing.id)?.closing))")
        // The mortgage: what's owed after its payments.
        if let m = d.mortgage {
            let mid = SnapshotEngine.snapshot(d, p, from: m.balanceDate, through: m.balanceDate)
            expect(mid.balance(m.accountID)?.closing == -m.balance, "mortgage on its balance date")
            let before = SnapshotEngine.snapshot(d, p, from: m.balanceDate.adding(days: -1), through: m.balanceDate.adding(days: -1))
            expect(before.balance(m.accountID)?.closing == -m.balance && before.balance(m.accountID)?.approximate == true,
                   "mortgage before its balance date: that balance, roughly")
        }
        // An investment with no history is roughly its last value; today's value is exact.
        if let home = d.accounts.first(where: { $0.kind == .asset }) {
            let back = SnapshotEngine.snapshot(d, p, from: home.balanceDate.adding(days: -10), through: home.balanceDate.adding(days: -10))
            expect(back.balance(home.id)?.closing != nil && back.balance(home.id)?.approximate == true, "home before its update")
            let now = SnapshotEngine.snapshot(d, p, from: today, through: today)
            expect(now.balance(home.id)?.approximate == false, "home today is exact")
        }
    }

    /// Money in and out leave out moves between your own accounts and investment growth; a transfer typed in by
    /// hand shows once; spending adds up to no more than what went out.
    func totals() {
        var d = Demo.make(today: today)
        let chequing = d.accounts.first { $0.kind == .chequing }!
        let savings = d.accounts.first { $0.kind == .savings }!
        let pair = UUID()
        var out = Transaction(accountID: chequing.id, date: today.adding(days: -1), payee: "To savings", amount: -50_000, isTransfer: true)
        out.pairID = pair; out.recordedAt = Date()
        var into = Transaction(accountID: savings.id, date: today.adding(days: -1), payee: "To savings", amount: 50_000, isTransfer: true)
        into.pairID = pair; into.recordedAt = Date()
        d.transactions += [out, into]
        let p = ProjectionEngine.project(d, today: today, months: 3)
        let s = SnapshotEngine.snapshot(d, p, from: Day(2026, 11, 29), through: Day(2027, 1, 31))
        let shown = s.entries.filter { $0.name == "To savings" && $0.date == today.adding(days: -1) }
        expect(shown.count == 1 && shown[0].accountID == chequing.id && shown[0].toAccountID == savings.id, "one row for the transfer: \(shown.count)")
        let counted = s.entries.filter { $0.kind != .skipped && !$0.isTransfer && !$0.isGrowth }
        expect(s.moneyIn == counted.reduce(0) { $0 + max($1.amount, 0) }, "money in")
        expect(s.moneyOut == counted.reduce(0) { $0 - min($1.amount, 0) }, "money out")
        expect(s.entries.contains { $0.isGrowth }, "growth is listed")
        expect(s.entries.contains { $0.isPay }, "pay is marked")
        // A recorded mortgage payment is split into categories, so it counts as money out, as in the budget.
        let paid = s.entries.filter { $0.kind == .recorded && $0.name.localizedCaseInsensitiveContains("mortgage") && $0.amount < 0 }
        expect(!paid.isEmpty && paid.allSatisfy { !$0.isTransfer }, "mortgage payments count: \(paid.map(\.name))")
        let spent = s.spending.reduce(0) { $0 + $1.amount }
        expect(spent > 0 && spent <= s.moneyOut, "spending \(spent) of \(s.moneyOut)")
        expect(s.days.count == 64 && s.days.reduce(0) { $0 + $1.moneyIn } == s.moneyIn, "days add up")
        // Past the forecast's end there's no balance.
        let far = SnapshotEngine.snapshot(d, p, from: p.through.adding(days: 3), through: p.through.adding(days: 3))
        expect(far.beyondForecast && far.balance(chequing.id)?.closing == nil, "beyond the forecast")
    }

    /// A past month, this one and a later one: every day is there, the days add up to the month's totals, and
    /// the month ends on its last day's cash.
    func months() {
        let d = Demo.make(today: today)
        let p = ProjectionEngine.project(d, today: today)
        for first in [Day(2026, 11, 1), Day(2026, 12, 1), Day(2027, 2, 1)] {
            let s = SnapshotEngine.snapshot(d, p, from: first, through: first.lastOfMonth)
            expect(s.days.map(\.day) == (0..<Day.daysIn(first.year, first.month)).map { first.adding(days: $0) },
                   "every day of \(first)")
            expect(s.days.reduce(0) { $0 + $1.moneyIn } == s.moneyIn, "money in \(first)")
            expect(s.days.reduce(0) { $0 + $1.moneyOut } == s.moneyOut, "money out \(first)")
            expect(s.cashClosing != nil && s.days.last?.cash == s.cashClosing, "cash at the end of \(first)")
        }
    }

    /// Weeks start on the day your Mac's calendar says.
    func weekStarts() {
        expect(today.startOfWeek(firstWeekday: 7) == Day(2026, 11, 29), "Sunday")
        expect(today.startOfWeek(firstWeekday: 1) == Day(2026, 11, 30), "Monday")
        expect(Day(2026, 11, 29).startOfWeek(firstWeekday: 7) == Day(2026, 11, 29), "a Sunday starts its own week")
    }
}

/// Checks the snapshot against a real data file: balances add up week by week, and how long it takes.
func snapshotReport(_ path: String) {
    guard var d = try? DataFile(url: URL(fileURLWithPath: path)).load() else { print("no file"); return }
    d.migrate()
    let today = Day.today()
    let p = ProjectionEngine.project(d, today: today)
    let mortgage = d.mortgage?.accountID
    var bad = 0, checked = 0, unknown = 0
    let t0 = Date()
    for w in -12...12 {
        let start = today.startOfWeek(firstWeekday: 7).adding(days: 7 * w)
        let s = SnapshotEngine.snapshot(d, p, from: start, through: start.adding(days: 6))
        for a in d.accounts where a.id != mortgage {
            guard let b = s.balance(a.id), let o = b.opening, let c = b.closing else { unknown += 1; continue }
            let moved = s.entries.filter { $0.kind != .skipped }.reduce(0) { $0 + ($1.accountID == a.id ? $1.amount : $1.toAccountID == a.id ? -$1.amount : 0) }
            checked += 1
            if o + moved != c { bad += 1; print("snap mismatch", a.kind, start, o, moved, c) }
        }
        if w == 0 || w == -1 || w == 1 {
            print("snap week", start, "entries", s.entries.count, "in", s.moneyIn / 100, "out", s.moneyOut / 100,
                  "groups", s.spending.count, "lows", s.lows.count, "cash", (s.cashOpening ?? 0) / 100, "→", (s.cashClosing ?? 0) / 100)
        }
    }
    let m = SnapshotEngine.snapshot(d, p, from: today.firstOfMonth, through: today.lastOfMonth)
    print("snap checked", checked, "bad", bad, "unknown", unknown, "month days", m.days.count,
          "time", String(format: "%.3f", Date().timeIntervalSince(t0)), "s for 25 weeks + a month")
}

extension SnapshotChecks: CheckList {
    static var checks: [Check] {
        [
            ("balancesAddUp", { SnapshotChecks().balancesAddUp() }),
            ("pastBalances", { SnapshotChecks().pastBalances() }),
            ("totals", { SnapshotChecks().totals() }),
            ("weekStarts", { SnapshotChecks().weekStarts() }),
            ("months", { SnapshotChecks().months() }),
        ]
    }
}
