import Foundation

// Filing what's waiting for a category (`Transaction.needsReview`) with the rules on Import.

extension PayeeRule {
    /// A rule for payees like this one: those with its first two words in them, in that order.
    public init(like payee: String, categoryID: UUID?, isTransfer: Bool) {
        self.init(contains: [payee.split(separator: " ").prefix(2).joined(separator: " ").lowercased()],
                  categoryID: categoryID, isTransfer: isTransfer)
    }
}

extension AppData {
    /// Puts a rule ahead of the others and files everything waiting that it fits. Returns how many it filed.
    public mutating func addPayeeRule(_ rule: PayeeRule) -> Int {
        payeeRules.insert(rule, at: 0)
        return fileWaiting(by: [rule])
    }

    /// Files everything waiting by the first rule that fits it and says where it goes. Returns how many it filed.
    public mutating func fileWaiting() -> Int {
        fileWaiting(by: payeeRules.filter { $0.categoryID != nil || $0.isTransfer })
    }

    private mutating func fileWaiting(by rules: [PayeeRule]) -> Int {
        var filed = 0
        for i in transactions.indices where transactions[i].needsReview {
            let t = transactions[i]
            guard let rule = rules.first(where: { $0.matches(t.payee, accountID: t.accountID) }) else { continue }
            transactions[i].categoryID = rule.categoryID
            transactions[i].isTransfer = rule.isTransfer
            transactions[i].needsReview = false
            filed += 1
        }
        return filed
    }
}
