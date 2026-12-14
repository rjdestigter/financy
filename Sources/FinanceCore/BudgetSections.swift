import Foundation

/// One category under Bills and fixed: what's paid this month and what's still to come. Paid and to come add up to
/// what the Budget counts for it, the larger of its plan and its payments, so the rows add up to `BudgetMonth.fixed`.
public struct BudgetFixedRow: Identifiable, Hashable, Sendable {
    public var node: BudgetNode
    /// "Home › Insurance": a category inside another is named with it.
    public var path: String
    public var paid: Cents
    public var toCome: Cents
    /// The next payment still scheduled this month, if any.
    public var next: Day?
    public var setBy: SetBy
    public var id: UUID { node.id }

    /// What decides a fixed category's amount, so there's nothing to plan for it here.
    public enum SetBy: Hashable, Sendable {
        /// Its bills, the mortgage or the pay.
        case auto(BudgetNode.AutoPlan)
        /// You moved it to Bills and fixed; it can go back where Financy puts it.
        case movedByYou
        /// Regular payments on the schedule: how many.
        case payments(Int)
        /// Its own plan: nothing is scheduled, or the plan is more than what is.
        case ownPlan
    }
}

extension BudgetEngine {
    /// The categories under Bills and fixed this month, in category order: each fixed one that holds money itself, has
    /// nothing inside it, or was moved there by you, so a moved heading keeps Move back.
    public static func fixedRows(_ data: AppData, projection p: Projection, in b: BudgetMonth) -> [BudgetFixedRow] {
        let nodes = b.allNodes.filter { n in
            n.kind == .fixed && (n.hasOwnActivity || n.children.isEmpty || n.category.budgetKind == .fixed)
        }
        guard !nodes.isEmpty else { return [] }
        let next = Dictionary(entries(data, projection: p, month: b.month, categories: Set(nodes.map(\.id)))
            .filter { $0.isScheduled && $0.spent > 0 }
            .compactMap { e in e.categoryID.map { ($0, e.date) } }, uniquingKeysWith: min)
        let payments = Dictionary(grouping: data.categoryRegularPayments.compactMap(\.categoryID), by: { $0 }).mapValues(\.count)
        return nodes.map { n in
            let counted = max(n.ownPlanned, n.ownSpent + n.ownScheduled)
            let own = data.planned(n.category, in: b.month)
            let setBy: BudgetFixedRow.SetBy = if let auto = n.auto { .auto(auto) }
                else if n.category.budgetKind == .fixed { .movedByYou }
                else if let count = payments[n.id], !(own > 0 && own >= n.ownPlanned) { .payments(count) } else { .ownPlan }
            return BudgetFixedRow(node: n, path: data.path(of: n.id), paid: n.ownSpent, toCome: counted - n.ownSpent,
                                  next: next[n.id], setBy: setBy)
        }
    }
}
