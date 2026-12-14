import Foundation

/// A credit card's payments in the forecast, by its habit: each charge paid off a few days later, or each statement
/// paid in full on its due date.
public enum CardPayments {
    /// Charges and credits still to come on a card, signed for the card: a transfer into it is a credit.
    public static func moves(onto card: UUID, in items: [ProjectedItem]) -> [ProjectedItem] {
        items.compactMap { it -> ProjectedItem? in
            if it.accountID == card { return it.amount != 0 ? it : nil }
            guard it.toAccountID == card, it.amount != 0 else { return nil }
            var m = it
            m.amount = -it.amount
            return m
        }
    }

    /// What the card's habit pays from its account, for `balance` today and what's still to come on it (`moves`).
    /// A credit (a refund, cash back, a transfer into it) comes off what's paid, as does a balance in credit today.
    /// `recorded`: the entries recorded so far, which tell what's on the current statement.
    public static func payments(card: Account, balance: Cents, moves: [ProjectedItem], recorded: [Transaction], today: Day,
                         calendar cal: BusinessCalendar, through: Day) -> [ProjectedItem] {
        guard let payer = card.paidFrom, let habit = card.cardHabit else { return [] }
        var out: [ProjectedItem] = []
        switch habit {
        case .payAsYouGo(let lag):
            var credit = max(balance, 0)
            if balance < 0 {
                let d = cal.adjust(today.adding(days: lag), .after, .bank)
                out.append(payment(card, payer, d, -balance, "Pays off today's balance"))
            }
            // In order, a credit first on a day: each comes off the next charge.
            for m in moves.sorted(by: { ($0.date, $0.amount > 0 ? 0 : 1, $0.id) < ($1.date, $1.amount > 0 ? 0 : 1, $1.id) }) {
                if m.amount > 0 { credit += m.amount; continue }
                let used = min(credit, -m.amount)
                credit -= used
                let d = cal.adjust(m.date.adding(days: lag), .after, .bank)
                guard -m.amount > used, d <= through else { continue }
                let less = used > 0 ? ", less \(Money.format(used)) in credit" : ""
                out.append(payment(card, payer, d, -m.amount - used, "Covers \(m.name.lowercased())\(less)"))
            }
        case .statementInFull(let stmtDay, let dueDay):
            // Group charges and credits by statement period; pay each on the following due date.
            func statementDate(after d: Day) -> Day {
                var s = Day.clamped(year: d.year, month: d.month, day: stmtDay)
                if s < d { s = s.adding(months: 1) }
                return s
            }
            // The due date itself, before it moves to a business day.
            func statedDue(after s: Day) -> Day {
                var x = Day.clamped(year: s.year, month: s.month, day: dueDay)
                if x <= s {
                    let next = s.adding(months: 1)
                    x = Day.clamped(year: next.year, month: next.month, day: dueDay)
                }
                return x
            }
            func dueDate(after s: Day) -> Day { cal.adjust(statedDue(after: s), .before, .bank) }
            let firstStmt = statementDate(after: today)
            let before = firstStmt.adding(months: -1)
            let lastStmt = Day.clamped(year: before.year, month: before.month, day: stmtDay)
            // What's owed now splits at the last statement. What was owed when it closed, less what's been paid
            // or credited since, is the current statement. Purchases recorded since go on the next one. A balance
            // already includes what's dated on or before its day, so every recorded entry since the close is in
            // today's balance.
            let since = recorded.filter { $0.accountID == card.id && $0.date > lastStmt && $0.date <= today }
            let atClose = balance - since.reduce(0) { $0 + $1.amount }
            let creditedSince = since.reduce(0) { $0 + max($1.amount, 0) }
            // Credits still to come after a statement closes, up to the day it's paid, come off its payment too.
            func creditsComing(after s: Day, through d: Day) -> Cents {
                moves.reduce(0) { $1.date > s && $1.date <= d ? $0 + max($1.amount, 0) : $0 }
            }
            let currentDue = max(dueDate(after: lastStmt), today)
            let current = max(-atClose - creditedSince - creditsComing(after: lastStmt, through: currentDue), 0)
            // Paid on its due date, or today when that's gone by, as other payments whose day has gone by are: late once
            // the due date itself has gone by, not when it only moved back to a business day before today.
            if current > 0 {
                let late = statedDue(after: lastStmt) < today
                out.append(payment(card, payer, currentDue, current, "Pays the current statement",
                                   due: late ? dueDate(after: lastStmt) : nil))
            }
            // Each statement after that: the balance when it closes, what's left over from the one before
            // included, credit carried forward, less credits before it's paid. One that's in credit or at zero
            // isn't paid.
            var byStatement: [Day: Cents] = [:]
            for m in moves { byStatement[statementDate(after: m.date), default: 0] += m.amount }
            var running = balance + current
            for s in Set(byStatement.keys).union([firstStmt]).sorted() {
                running += byStatement[s] ?? 0
                guard running < 0 else { continue }
                // A due date moved back to a business day can be before today when the statement closes today.
                let d = max(dueDate(after: s), today)
                let pay = max(-running - creditsComing(after: s, through: d), 0)
                if pay > 0 && d <= through { out.append(payment(card, payer, d, pay, "Pays the statement closing \(s.short)")) }
                running += pay
            }
        }
        return out
    }

    /// One payment from `payer` into the card. With `due`, it's late: due then, paid on `d`.
    static func payment(_ card: Account, _ payer: UUID, _ d: Day, _ amount: Cents, _ detail: String, due: Day? = nil) -> ProjectedItem {
        ProjectedItem(id: "card|\(card.id)|\(d)|\(detail)|\(amount)", date: d, nominal: due ?? d,
                      name: "\(card.name) payment", detail: detail, accountID: payer, amount: -amount,
                      toAccountID: card.id, categoryID: nil,
                      source: .cardPayment(card.id), isEstimate: false, isTransfer: true, isLate: due != nil, movedReason: nil)
    }
}
