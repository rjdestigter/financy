import Foundation

/// Where a category shows on the Budget.
public enum BudgetPlace: Hashable, Sendable {
    /// A day-to-day row of its own.
    case ownRow
    /// No row of its own: it shares the plan of the row it's folded into, named.
    case shares(String)
    /// Under "Not in your budget": no plan of its own and none above it to share.
    case notInBudget
    /// Under Bills and fixed, or Set aside.
    case elsewhere(BudgetKind)

    public static func of(_ id: UUID, in b: BudgetMonth) -> BudgetPlace {
        guard let node = b.allNodes.first(where: { $0.id == id }) else { return .notInBudget }
        if node.kind != .dayToDay { return .elsewhere(node.kind) }
        let rows = b.inBudget
        if rows.contains(where: { $0.id == id }) { return .ownRow }
        if let row = rows.first(where: { $0.categories.contains(id) }) { return .shares(row.node.category.name) }
        return .notInBudget
    }
}

/// A category you already have with no row of its own on a month's Budget, which "Add a category" offers: where it
/// is, and either a plan to give it (one sharing a plan) or what decides its plan instead.
public struct BudgetAddChoice: Identifiable, Hashable, Sendable {
    public var node: BudgetNode
    /// "Home › Insurance": names can repeat, paths can't.
    public var path: String
    public var place: BudgetPlace
    /// Where it is, in a sentence: "Insurance is under Bills and fixed. Its monthly payment to Intact sets its plan."
    public var note: String
    public var id: UUID { node.id }
    /// Only a day-to-day one sharing a plan takes one of its own here: the others' plans come from elsewhere.
    public var takesPlan: Bool { if case .shares = place { true } else { false } }
}

extension BudgetMonth {
    /// Whether a category holds money itself, rather than only heading the ones inside it.
    private static func holdsMoney(_ n: BudgetNode) -> Bool { n.children.isEmpty || n.hasOwnActivity }

    /// The categories you have with no row of their own this month, in category order: day-to-day ones sharing a
    /// plan, every one under Bills and fixed (it lists payments, not categories), and set-aside ones with no pot
    /// (`pots`). A heading with nothing of its own isn't one: the categories inside it are.
    public func addChoices(_ data: AppData, pots: Set<UUID>) -> [BudgetAddChoice] {
        let regular = Dictionary(grouping: data.categoryRegularPayments.filter { $0.categoryID != nil }, by: { $0.categoryID! })
        return allNodes.compactMap { n in
            let c = n.category
            guard !c.isArchived, Self.holdsMoney(n) else { return nil }
            let place = BudgetPlace.of(n.id, in: self)
            let note: String
            switch place {
            case .ownRow, .notInBudget: return nil
            case .shares(let holder): note = "\(c.name) shares \(holder)'s plan. Give it one of its own:"
            case .elsewhere(.setAside):
                guard !pots.contains(n.id) else { return nil }
                note = "\(c.name) is under Set aside. It shows there once it has a plan in Settings › Categories."
            case .elsewhere(_):
                note = Self.fixedNote(n, payments: regular[n.id] ?? [], own: data.planned(c, in: month))
            }
            return BudgetAddChoice(node: n, path: data.path(of: n.id), place: place, note: note)
        }
    }

    /// What sets a fixed category's plan, in words: its bills, pay or mortgage, or its regular payments. The Budget plans
    /// one with no auto plan at the larger of its own plan and this month's payments (`ownPlanned`), so when its own
    /// plan is that, it says so; with no payment to name, it gives the plan.
    static func fixedNote(_ n: BudgetNode, payments: [RecurringRule], own: Cents) -> String {
        let under = "\(n.category.name) is under \(BudgetKind.fixed.label)"
        switch n.auto {
        case .bills: return "\(under). Its bills set its plan."
        case .mortgage: return "\(under). The mortgage's payments set its plan."
        case .payroll: return "\(under). What comes off your pay sets its plan."
        case nil: break
        }
        let planned = Money.format(n.ownPlanned, decimals: false)
        guard !payments.isEmpty else { return "\(under), planned at \(planned)." }
        let monthlyOnly = payments.allSatisfy { $0.schedule.recurrence.perYear == 12 }
        let often = monthlyOnly ? "monthly" : "regular"
        let payment = payments.count == 1 ? "its \(often) payment to \(payments[0].name)" : "its \(often) payments"
        if own > 0 && own >= n.ownPlanned {
            return "\(under), planned at \(planned), its own plan, which covers \(payment)."
        }
        return "\(under). \(payment.prefix(1).uppercased() + payment.dropFirst()) \(payments.count == 1 ? "sets" : "set") its plan."
    }

    /// The categories inside a day-to-day row that show in another section, nearest first. One inside those isn't
    /// named again, nor one inside a day-to-day category with a row of its own: that row names its own.
    public func shownElsewhere(in row: BudgetEnvelope) -> [BudgetNode] {
        // Inside a row, a day-to-day category has a row of its own exactly when it has a plan of its own (`envelopes`).
        func walk(_ n: BudgetNode) -> [BudgetNode] {
            n.children.flatMap { c -> [BudgetNode] in
                if c.kind != .dayToDay { return c.category.isArchived && !c.hasActivity ? [] : [c] }
                return c.isPlanned ? [] : walk(c)
            }
        }
        return walk(row.node)
    }

    /// Under a day-to-day row, where the categories inside it that it doesn't cover are: "Insurance is under Bills
    /// and fixed." Its plan doesn't cover them, so it doesn't say it does. Nil when there are none.
    public func elsewhereLine(for row: BudgetEnvelope) -> String? {
        let nodes = shownElsewhere(in: row)
        guard !nodes.isEmpty else { return nil }
        let sentences = [BudgetKind.fixed, .setAside].compactMap { k -> String? in
            let names = nodes.filter { $0.kind == k }.map(\.category.name)
            guard let last = names.last else { return nil }
            let list = names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
            return "\(list) \(names.count == 1 ? "is" : "are") under \(k.label)."
        }
        return sentences.joined(separator: " ")
    }
}
