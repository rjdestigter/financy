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
                var p = payment(card, payer, balanceDay, paid, "Covers \(name)")
                p.id += "|\(c.rule)|\(c.nominal)"
                out.append(p)
            }
            if owed > 0 { out.append(payment(card, payer, balanceDay, owed, "Pays off today's balance")) }
            // In order, a credit first on a day: each comes off the next charge.
            for m in moves.sorted(by: { ($0.date, $0.amount > 0 ? 0 : 1, $0.id) < ($1.date, $1.amount > 0 ? 0 : 1, $1.id) }) {
                if m.amount > 0 { credit += m.amount; continue }
                let used = min(credit, -m.amount)
                credit -= used
                let d = cal.adjust(m.date.adding(days: lag), .after, .bank)
                // Past `through` too, until it's placed: a move can bring it back in.
                guard -m.amount > used else { continue }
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
            let days = StatementDays(statementDay: stmtDay, dueDay: dueDay)
            func statementDate(after d: Day) -> Day { days.closing(onOrAfter: d) }
            func statedDue(after s: Day) -> Day { days.statedDue(after: s) }
            func dueDate(after s: Day) -> Day { cal.adjust(statedDue(after: s), .before, .bank) }
            let firstStmt = statementDate(after: today)
            let lastStmt = days.closing(before: firstStmt)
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
            // A statement's payment can move from its close to its due date; one that's late, up to the day before the next
            // statement closes, after which what's left of it is on that one.
            var chain: [Placing] = []
            if current > 0 {
                let late = statedDue(after: lastStmt) < today
                chain.append(Placing(index: out.count, key: .statement(closing: lastStmt), floor: lastStmt, floorIs: .close,
                                     ceiling: late ? firstStmt.adding(days: -1) : max(dueDate(after: lastStmt), currentDue),
                                     limit: late ? .nextStatement : .due))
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
                if pay > 0 {
                    chain.append(Placing(index: out.count, key: .statement(closing: s), floor: s, floorIs: .close, ceiling: d, limit: .due))
                    out.append(payment(card, payer, d, pay, "Pays the statement closing \(s.short)"))
                }
                running += pay
            }
            place(chain, in: &out, moved)
            out.removeAll { $0.date > through }
        }
        return out
    }

    /// The days a card paid by statement closes and is due, from its statement and due days of the month.
    struct StatementDays {
        var statementDay: Int
        var dueDay: Int

        /// The statement that closes on `d`, or the next one after it.
        func closing(onOrAfter d: Day) -> Day {
            let s = Day.clamped(year: d.year, month: d.month, day: statementDay)
            return s < d ? s.adding(months: 1) : s
        }

        /// The statement that closed the month before the one closing on `s`.
        func closing(before s: Day) -> Day {
            let b = s.adding(months: -1)
            return Day.clamped(year: b.year, month: b.month, day: statementDay)
        }

        /// The day the statement closing on `s` is due, before it moves to a business day.
        func statedDue(after s: Day) -> Day {
            let x = Day.clamped(year: s.year, month: s.month, day: dueDay)
            guard x <= s else { return x }
            let next = s.adding(months: 1)
            return Day.clamped(year: next.year, month: next.month, day: dueDay)
        }

        /// How far a forecast through `through` gathers credits: the stated due day of the last statement that closes by
        /// then, as a move can bring that payment into it, and its credits up to that day come off it.
        func creditsReach(through: Day) -> Day {
            let next = closing(onOrAfter: through)
            return statedDue(after: next == through ? next : closing(before: next))
        }
    }

    /// A pay-as-you-go payment covering one scheduled item's charge, by where it is in the payments worked out.
    struct ChargePayment {
        var index: Int
        var rule: UUID
        var nominal: Day
        /// The charge's day: it isn't paid before that.
        var earliest: Day
    }

    /// Gives each charge's payment its slot and puts a moved one on its day, the item's charges in order. Two charges of an
    /// item on one date can't be told apart, so neither gets a slot.
    static func placeCharges(_ charges: [ChargePayment], in out: inout [ProjectedItem], _ moved: CardMoves) {
        for (_, all) in Dictionary(grouping: charges, by: \.rule) {
            let count = Dictionary(all.map { ($0.nominal, 1) }, uniquingKeysWith: +)
            let mine = all.filter { count[$0.nominal] == 1 }
            place(mine.sorted { $0.nominal < $1.nominal }.map {
                Placing(index: $0.index, key: .charge(rule: $0.rule, nominal: $0.nominal), floor: $0.earliest, floorIs: .charge,
                        ceiling: nil, limit: .nextPayment)
            }, in: &out, moved)
        }
    }

    /// One payment in a run that stays in order (one item's charges, or a card's statements): its own bounds, before its
    /// neighbours'. With no `ceiling`, the next payment bounds it, or a reach past its usual day for the last.
    struct Placing {
        var index: Int
        var key: CardPaymentKey
        var floor: Day
        var floorIs: CardPaymentSlot.Floor
        var ceiling: Day?
        var limit: CardPaymentSlot.Limit
    }

    /// Puts each moved payment of a run on its day, each after the one before and before the one after, as they fall with
    /// their own moves; a move that no longer fits is ignored. Gives each its slot, the days it can go on now.
    static func place(_ run: [Placing], in out: inout [ProjectedItem], _ moved: CardMoves) {
        guard !run.isEmpty else { return }
        var earliest: [Day] = [], floorIs: [CardPaymentSlot.Floor] = [], on: [Day] = []
        for (k, p) in run.enumerated() {
            let planned = out[p.index].date
            let after = k > 0 ? on[k - 1].adding(days: 1) : nil
            let e = max(p.floor, after ?? p.floor)
            earliest.append(e)
            floorIs.append(e > p.floor ? .previous : p.floorIs)
            let to = moved.day(p.key) ?? planned
            on.append(to >= e && to <= (p.ceiling ?? to) ? to : planned)
        }
        var next: Day? = nil
        for (k, p) in run.enumerated().reversed() {
            let planned = out[p.index].date
            var latest = p.ceiling ?? planned.adding(days: CardPaymentMove.reachWithoutNext)
            var limit = p.limit
            if let n = next?.adding(days: -1), n < latest { latest = n; limit = .nextPayment }
            if on[k] > latest { on[k] = planned }
            let slot = CardPaymentSlot(key: p.key, planned: planned, earliest: earliest[k], latest: latest, floor: floorIs[k], limit: limit)
            out[p.index] = moved.apply(out[p.index], slot)
            next = out[p.index].date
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
