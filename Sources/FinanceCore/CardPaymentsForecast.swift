import Foundation

extension CardPayments {
    /// Every card's payments in a forecast through `through`, each by its habit, from the items already in it and today's
    /// balances (`start`). A card paid from another card sees that card's payments too.
    static func forecast(_ data: AppData, items: [ProjectedItem], start: [UUID: Cents], accounts: [UUID: Account], skips: Settlements,
                         today: Day, calendar cal: BusinessCalendar, through: Day,
                         stops: (from: Day, rules: Set<UUID>)?) -> [ProjectedItem] {
        let later = creditsPastEnd(data, accounts: accounts, skips: skips, today: today, calendar: cal, through: through, stops: stops)
        var all = items, out: [ProjectedItem] = []
        for card in data.accounts where card.kind == .creditCard && card.paidFrom != nil && card.cardHabit != nil {
            let paid = payments(card: card, balance: start[card.id] ?? card.balance,
                                moves: moves(onto: card.id, in: all) + moves(onto: card.id, in: later), recorded: data.transactions,
                                today: today, calendar: cal, through: through, ruleName: { data.rule($0)?.name })
            all += paid
            out += paid
        }
        return out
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
