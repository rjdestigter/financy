import Foundation

/// One thing an assistant did through the connector: which assistant, which tool, when, and whether it changed the
/// data or only looked. It holds no words of its own, so no amount, payee or name from the data is ever kept in it:
/// the sentence comes from `AssistantTools.pastWords`.
public struct AssistantActivity: Codable, Equatable, Sendable, Identifiable {
    /// How many entries the data file keeps; older ones drop off.
    public static let kept = 200
    /// Looks by the same assistant with the same tool this close together are one entry.
    public static let mergeWindow: TimeInterval = 5 * 60

    public var id: UUID
    /// The name its AI app gave (`AssistantClient.name`); nil when it gave none.
    public var assistant: String?
    public var tool: String
    /// True for a change, false for a look.
    public var changed: Bool
    /// When, or the latest time for looks made into one entry.
    public var at: Date
    /// How many looks this entry stands for; nil is one.
    public var times: Int?
    /// The first of those looks.
    public var since: Date?

    public init(id: UUID = UUID(), assistant: String?, tool: String, changed: Bool, at: Date) {
        self.id = id; self.assistant = assistant; self.tool = tool; self.changed = changed; self.at = at
    }

    public var count: Int { times ?? 1 }

    /// "Claude looked at your balances, 4 times", "An assistant marked something as paid".
    public var sentence: String {
        let did = AssistantTools.pastWord(tool) ?? AssistantTools.unknownPastWords
        return "\(AssistantClient.subject(assistant)) \(did)" + (count > 1 ? ", \(count) times" : "")
    }

    /// Whether a finished tool call goes in the history, and as a change. Every look does; any other tool only when it
    /// changed the data. A delete waiting for the person's answer has changed nothing yet.
    public static func changed(tool: String, result: AssistantResult, dataChanged: Bool) -> Bool? {
        if AssistantTools.readOnly.contains(tool) { return false }
        return result.confirm == nil && dataChanged ? true : nil
    }
}

extension [AssistantActivity] {
    /// Records a finished tool call when it goes in the history (`AssistantActivity.changed`).
    public mutating func record(_ tool: String, by assistant: String?, result: AssistantResult, dataChanged: Bool, at date: Date) {
        guard let changed = AssistantActivity.changed(tool: tool, result: result, dataChanged: dataChanged) else { return }
        record(tool, by: assistant, changed: changed, at: date)
    }

    /// Adds what an assistant just did at the end, oldest first. A look by the same assistant with the same tool as its
    /// last such look, within `mergeWindow` of it, adds to that entry and moves it to the end. Keeps the latest `kept`.
    public mutating func record(_ tool: String, by assistant: String?, changed: Bool, at date: Date) {
        if !changed, let i = lastIndex(where: { $0.assistant == assistant && $0.tool == tool && !$0.changed }),
           date.timeIntervalSince(self[i].at) <= AssistantActivity.mergeWindow, date >= self[i].at {
            var e = remove(at: i)
            e.since = e.since ?? e.at
            e.times = e.count + 1
            e.at = date
            append(e)
        } else {
            append(AssistantActivity(assistant: assistant, tool: tool, changed: changed, at: date))
        }
        trimToKept()
    }

    /// Clear's Undo: what was cleared comes back before anything recorded since, within `kept`.
    public func restoring(cleared: [AssistantActivity]) -> [AssistantActivity] {
        var all = cleared + self
        all.trimToKept()
        return all
    }

    private mutating func trimToKept() {
        if count > AssistantActivity.kept { removeFirst(count - AssistantActivity.kept) }
    }
}

extension AssistantTools {
    /// What each tool did, after the assistant's name, for the history. No figures or names: those stay in the data.
    public static let pastWords: [(tool: String, words: String)] = [
        ("get_finance_context", "looked at the names of your accounts, categories and items"),
        ("get_setup_status", "looked at what's set up"),
        ("list_receipts", "looked at your receipts"),
        ("list_items", "looked at the items in your catalogue"),
        ("find_regular_items", "looked for what repeats in your statements"),
        ("add_receipt", "added a receipt"),
        ("remove_receipt", "removed a receipt"),
        ("add_bill", "added a bill"),
        ("set_up_biller", "set up a bill that comes regularly"),
        ("add_pay_statement", "added a pay statement"),
        ("set_tax_details", "changed details for the tax estimate"),
        ("add_statement", "added a bank or card statement"),
        ("add_account", "added an account"),
        ("schedule_regular_items", "scheduled regular payments or income"),
        ("set_up_mortgage", "set up your mortgage"),
        ("get_balances", "looked at your balances"),
        ("get_calendar", "looked at the calendar"),
        ("get_budget", "looked at the budget"),
        ("get_transaction", "looked at a transaction"),
        ("get_retirement", "looked at your retirement plan"),
        ("get_investments", "looked at your investments"),
        ("get_mortgage", "looked at your mortgage"),
        ("get_pay", "looked at your pay"),
        ("get_spending", "looked at where your money went"),
        ("get_bills", "looked at your bills"),
        ("mark_paid", "marked something as paid"),
        ("skip_occurrence", "skipped a payment, or put one back"),
        ("categorize_transaction", "filed a transaction under a category"),
        ("set_balance", "set a balance"),
        ("add_scheduled_item", "added a scheduled payment or income"),
        ("edit_scheduled_item", "changed a scheduled payment or income"),
        ("record_transaction", "recorded a transaction"),
        ("edit_transaction", "corrected a transaction"),
        ("update_transaction", "changed a transaction"),
        ("delete_transaction", "deleted a transaction"),
        ("rename_item", "renamed an item"),
        ("merge_items", "merged two items"),
        ("delete_item", "deleted an item"),
        ("add_written_as", "added how an item is written on receipts"),
        ("remove_written_as", "removed how an item is written on receipts"),
        ("add_payee_rule", "added a rule for filing transactions"),
        ("set_budget_plan", "changed what you plan to spend"),
        ("cover_overspending", "covered overspending from another category"),
        ("close_budget_month", "closed a budget month"),
        ("record_raise", "recorded a raise"),
        ("update_mortgage", "changed your mortgage"),
        ("manage_category", "added, renamed or moved a category"),
    ]

    /// For a tool the app no longer has.
    public static let unknownPastWords = "used Financy"

    private static let pastWordsByTool = Dictionary(pastWords.map { ($0.tool, $0.words) }, uniquingKeysWith: { a, _ in a })

    public static func pastWord(_ tool: String) -> String? { pastWordsByTool[tool] }
}
