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
    /// `recorded`: the entries recorded so far, which tell what's on the current statement. `ruleName`: a scheduled
    /// item's name, for a charge that's posted. A payment you moved (`Account.movedCardPayments`) goes on its day.
    public static func payments(card: Account, balance: Cents, moves: [ProjectedItem], recorded: [Transaction], today: Day,
                         calendar cal: BusinessCalendar, through: Day, ruleName: (UUID) -> String? = { _ in nil }) -> [ProjectedItem] {
        guard let payer = card.paidFrom, let habit = card.cardHabit else { return [] }
        let moved = CardMoves(card, today: today)
        var out: [ProjectedItem] = []
        switch habit {
        case .payAsYouGo(let lag):
            var credit = max(balance, 0)
            var owed = max(-balance, 0)
            let balanceDay = cal.adjust(today.adding(days: lag), .after, .bank)
            // A posted charge whose payment you moved is paid on its own day, out of what's owed today.
            var charges: [ChargePayment] = []
            for c in moved.charges where owed > 0 {
                guard let t = recorded.first(where: { $0.accountID == card.id && $0.ruleID == c.rule && $0.fulfills == c.nominal
                    && $0.amount < 0 && $0.date <= today }) else { continue }
                let paid = min(-t.amount, owed)
                owed -= paid
                let name = (ruleName(c.rule) ?? t.payee).lowercased()
                charges.append(ChargePayment(index: out.count, rule: c.rule, nominal: c.nominal, earliest: t.date))
                out.append(payment(card, payer, balanceDay, paid, "Covers \(name)"))
            }
            if owed > 0 { out.append(payment(card, payer, balanceDay, owed, "Pays off today's balance")) }
            // In order, a credit first on a day: each comes off the next charge.
            for m in moves.sorted(by: { ($0.date, $0.amount > 0 ? 0 : 1, $0.id) < ($1.date, $1.amount > 0 ? 0 : 1, $1.id) }) {
                if m.amount > 0 { credit += m.amount; continue }
                let used = min(credit, -m.amount)
                credit -= used
                let d = cal.adjust(m.date.adding(days: lag), .after, .bank)
                guard -m.amount > used, d <= through else { continue }
                let less = used > 0 ? ", less \(Money.format(used)) in credit" : ""
                if case .rule(let id) = m.source {
                    charges.append(ChargePayment(index: out.count, rule: id, nominal: m.nominal, earliest: m.date))
                }
                out.append(payment(card, payer, d, -m.amount - used, "Covers \(m.name.lowercased())\(less)"))
            }
            placeCharges(charges, in: &out, moved)
            out.removeAll { $0.date > through }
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
            // A statement's payment can move from its close to its due date; one that's late, up to the next payment.
            func nextPayment(after s: Day) -> Day { max(dueDate(after: statementDate(after: s.adding(days: 1))), today) }
            if current > 0 {
                let late = statedDue(after: lastStmt) < today
                let latest = late ? nextPayment(after: lastStmt).adding(days: -1) : max(dueDate(after: lastStmt), currentDue)
                let slot = CardPaymentSlot(key: .statement(closing: lastStmt), planned: currentDue, earliest: lastStmt,
                                           latest: latest, latestIsDue: !late)
                out.append(moved.apply(payment(card, payer, currentDue, current, "Pays the current statement",
                                               due: late ? dueDate(after: lastStmt) : nil), slot))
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
                let slot = CardPaymentSlot(key: .statement(closing: s), planned: d, earliest: s, latest: d, latestIsDue: true)
                let p = moved.apply(payment(card, payer, d, pay, "Pays the statement closing \(s.short)"), slot)
                if pay > 0 && p.date <= through { out.append(p) }
                running += pay
            }
        }
        return out
    }

    /// A pay-as-you-go payment covering one scheduled item's charge, by where it is in the payments worked out.
    struct ChargePayment {
        var index: Int
        var rule: UUID
        var nominal: Day
        /// The charge's day: it isn't paid before that.
        var earliest: Day
    }

    /// Gives each charge's payment its slot and puts a moved one on its day. Each item's last first, since a payment
    /// stays before the item's next one, wherever that is.
    static func placeCharges(_ charges: [ChargePayment], in out: inout [ProjectedItem], _ moved: CardMoves) {
        for (_, mine) in Dictionary(grouping: charges, by: \.rule) {
            var next: Day? = nil
            for c in mine.sorted(by: { $0.nominal > $1.nominal }) {
                let planned = out[c.index].date
                let latest = next?.adding(days: -1) ?? planned.adding(days: CardPaymentMove.reachWithoutNext)
                let slot = CardPaymentSlot(key: .charge(rule: c.rule, nominal: c.nominal), planned: planned, earliest: c.earliest,
                                           latest: latest, latestIsDue: false)
                out[c.index] = moved.apply(out[c.index], slot)
                next = out[c.index].date
            }
        }
    }

    /// One payment from `payer` into the card. With `due`, it's late: due then, paid on `d`.
    static func payment(_ card: Account, _ payer: UUID, _ d: Day, _ amount: Cents, _ detail: String, due: Day? = nil) -> ProjectedItem {
        ProjectedItem(id: "card|\(card.id)|\(d)|\(detail)|\(amount)", date: d, nominal: due ?? d,
                      name: "\(card.name) payment", detail: detail, accountID: payer, amount: -amount,
                      toAccountID: card.id, categoryID: nil,
                      source: .cardPayment(card.id), isEstimate: false, isTransfer: true, isLate: due != nil, movedReason: nil)
    }
}
