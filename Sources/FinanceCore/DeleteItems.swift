import Foundation

extension AppData {
    /// Deletes scheduled items. The transactions matched to them stay, with their amounts, dates and categories, but
    /// lose the link (`ruleID` and `fulfills`), so they're open again: offered as a regular item, free for another
    /// item to match (#145). Pausing or ending an item isn't deleting it, and keeps its links.
    public mutating func deleteRules(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        rules.removeAll { ids.contains($0.id) }
        for i in transactions.indices where transactions[i].ruleID.map(ids.contains) ?? false {
            transactions[i].ruleID = nil
            transactions[i].fulfills = nil
        }
    }

    /// Every transaction's tie to the scheduled item it paid, by transaction id: kept before a change you can put back.
    public var ruleLinks: [UUID: RuleLink] {
        Dictionary(transactions.compactMap { t in t.ruleID.map { (t.id, RuleLink(ruleID: $0, fulfills: t.fulfills)) } },
                   uniquingKeysWith: { a, _ in a })
    }

    /// Sets the scheduled items to `new`. Items that go are deleted as `deleteRules` does; a transaction with no tie
    /// gets back the one `links` kept for it, when that item is among `new`.
    public mutating func replaceRules(_ new: [RecurringRule], restoring links: [UUID: RuleLink] = [:]) {
        deleteRules(Set(rules.map(\.id)).subtracting(new.map(\.id)))
        rules = new
        let ids = Set(new.map(\.id))
        for i in transactions.indices where transactions[i].ruleID == nil {
            guard let l = links[transactions[i].id], ids.contains(l.ruleID) else { continue }
            transactions[i].ruleID = l.ruleID
            transactions[i].fulfills = l.fulfills
        }
    }
}

/// A transaction's tie to the scheduled item it paid: the item, and the date of the turn it paid.
public struct RuleLink: Hashable, Sendable {
    public var ruleID: UUID
    public var fulfills: Day?
}
