import Foundation

extension Account {
    /// Counted in cash on hand: chequing, savings or cash, unless left out in Settings.
    public var countsAsCashOnHand: Bool { kind.isCash && includeInCash }
}

/// Each account's balance today and the totals made from it, the one rule the screens, the assistant's tools and the
/// app's states all show.
extension AppData {
    /// An account's balance today, as the screens and get_balances show it: the forecast's at the end of today
    /// (so it counts what's still expected today); the recorded balance for an account the forecast doesn't cover.
    public func balanceToday(_ a: Account, _ p: Projection, today: Day) -> Cents {
        p.daily[a.id]?.first?.balance ?? ProjectionEngine.currentBalance(a, transactions, today: today)
    }

    /// The cash accounts counted in cash on hand, added up.
    public func cashOnHand(_ p: Projection, today: Day) -> Cents {
        accounts.filter(\.countsAsCashOnHand).reduce(0) { $0 + balanceToday($1, p, today: today) }
    }

    /// What's owed on credit cards, as a positive number. A card in credit owes nothing and takes nothing off.
    public func cardsOwed(_ p: Projection, today: Day) -> Cents {
        -accounts.filter { $0.kind == .creditCard }.reduce(0) { $0 + min(balanceToday($1, p, today: today), 0) }
    }

    /// Every account added up, debts taking away.
    public func netWorth(_ p: Projection, today: Day) -> Cents {
        accounts.reduce(0) { $0 + balanceToday($1, p, today: today) }
    }
}
