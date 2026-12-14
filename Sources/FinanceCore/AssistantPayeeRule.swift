import Foundation

// add_payee_rule: "always file Northside Market under Groceries". It makes the rule Import's "File all like this" makes
// (`AppData.addPayeeRule`): ahead of the others, and filing at once what's waiting for a category that it fits.

extension AssistantTools {
    /// The fewest letters a rule's text may have: shorter would file payees nobody meant.
    static let shortestRuleText = 3

    nonisolated(unsafe) static let payeeRuleTool: [String: Any] = [
        "name": "add_payee_rule",
        "description": "Adds a rule that files transactions by their description from now on, like Import's \"File all like this\": it goes ahead of the other rules, files at once everything waiting for a category that it fits, and files imports to come. Give `category`, or `transfer` true for a move between the user's own accounts. Refused when a rule with the same text and account is there. \(undoAndSwitch)",
        "inputSchema": ["type": "object", "required": ["contains"],
                        "properties": [
                            "contains": ["type": "array", "items": ["type": "string"],
                                         "description": "Text in the description, e.g. [\"northside market\"]. Any of them matches, ignoring capitals. At least \(shortestRuleText) letters each."],
                            "category": ["type": "string", "description": "A category path from get_finance_context, e.g. \"Food › Groceries\"."],
                            "transfer": ["type": "boolean", "description": "true instead of `category`: these are moves between the user's own accounts."],
                            "account": ["type": "string", "description": "Optional: only on this account, by name."]]]
    ]
}

extension AppData {
    mutating func assistantAddPayeeRule(_ args: [String: Any]) throws -> AssistantResult {
        do { return try addPayeeRule(args) } catch let e as AssistantError { throw e.nothingChanged }
    }

    private mutating func addPayeeRule(_ args: [String: Any]) throws -> AssistantResult {
        let raw = args["contains"]
        guard raw == nil || raw is NSNull || raw is String || raw is [String] else { throw AssistantError("`contains` should be text, or a list of text.") }
        guard args["transfer"].map({ $0 is NSNull || $0 is Bool }) ?? true else { throw AssistantError("`transfer` should be true or false.") }
        let given: [String] = (raw as? [String]) ?? (raw as? String).map { [$0] } ?? []
        let texts = given.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard !texts.isEmpty, texts.allSatisfy({ $0.count >= AssistantTools.shortestRuleText }) else {
            throw AssistantError("`contains` needs text of at least \(AssistantTools.shortestRuleText) letters each, e.g. [\"northside market\"].")
        }
        let words = Array(NSOrderedSet(array: texts)) as! [String]
        let transfer = args["transfer"] as? Bool == true
        let category = try assistantCategory(args["category"], "category")
        guard (category != nil) != transfer else {
            throw AssistantError(transfer ? "Give `category` or `transfer`, not both." : "It needs a `category`, or `transfer` true for moves between the user's own accounts.")
        }
        let account = try args["account"].map { try assistantAccount($0) }
        let quoted = "“\(words.joined(separator: "” or “"))”"
        if let same = payeeRules.first(where: { Set($0.contains.map { $0.lowercased() }) == Set(words) && $0.accountID == account?.id }) {
            throw AssistantError("A rule for \(quoted)\(account.map { " on \($0.name)" } ?? "") is already there: what it fits is \(ruleFiles(same)).")
        }
        let rule = PayeeRule(contains: words, categoryID: category, isTransfer: transfer, accountID: account?.id)
        let filed = addPayeeRule(rule)
        let on = account.map { " on \($0.name)" } ?? ""
        var s = "Added a rule: descriptions with \(quoted)\(on) are \(ruleFiles(rule)). It goes ahead of the other rules, and imports to come follow it."
        s += filed == 0 ? " Nothing waiting for a category fits it now." : " It filed \(filed) transaction\(filed == 1 ? "" : "s") that \(filed == 1 ? "was" : "were") waiting for a category."
        let to = category.flatMap { self.category($0)?.name } ?? "transfers"
        return AssistantResult(text: s, banner: "added a rule filing \(quoted)\(on) under \(to)\(filed > 0 ? " (\(filed) filed)" : "").")
    }

    /// "filed under Food › Groceries", or "taken as moves between the user's own accounts".
    func ruleFiles(_ r: PayeeRule) -> String {
        if r.isTransfer { return "taken as moves between the user's own accounts" }
        return r.categoryID.map { "filed under \(path(of: $0))" } ?? "not filing anything yet"
    }
}
