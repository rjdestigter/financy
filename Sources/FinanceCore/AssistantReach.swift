import Foundation

/// What an assistant may do with a tool, by the switch it needs. The privacy page and Settings both say it from
/// `AssistantTools.plainWords`, so a tool can't be added without showing up in both.
public enum AssistantReach: CaseIterable, Sendable {
    /// No switch: names and what's set up, with no balances or transactions.
    case looks
    /// No switch: adds what the person hands over.
    case adds
    /// Needs "Let assistants see balances, transactions and the budget".
    case sees
    /// Needs "Let assistants make changes you ask for".
    case changes
}

extension AssistantTools {
    /// Every tool, with what it lets an assistant do in plain words, in the order the privacy page lists them.
    public static let plainWords: [(tool: String, words: String)] = [
        ("get_finance_context", "see the names of your accounts, categories and items, and each biller's rates and last bill"),
        ("get_setup_status", "see what's set up and what's still missing"),
        ("list_receipts", "see every receipt you've added, its total and the purchase it matched"),
        ("list_items", "see the items in your catalogue and how many lines each is on"),
        ("find_regular_items", "find what repeats in your statements, with amounts only when it may see your money"),
        ("add_receipt", "add a receipt"),
        ("remove_receipt", "remove a receipt"),
        ("add_bill", "add a bill"),
        ("set_up_biller", "set up a bill that comes regularly"),
        ("add_pay_statement", "add a pay statement"),
        ("set_tax_details", "add details for the tax estimate, like RRSP contributions"),
        ("add_statement", "add a bank or card statement"),
        ("add_account", "add an account"),
        ("schedule_regular_items", "schedule the regular payments and income you pick"),
        ("set_up_mortgage", "set up your mortgage from its statement"),
        ("get_balances", "see your accounts' balances"),
        ("get_calendar", "see what happened or is expected on any day, week or month"),
        ("get_budget", "see a month's budget"),
        ("get_transaction", "see one transaction in full"),
        ("get_retirement", "see your retirement plan and its forecast"),
        ("get_investments", "see your investments and how they've done"),
        ("get_mortgage", "see your mortgage and when it's paid off"),
        ("get_pay", "see your pay, pay days and pay statements"),
        ("get_spending", "see where your money went, by category, payee and item"),
        ("get_bills", "see your bills line by line, with your use and its price"),
        ("mark_paid", "mark things as paid"),
        ("skip_occurrence", "skip a payment once"),
        ("categorize_transaction", "file transactions under a category"),
        ("set_balance", "set balances"),
        ("add_scheduled_item", "add scheduled payments and income"),
        ("edit_scheduled_item", "change scheduled payments and income"),
        ("record_transaction", "record transactions"),
        ("edit_transaction", "correct transactions"),
        ("update_transaction", "change a transaction's description, category and lines"),
        ("delete_transaction", "ask you to delete a transaction"),
        ("rename_item", "rename items in your catalogue"),
        ("merge_items", "merge two items into one"),
        ("delete_item", "delete items no line uses"),
        ("add_written_as", "add how an item is written on receipts"),
        ("remove_written_as", "remove how an item is written on receipts"),
        ("add_payee_rule", "add rules that file a payee's transactions"),
        ("set_budget_plan", "change what you plan to spend"),
        ("cover_overspending", "cover overspending from another category"),
        ("close_budget_month", "close budget months"),
        ("record_raise", "record a raise"),
        ("update_mortgage", "change your mortgage"),
        ("manage_category", "add, rename or move categories"),
    ]

    /// Which switch a tool needs, or which kind of tool it is when it needs none.
    public static func reach(of tool: String) -> AssistantReach {
        if reading.contains(tool) { return .sees }
        if actions.contains(tool) { return .changes }
        return readOnly.contains(tool) ? .looks : .adds
    }

    /// What tools of one kind let an assistant do, in order.
    public static func plainWords(_ reach: AssistantReach) -> [String] {
        plainWords.filter { self.reach(of: $0.tool) == reach }.map(\.words)
    }

    /// The same as a list in a sentence: "a, b and c".
    public static func sentence(_ reach: AssistantReach) -> String {
        let words = plainWords(reach)
        guard let last = words.last else { return "" }
        return words.count == 1 ? last : words.dropLast().joined(separator: ", ") + " and " + last
    }
}
