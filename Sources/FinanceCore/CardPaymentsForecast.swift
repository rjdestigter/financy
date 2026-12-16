import Foundation

extension CardPayments {
    /// Every card's payments in a forecast through `through`, each by its habit, from the items already in it and today's
    /// balances (`start`). A card paid from another card sees that card's payments too. One the paying account's balance
    /// already counts goes in `inBalance` instead and, by today, onto the card's balance today unless its own balance counts it.
    static func forecast(_ data: AppData, items: [ProjectedItem], start: inout [UUID: Cents], accounts: [UUID: Account],
                         skips: Settlements, today: Day, calendar cal: BusinessCalendar, through: Day,
                         stops: (from: Day, rules: Set<UUID>)?, inBalance: inout [ProjectedItem]) -> [ProjectedItem] {
        let later = creditsPastEnd(data, accounts: accounts, skips: skips, today: today, calendar: cal, through: through, stops: stops)
        var all = items, out: [ProjectedItem] = []
        for card in data.accounts where card.kind == .creditCard && card.paidFrom != nil && card.cardHabit != nil {
            let moved = CardMoves.saved(card)
            let paid = payments(card: card, balance: start[card.id] ?? card.balance,
                                moves: moves(onto: card.id, in: all) + moves(onto: card.id, in: later), recorded: data.transactions,
                                today: today, calendar: cal, through: through, ruleName: { data.rule($0)?.name })
                .filter { p in
                    guard let day = counted(p, by: accounts[p.accountID], moved: p.cardSlot.flatMap(moved.day(in:)), today: today,
                                            inBalance: &inBalance) else { return true }
                    if day <= today && !card.balanceCounts(day) { start[card.id, default: card.balance] -= p.amount }
                    return false
                }
            all += paid
            out += paid
        }
        return out
    }

    /// Whether the paying account's balance already counts a payment: it's as of the payment's day or later, the day you
    /// `moved` it to, or a late one's due day. Once that day has gone by, only a balance as of that very day counts it: set
    /// later, with the card still owing it, it wasn't paid. One counted by today goes in `inBalance` on its day.
    /// Returns the day it counts as paid, or nil when it's still to come.
    static func counted(_ it: ProjectedItem, by payer: Account?, moved: Day?, today: Day, inBalance: inout [ProjectedItem]) -> Day? {
        let day = moved ?? (it.isLate ? it.nominal : it.date)
        guard let payer, day < today ? payer.balanceDate == day : payer.balanceCounts(day) else { return nil }
        if day <= today {
            var kept = it
            kept.date = day
            kept.isLate = false
            inBalance.append(kept)
        }
        return day
    }

    /// Scheduled credits onto a card paid by statement after the forecast ends, up to the due day of the last statement
    /// closing in it: a move can bring that payment in, and its amount mustn't depend on where the forecast ends.
    static func creditsPastEnd(_ data: AppData, accounts: [UUID: Account], skips: Settlements, today: Day, calendar cal: BusinessCalendar,
                               through: Day, stops: (from: Day, rules: Set<UUID>)?) -> [ProjectedItem] {
        var reach: [UUID: Day] = [:]
        for card in data.accounts where card.kind == .creditCard && card.paidFrom != nil {
            if case .statementInFull(let s, let d)? = card.cardHabit {
                reach[card.id] = StatementDays(statementDay: s, dueDay: d).creditsReach(through: through)
            }
        }
        guard !reach.isEmpty else { return [] }
        var s = ScheduledItems(skips: skips, accounts: accounts, today: today)
        // A pay's amount isn't worked out past the end, so pays are left out.
        for r in data.rules where RuleForecast.schedules(r) && data.job(forRule: r.id) == nil {
            let cards = [r.accountID] + (r.direction == .transfer ? [r.toAccountID].compactMap { $0 } : [])
            guard let last = cards.compactMap({ reach[$0] }).max(), last > through else { continue }
            let received = r.amountFromBills ? r.billsByPayment(calendar: cal) : [:]
            for o in r.occurrences(from: through.adding(days: 1), through: last, calendar: cal) {
                if let stops, stops.rules.contains(r.id), o.actual >= stops.from { continue }
                let e = r.expectedPayment(on: o.nominal, received: received, inflation: data.inflationRate)
                guard e.amount != 0 else { continue }
                s.add(r, o: o, e, isPay: false)
            }
        }
        return s.items.filter { it in
            let onto = it.amount > 0 ? it.accountID : it.toAccountID
            return onto.flatMap { reach[$0] }.map { it.date <= $0 } ?? false
        }
    }
}
