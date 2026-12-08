import Foundation

// find_regular_items and schedule_regular_items: the first-run setup's "What repeats" step, for an assistant.
// Statements go in (dropped on the app, or read by the assistant with add_statement); the same finder the setup
// uses (`RegularItems.find`) says what repeats in them; the person says which to keep; `AppData.schedule` makes
// each a scheduled item, tied to the transactions it was found in. With those a new household has a forecast.

extension AppData {
    /// What a found item is, in a word.
    static func kindWord(_ direction: Direction) -> String {
        switch direction {
        case .income: "income"
        case .expense: "bill or payment"
        case .transfer: "transfer"
        }
    }

    /// What an assistant is given to name a found item by, and gives back to have it scheduled. It's worked out
    /// from the oldest transaction the item was found in, so nothing about the payee, the account or the amount
    /// can be read from it (the finder's own id carries an amount when one payee is two subscriptions), and it
    /// stays with those transactions: when one of two items alike is scheduled, the other keeps its own.
    static func foundID(_ item: RegularItem) -> String {
        let from = item.transactionIDs.first?.uuidString ?? item.id
        // FNV-1a, 64 bits, as the tool list's fingerprint is: enough to tell found items apart.
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in from.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        return "r-" + String(h, radix: 16)
    }

    /// What repeats in the transactions and isn't scheduled yet, as an assistant is shown it: names, how often
    /// and how sure. The amounts are the person's money, and are given only when they've turned reading on.
    func assistantFindRegularItems() -> AssistantResult {
        let found = RegularItems.find(in: self)
        let reads = settings.claudeReads == true
        let items = found.map { item -> [String: Any] in
            var o: [String: Any] = ["id": AppData.foundID(item), "name": item.name, "kind": AppData.kindWord(item.direction),
                                    "account": account(item.accountID)?.name ?? "", "howOften": item.schedule.recurrence.label,
                                    "timesSeen": item.timesSeen, "lastSeen": item.lastSeen.description, "sure": item.isSure,
                                    "amountVaries": item.varies]
            if let to = item.toAccountID.flatMap({ account($0)?.name }) { o["toAccount"] = to }
            if reads { o["amount"] = AppData.dollars(item.amount) }
            return o
        }
        var notes: [String] = []
        if found.isEmpty {
            notes.append(transactions.isEmpty
                ? "There are no transactions yet. Regular items are found in bank statements: the person drops them on the app, or you add one you've read with add_statement."
                : "Nothing more repeats in the transactions that isn't scheduled already. A few months of statements are needed to see a monthly item, and more than a year for a yearly one.")
        } else {
            notes.append("Show the person this list and ask which to keep; schedule_regular_items adds the ones they say. `sure` is seen three times or more. One that isn't sure was seen twice, and may be chance: ask before keeping it.")
            notes.append(reads ? "Amounts are in dollars, positive. When `amountVaries`, it's an estimate from the recent ones."
                               : "Amounts are left out: reading is turned off (\"\(AssistantTools.readingSwitch)\" in the app's Settings → \(AssistantTools.settingsSection)). The app works them out itself when an item is scheduled, and the person sees them on its Scheduled screen.")
            if settings.setupPending == true {
                notes.append("The first-run setup is on screen in the app, and its “What repeats” step does this too. Either way works; what's scheduled here is kept when the person presses Open Financy.")
            }
        }
        let out: [String: Any] = ["found": items, "notes": notes]
        return AssistantResult(text: AppData.json(out), looked: reads && !found.isEmpty ? "what repeats in your statements" : nil)
    }

    /// Schedules found items: the ones named, or every sure one.
    mutating func assistantScheduleRegularItems(_ args: [String: Any]) throws -> AssistantResult {
        let wanted = (args["items"] as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let everySure = args["everySureOne"] as? Bool == true
        guard !wanted.isEmpty || everySure else {
            throw AssistantError("Say which to schedule: the ids (or names) from find_regular_items in `items`, or `everySureOne: true` when the person wants all the ones seen three times or more. Nothing was scheduled.")
        }
        let found = RegularItems.find(in: self)
        guard !found.isEmpty else {
            throw AssistantError("Nothing repeats in the transactions that isn't scheduled already. Nothing was scheduled.")
        }
        // By id, or by a name only one of them has.
        var picked: [RegularItem] = [], missing: [String] = [], unclear: [String] = []
        for want in wanted {
            let key = Catalog.key(want)
            let named = found.filter { Catalog.key($0.name) == key }
            if let item = found.first(where: { AppData.foundID($0) == want }) ?? (named.count == 1 ? named.first : nil) {
                if !picked.contains(where: { $0.id == item.id }) { picked.append(item) }
            } else if named.count > 1 {
                unclear.append(want)
            } else {
                missing.append(want)
            }
        }
        guard unclear.isEmpty else {
            throw AssistantError("More than one item found is called \(unclear.joined(separator: ", ")). Give its id from find_regular_items instead. Nothing was scheduled.")
        }
        if everySure { for item in found where item.isSure && !picked.contains(where: { $0.id == item.id }) { picked.append(item) } }
        guard !picked.isEmpty else {
            throw AssistantError(missing.isEmpty
                ? "None of what was found has been seen three times yet, so none is sure. Name the ones the person wants in `items`. Nothing was scheduled."
                : "Not among what find_regular_items finds now: \(missing.joined(separator: ", ")). It may be scheduled already; call find_regular_items again. Nothing was scheduled.")
        }
        // In the finder's order, as the setup does: income first.
        let order = Dictionary(found.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        picked.sort { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
        var tied = 0
        var lines: [String] = []
        for item in picked {
            let rule = schedule(item)
            let mine = transactions.filter { $0.ruleID == rule.id }.count
            tied += mine
            var line = "\(item.name) (\(AppData.kindWord(item.direction)), \(item.schedule.recurrence.label.lowercased()), \(account(item.accountID)?.name ?? "")"
            if let to = item.toAccountID.flatMap({ account($0)?.name }) { line += " to \(to)" }
            line += ")"
            if item.varies { line += ", its amount an estimate because it varies" }
            if !item.isSure { line += ", seen only \(item.timesSeen == 2 ? "twice" : "once")" }
            lines.append(line)
        }
        let n = picked.count
        var text = "Scheduled \(n) regular item\(n == 1 ? "" : "s"): \(lines.joined(separator: "; ")). \(tied) transaction\(tied == 1 ? " is" : "s are") tied to \(n == 1 ? "it" : "them"), so \(tied == 1 ? "it isn't" : "they aren't") expected again."
        text += "\nThe person can change or remove any of them on the app's Scheduled screen."
        if !missing.isEmpty {
            text += "\nNot among what was found, so not scheduled: \(missing.joined(separator: ", ")). It may be scheduled already; find_regular_items says what's left."
        }
        let left = RegularItems.find(in: self).count
        if left > 0 { text += "\n\(left) more found item\(left == 1 ? " isn't" : "s aren't") scheduled." }
        if settings.setupPending == true {
            text += "\nThe first-run setup is still on screen in the app. The person finishes it there with Open Financy; what was scheduled here is kept."
        }
        return AssistantResult(text: text, banner: "scheduled \(n) regular item\(n == 1 ? "" : "s") found in your statements\(n <= 3 ? ": \(picked.map(\.name).joined(separator: ", "))" : "").")
    }
}

extension AssistantTools {
    nonisolated(unsafe) static let regularTools: [[String: Any]] = [
        ["name": "find_regular_items",
         "description": "What repeats in the person's bank and card transactions and isn't scheduled yet: pay, rent, subscriptions, bills, regular transfers. For each: a name, whether it's income, a bill or payment, or a transfer, the account, how often, how many times it was seen and when last, and whether that's enough to be sure. Use it after statements are in (dropped on the app, or added with add_statement) when helping someone set up, then show them the list and ask which to keep. Changes nothing. Amounts are included only when the person has turned on \"\(readingSwitch)\" in the app's Settings.",
         "inputSchema": ["type": "object", "properties": [String: Any]()],
         "annotations": ["readOnlyHint": true]],
        ["name": "schedule_regular_items",
         "description": "Makes found items into scheduled items in the app's forecast: the ones the person said to keep, from find_regular_items. Each is tied to the transactions it was found in, so those aren't expected again, and takes its amount and dates from them. Scheduling the same item twice isn't possible: once scheduled it's no longer found. The person can undo it from the app's banner, and change or remove any item on the Scheduled screen. Ask the person before scheduling one that isn't `sure`.",
         "inputSchema": [
            "type": "object",
            "properties": [
                "items": ["type": "array", "items": ["type": "string"],
                          "description": "The `id` of each item to schedule, as find_regular_items gave it. A name works too when only one found item has it."],
                "everySureOne": ["type": "boolean", "description": "Schedule every item seen three times or more, as well as any in `items`. For when the person says to keep them all."]
            ] as [String: Any]
         ] as [String: Any]]
    ]
}
