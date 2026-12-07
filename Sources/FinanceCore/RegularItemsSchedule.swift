import Foundation

extension AppData {
    /// Adds a found item to the scheduled items and ties the transactions it was found in to it, each to the date
    /// it answered, so they aren't expected again. A transfer's two sides are marked as a move between accounts.
    @discardableResult
    public mutating func schedule(_ item: RegularItem) -> RecurringRule {
        let rule = RecurringRule(name: item.name, direction: item.direction, amount: .fixed(item.amount), schedule: item.schedule,
                                 accountID: item.accountID, toAccountID: item.toAccountID, categoryID: item.categoryID,
                                 matchText: item.matchText, isEstimate: item.varies)
        rules.append(rule)

        let mine = Set(item.transactionIDs)
        let dated = transactions.indices.filter { mine.contains(transactions[$0].id) && transactions[$0].ruleID == nil }
            .sorted { transactions[$0].date < transactions[$1].date }
        guard let firstDay = dated.first.map({ transactions[$0].date }), let lastDay = dated.last.map({ transactions[$0].date }) else { return rule }
        let window = ProjectionEngine.matchWindowDays
        let calendar = BusinessCalendar(years: (firstDay.year - 1)...(lastDay.year + 1), settings: settings)
        let expected = item.schedule.occurrences(from: firstDay.adding(days: -window), through: lastDay.adding(days: window), calendar: calendar)
        var free = [Bool](repeating: true, count: expected.count)
        for i in dated {
            let day = transactions[i].date
            var pick: Int?
            for (k, o) in expected.enumerated() where free[k] {
                let off = abs(o.actual.days(until: day))
                if off <= window, pick.map({ off < abs(expected[$0].actual.days(until: day)) }) ?? true { pick = k }
            }
            guard let k = pick else { continue }
            free[k] = false
            transactions[i].ruleID = rule.id
            transactions[i].fulfills = expected[k].nominal
            if item.direction == .transfer {
                // A move between accounts is filed as that: there's no category to ask for.
                transactions[i].isTransfer = true
                transactions[i].needsReview = false
                // Its other side: the same amount the other way, in the account it goes to.
                if let to = item.toAccountID, let side = transactions.indices.first(where: {
                    transactions[$0].accountID == to && transactions[$0].amount == -transactions[i].amount && !transactions[$0].isTransfer
                        && abs(transactions[$0].date.days(until: day)) <= 3
                }) {
                    transactions[side].isTransfer = true
                    transactions[side].needsReview = false
                }
            } else if transactions[i].categoryID == nil, let category = item.categoryID {
                transactions[i].categoryID = category
                transactions[i].needsReview = false
            }
        }
        return rule
    }
}
