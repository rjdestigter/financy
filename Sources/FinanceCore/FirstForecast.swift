import Foundation

/// The first thing the forecast has to say once setup is done: how the everyday account runs over the coming
/// weeks, the day it's lowest, and what comes in and goes out before then.
public struct FirstForecast: Sendable {
    public struct Pay: Hashable, Sendable {
        public var name: String
        public var amount: Cents
        public var date: Day
        public init(name: String, amount: Cents, date: Day) { self.name = name; self.amount = amount; self.date = date }
    }

    /// The account day-to-day money runs through.
    public var account: Account
    /// What's in it today: its last known balance and every transaction since. `movedSince` says there have been
    /// some, so the figure is later than the balance's own date.
    public var current: Cents
    public var movedSince: Bool
    /// Its balance at the end of each day, today first.
    public var days: [BalancePoint]
    /// The lowest of them, the earliest when it's that low more than once.
    public var tightest: BalancePoint
    /// The first day after it that the balance is higher again, when one is in sight: money has come in.
    public var relief: Day?
    /// The next money in that's scheduled, when any is.
    public var nextPay: Pay?
    /// What's scheduled to leave the account before the next pay (over the whole stretch when there's none), and
    /// the names of the biggest.
    public var goingOut: Cents
    public var goingOutNames: [String]
    /// Nothing is scheduled on the account, so the line is flat.
    public var isFlat: Bool
    /// Cards that owe money and have no way of being paid set up: their payments aren't in this.
    public var unpaidCards: [String]

    /// The account money comes and goes through: the chequing account with the most going through it, failing
    /// that, any bank account.
    public static func everyday(in data: AppData) -> Account? {
        let cash = data.accounts.filter(\.kind.isCash)
        let used = Dictionary(grouping: data.transactions, by: \.accountID).mapValues(\.count)
        return cash.filter({ $0.kind == .chequing }).max(by: { used[$0.id, default: 0] < used[$1.id, default: 0] })
            ?? cash.max(by: { used[$0.id, default: 0] < used[$1.id, default: 0] })
    }

    /// Nil when there's no bank account to forecast.
    public static func make(_ data: AppData, today: Day, days span: Int = 42) -> FirstForecast? {
        guard let account = everyday(in: data) else { return nil }
        let projection = ProjectionEngine.project(data, today: today, months: max(2, span / 30 + 1))
        let points = Array((projection.daily[account.id] ?? []).prefix(span + 1))
        guard let first = points.first else { return nil }
        let tightest = points.reduce(first) { $1.balance < $0.balance ? $1 : $0 }
        let end = today.adding(days: span)
        // As the account sees them: a transfer arriving from another account is kept with the one it leaves.
        let mine = projection.items(for: account.id).filter { $0.date >= today && $0.date <= end }.sorted { $0.date < $1.date }
        let income = Set(data.rules.filter { $0.direction == .income }.map(\.id))
        let pay = mine.first { item in
            guard item.amount > 0, case .rule(let id) = item.source else { return false }
            return income.contains(id)
        }
        let out = mine.filter { $0.amount < 0 && $0.date < (pay?.date ?? end.adding(days: 1)) }
        // What a card owes now, not what its last statement closed at.
        let owing = data.accounts.filter { card in
            card.kind == .creditCard && (card.cardHabit == nil || card.paidFrom == nil)
                && ProjectionEngine.currentBalance(card, data.transactions, today: today) < 0
        }
        let current = ProjectionEngine.currentBalance(account, data.transactions, today: today)
        return FirstForecast(account: account, current: current, movedSince: data.transactions.contains { ProjectionEngine.countsSinceBalance($0, account, today: today) }, days: points, tightest: tightest,
                             relief: points.first { $0.day > tightest.day && $0.balance > tightest.balance }?.day,
                             nextPay: pay.map { Pay(name: $0.name, amount: $0.amount, date: $0.date) },
                             goingOut: -out.reduce(0) { $0 + $1.amount },
                             goingOutNames: Array(out.sorted { $0.amount < $1.amount }.map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.prefix(3)),
                             isFlat: mine.isEmpty, unpaidCards: owing.map(\.name))
    }
}
