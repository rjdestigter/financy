import Foundation

/// One place a closed month's leftover can go, or one thing that can cover its overspending, as the Close sheet offers it.
public struct CloseChoice: Identifiable, Sendable {
    public enum Kind: Sendable { case pot, cushion, nextMonth }
    public var kind: Kind
    /// "Holiday fund", "January's Cushion" or "January's day to day".
    public var name: String
    public var destination: CloseDestination
    /// What it holds or plans now, and after the leftover moves in (or the overspending out).
    public var before: Cents
    public var after: Cents
    /// A pot's shortfall for what's next due out of it, and when (0 and nil otherwise).
    public var short: Cents = 0
    public var due: Day?
    public var id: String {
        switch destination {
        case .pot(let c): "pot-\(c)"
        case .category: "cushion"
        case .nextMonth: "next"
        }
    }
}

extension Category {
    /// The day-to-day category kept for surprises, which a closed month's leftover can go to.
    public static let cushionName = "Cushion"
}

extension AppData {
    /// The Close sheet's choices for `month`, which finished `left` under plan (negative: over): set-aside pots for a
    /// leftover only, those short of what's due first; the next open month's Cushion if it has one; that month's
    /// day-to-day money, always last.
    public func closeChoices(month: Day, left: Cents, projection p: Projection, today: Day) -> [CloseChoice] {
        var out: [CloseChoice] = []
        if left > 0 {
            let pots = BudgetEngine.pots(self, projection: p, month: today.firstOfMonth)
            out = pots.map { CloseChoice(kind: .pot, name: $0.category.name, destination: .pot($0.id), before: $0.balance,
                                         after: $0.balance + left, short: $0.short, due: $0.due) }
            // Pots short of what's due come first; the rest keep their order.
            out = out.filter { $0.short > 0 } + out.filter { $0.short <= 0 }
        }
        let next = firstOpenMonth(after: month)
        let nb = BudgetEngine.month(self, projection: p, month: next)
        if let cushion = nb.allNodes.first(where: { $0.kind == .dayToDay && $0.category.name == Category.cushionName }) {
            out.append(CloseChoice(kind: .cushion, name: "\(next.monthName)'s Cushion", destination: .category(cushion.id),
                                   before: cushion.ownPlanned, after: cushion.ownPlanned + left))
        }
        out.append(CloseChoice(kind: .nextMonth, name: "\(next.monthName)'s day to day", destination: .nextMonth,
                               before: nb.yoursToSpend, after: nb.yoursToSpend + left))
        return out
    }
}
