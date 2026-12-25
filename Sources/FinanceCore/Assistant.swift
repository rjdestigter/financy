import Foundation

// What an AI assistant (Claude, or any other that speaks MCP) can do in the app through the Financy MCP server. The server (financy-mcp) only relays: each
// call goes to the running app over a local socket (`AssistantSocket`), and the app runs it here against its own
// data, so the result the assistant gets back is what actually happened.

/// Copies of bills (PDFs) kept beside the data file, in Documents/<biller>/<date>.pdf.
public struct BillDocuments: Sendable {
    public let url: URL
    public init(dataFile: URL) {
        url = dataFile.deletingLastPathComponent().appendingPathComponent("Documents", isDirectory: true)
    }

    public func url(_ relative: String) -> URL { url.appendingPathComponent(relative) }

    public static let extensions: Set<String> = ["pdf", "png", "jpg", "jpeg", "heic"]

    /// Copies a bill's document in and returns its path relative to the Documents folder.
    public func store(_ source: URL, biller: String, date: Day) throws -> String {
        let fm = FileManager.default
        let ext = source.pathExtension.lowercased()
        guard BillDocuments.extensions.contains(ext) else {
            throw AssistantError("The bill's document should be a PDF or a picture, not .\(ext).")
        }
        guard fm.fileExists(atPath: source.path) else { throw AssistantError("There's no file at \(source.path).") }
        let size = (try? fm.attributesOfItem(atPath: source.path)[.size] as? Int) ?? 0
        guard size > 0, size < 50_000_000 else { throw AssistantError("The document is empty or too big (over 50 MB).") }
        if ext == "pdf" {
            let head = (try? FileHandle(forReadingFrom: source).read(upToCount: 5)) ?? Data()
            guard head.starts(with: Data("%PDF".utf8)) else { throw AssistantError("\(source.lastPathComponent) isn't a PDF.") }
        }
        let folder = Catalog.key(biller).replacingOccurrences(of: ".", with: "").split(separator: " ").joined(separator: "-")
        let dir = url.appendingPathComponent(folder.isEmpty ? "bills" : folder, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let rel = "\(dir.lastPathComponent)/\(date).\(ext)"
        let target = url.appendingPathComponent(rel)
        if source.standardizedFileURL != target.standardizedFileURL {
            try? fm.removeItem(at: target)
            try fm.copyItem(at: source, to: target)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        }
        return rel
    }
}

public struct AssistantError: LocalizedError, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The tools and their input schemas, as MCP lists them.
public enum AssistantTools {
    public static let instructions = """
    These tools work in the user's Financy app, a personal budgeting app on this Mac. Call get_finance_context first \
    and use its category paths, catalogue item names, and billers' template line names, so lines file and link \
    correctly. Copy amounts exactly as printed, in dollars: a receipt's lines plus taxes, and a bill's lines, must \
    add up to the total to the cent, or it's refused. Each tool's answer says what the app did. The app opens in the \
    background if it isn't running. get_balances, get_calendar, get_budget, get_retirement, get_investments, \
    get_mortgage, get_pay, get_spending and get_bills show the user's own money and work only when they've turned that \
    on in the app (Settings → AI assistants). Those nine change nothing. mark_paid, skip_occurrence, \
    categorize_transaction and set_balance each make one change in the app, which the user can undo from its banner. They have their own switch in the same place. Use \
    them only for a change the user asked for, \
    and say what the answer says happened. When a tool is refused because its switch is off, the answer says where \
    the switch is and whether Financy is asking the user about it in its own window: tell them, and try again only \
    once they say they've turned it on. No tool here can move money. When the user wants help setting Financy up, or \
    asks what's left to do, call get_setup_status: it says what's there and what's missing without showing any \
    amounts, and how each missing part gets added. add_statement takes a bank or card statement you've read (a PDF \
    or a photo of a paper one): every row as printed, with the opening and closing balance. It's refused unless the \
    rows carry the opening balance to the closing one to the cent, so don't round, guess or leave a row out; if it's \
    refused, read the statement again. A file from the bank's website (CSV, OFX or QFX) is better dropped on the app \
    by the user. Once statements are in, find_regular_items lists what repeats in them (pay, rent, bills, \
    subscriptions) that isn't scheduled yet: show the user the list, and schedule the ones they keep with \
    schedule_regular_items. That's what gives a new household its forecast. set_up_mortgage takes a mortgage's terms \
    off its statement (what's owed, the rate, the payment and when it's made); it's refused when the payment \
    wouldn't cover its own interest, which means something was misread.
    """

    nonisolated(unsafe) static let day: [String: Any] = ["type": "string", "description": "yyyy-mm-dd"]
    nonisolated(unsafe) static let money: [String: Any] = ["type": "number", "description": "Dollars, e.g. 12.98"]

    nonisolated(unsafe) static let readings: [String: Any] = [
        "type": "array",
        "description": "Use on each meter for the period, e.g. 640 kWh",
        "items": ["type": "object", "required": ["amount"],
                  "properties": ["meter": ["type": "string", "description": "The meter's name"],
                                 "amount": ["type": "number"], "unit": ["type": "string"]]]
    ]
    nonisolated(unsafe) static let billLines: [String: Any] = [
        "type": "array",
        "description": "This bill's charges and credits only (not a balance carried forward or a payment received).",
        "items": ["type": "object", "required": ["name", "amount"],
                  "properties": [
                    "name": ["type": "string", "description": "Use the template line's name when it's that charge"],
                    "line": ["type": "string", "description": "The template line, when the name differs; \"Meter › Line\" when two meters have a line of that name"],
                    "amount": ["type": "number", "description": "Dollars; negative for a credit"],
                    "quantity": ["type": "number"], "unit": ["type": "string"]]]
    ]
    nonisolated(unsafe) static let document: [String: Any] = [
        "type": "string",
        "description": "Optional: the full path of the bill's PDF on this Mac, so the app keeps a copy you can open from the bill. Leave it out if you don't have the file on disk."
    ]

    nonisolated(unsafe) static let billProperties: [String: Any] = [
        "date": ["type": "string", "description": "Statement date, yyyy-mm-dd"],
        "from": ["type": "string", "description": "First day the bill covers, yyyy-mm-dd"],
        "to": ["type": "string", "description": "Last day the bill covers, yyyy-mm-dd"],
        "readings": readings,
        "lines": billLines,
        "total": ["type": "number", "description": "This bill's new charges. The lines must add up to it to the cent."],
        "source": ["type": "string", "description": "e.g. the PDF's file name"],
        "note": ["type": "string"],
        "document": document
    ]

    nonisolated(unsafe) static let receiptSchema: [String: Any] = [
        "type": "object",
        "required": ["store", "date", "lines", "total"],
        "properties": [
            "store": ["type": "string", "description": "As printed, e.g. \"Costco Wholesale #101 Springfield\""],
            "date": day,
            "time": ["type": "string", "description": "e.g. \"14:32\", if printed"],
            "lines": [
                "type": "array",
                "description": "Every line, in order. A discount or coupon is its own line with a negative amount, right after what it applies to.",
                "items": [
                    "type": "object",
                    "required": ["text", "amount"],
                    "properties": [
                        "text": ["type": "string", "description": "As printed, e.g. \"KS MLK 2% 4L\""],
                        "name": ["type": "string", "description": "Plain name, e.g. \"Milk 2% 4L\". Use an existing catalogue item's name when it's the same product. The line always gets this name; if the printed text is linked to an item with another name, itemNames says what happens to the catalogue."],
                        "quantity": ["type": "number"],
                        "unit": ["type": "string", "description": "e.g. jug, kg"],
                        "unitPrice": money,
                        "amount": ["type": "number", "description": "The line's total in dollars; negative for a discount"],
                        "category": ["type": "string", "description": "A category path from get_finance_context, e.g. \"Food › Groceries\""]
                    ]
                ]
            ],
            "taxes": ["type": "array", "items": ["type": "object", "required": ["name", "amount"],
                                                  "properties": ["name": ["type": "string"], "amount": money]]],
            "subtotal": money,
            "total": ["type": "number", "description": "What was paid. Lines plus taxes must equal it to the cent. Negative for a refund."],
            "payment": ["type": "object", "properties": ["method": ["type": "string", "description": "e.g. Visa, American Express, Debit, Cash. Without last4, a card's kind picks the accounts named for it; Cash matches no statement."],
                                                         "last4": ["type": "string", "description": "Last four digits of the card as printed (a phone wallet can print another number than the card's). It picks the account: only accounts with that card number are matched, and with none the receipt waits."]]],
            "itemNames": ["type": "string", "enum": ReceiptNames.allCases.map(\.rawValue),
                          "description": "When a line's name differs from the catalogue item its printed text is linked to. auto (default): rename the item if no other transaction's line uses it, otherwise make a new item for the name. rename: rename the item. newItem: make a new item and leave the old one. The answer says which happened."],
            "source": ["type": "string", "description": "Where it came from, e.g. \"Photo IMG_2041.jpg\""],
            "note": ["type": "string"]
        ]
    ]

    static var billSchema: [String: Any] {
        var p = billProperties
        p["biller"] = ["type": "string", "description": "The biller's name from get_finance_context, e.g. \"Enmax\""]
        return ["type": "object", "required": ["biller", "date", "lines", "total"], "properties": p]
    }

    /// How often a biller set up by an assistant can be paid.
    static let billFrequencies: [HowOften] = [.monthly, .quarterly, .semiannual, .yearly]

    static var setUpSchema: [String: Any] {
        var first = billProperties
        first.removeValue(forKey: "source")
        return [
            "type": "object",
            "required": ["name", "lines", "firstBill"],
            "properties": [
                "name": ["type": "string", "description": "What to call it, e.g. \"Telus\" or \"FortisAlberta\""],
                "account": ["type": "string", "description": "For a new item: the account it's paid from, by name from get_finance_context"],
                "category": ["type": "string", "description": "An existing category path for it, e.g. \"Utilities › Internet\""],
                "frequency": ["type": "string", "enum": billFrequencies.map(\.rawValue),
                              "description": "How often it's paid. Default monthly. quarterly, semiannual or yearly: a bill that pays for a term, such as insurance; give paymentDate instead of paymentDay."],
                "paymentDay": ["description": "For a new monthly item: day of the month the payment comes out (1–31), or \"last\". A bill is paid by the first payment on or after its statement date.",
                               "oneOf": [["type": "integer", "minimum": 1, "maximum": 31], ["type": "string", "enum": ["last"]]]],
                "paymentDate": ["type": "string", "description": "For a new quarterly, semiannual or yearly item: yyyy-mm-dd of the first payment, usually the day its term starts. It repeats on that day each quarter, half year or year. A bill is paid by the payment nearest the start of its term (from), or without one the first on or after its date."],
                "matchText": ["type": "array", "items": ["type": "string"],
                              "description": "Words in the bank statement's description that mark the payment, e.g. [\"telus\"]. Defaults to the name."],
                "meters": ["type": "array", "description": "What's metered, if anything, e.g. Electricity in kWh",
                           "items": ["type": "object", "required": ["name", "unit"],
                                     "properties": ["name": ["type": "string"], "unit": ["type": "string"]]]],
                "lines": [
                    "type": "array",
                    "description": "How the bill is worked out: one entry per regular charge or credit, in the bill's order. Rates are worked out from firstBill (and refined with each later bill).",
                    "items": ["type": "object", "required": ["name", "charged"],
                              "properties": [
                                "name": ["type": "string"],
                                "charged": ["type": "string", "enum": ["usage", "daily", "dailyAndUsage", "fixed", "tax"],
                                            "description": "usage: per unit used. daily: per day of the period. dailyAndUsage: both (delivery charges). fixed: the same each bill (a plan, a promotion). tax: a percentage of the other lines (GST)."],
                                "meter": ["type": "string", "description": "For usage lines, the meter; for others, the meter whose section of the bill it's in. A tax with a meter applies to that meter's lines only."],
                                "untaxed": ["type": "boolean", "description": "Taxes on the bill don't apply to it (e.g. a phone payment that carries its own GST)"],
                                "ends": ["type": "string", "description": "yyyy-mm-dd, for a promotion or payment plan that ends"]]]
                ],
                "firstBill": ["type": "object", "required": ["date", "lines", "total"], "properties": first,
                              "description": "A bill from them, filed straight away. Its lines use the names above."]
            ]
        ]
    }

    public static var list: [[String: Any]] {
        [
            ["name": "get_finance_context",
             "description": "What the Financy app knows that a receipt, bill or pay statement should use: today's date, the province the household is in (and whether pay and tax are worked out with its own rules yet), categories, catalogue items (names, units, how they're written on receipts), billers with their bill templates (meters and lines), how often each is paid (frequency) and when next (nextDue), and last bill, accounts by name and kind with the last four digits of their cards (a receipt's card is matched by these), receipts waiting for their statement (with payment last4 and why, when it's their card), the latest receipts matched, each with its transaction's id, account and payment last4, and the mortgage's extra payments by name (one-time or how often, when, whether on), which update_mortgage changes by name. No balances or amounts of transactions. Call this before the other tools.",
             "inputSchema": ["type": "object", "properties": [String: Any]()],
             "annotations": ["readOnlyHint": true]],
            setupTool,
            ["name": "add_receipt",
             "description": "Adds a receipt. The app splits the matching card or bank transaction into its lines, or keeps the receipt waiting until the statement with that purchase is imported, and adds new products to its item catalogue. Only a transaction in an account the receipt's card can be in is matched: the card's last four digits pick the account (an account can have several card numbers), and a card no account has leaves it waiting; it never creates a transaction. A transaction whose lines came from a receipt since removed can be matched again. Returns its status (matched, with the transaction's id and account, or waiting and why) and what happened to the catalogue. Adding the same receipt again (same store, date and total, and the same time or, without one, the same lines) replaces it and rewrites its transaction's lines, saying line by line what changed; another purchase alike is added as its own.",
             "inputSchema": receiptSchema],
            ["name": "add_bill",
             "description": "Adds a utility bill to a biller set up in the app. Its lines link to the bill template by name, the estimate for future bills is refitted, and the payment it's due on uses its exact amount. Returns the next estimate and any price changes. A bill with the same date replaces the earlier copy.",
             "inputSchema": billSchema],
            ["name": "set_up_biller",
             "description": "Sets up a utility or other bill (power, gas, water, internet, phone; insurance paid once a quarter, half year or year): the scheduled payment, and a bill template saying how each line is charged, with rates worked out from a first bill, which is filed too. If a scheduled item with that name already exists without a template (set up by hand), the template is added to it and its account, dates and category are kept. Use add_bill for later bills.",
             "inputSchema": setUpSchema],
            payTool,
            taxTool,
            statementTool,
            accountTool,
            regularTools[0],
            regularTools[1],
            mortgageTool,
            ["name": "list_receipts",
             "description": "Receipts in the app: those waiting for their statement (with why, when it's their card), and the latest ones matched to a transaction. Each gives the payment method and last four digits; a matched one gives its transaction's id and account, for get_transaction or update_transaction.",
             "inputSchema": ["type": "object", "properties": [String: Any]()],
             "annotations": ["readOnlyHint": true]],
            ["name": "remove_receipt",
             "description": "Removes a receipt, e.g. one added by mistake. Its transaction can then be matched by a receipt again. With clear_lines, the lines this receipt gave the transaction are taken off too, leaving it under its one category; without, it keeps them. A transaction recorded from the receipt (cash) is left for the user to delete (delete_transaction). Returns the affected transaction's id.",
             "inputSchema": ["type": "object", "required": ["store", "date", "total"],
                             "properties": ["store": ["type": "string"], "date": day, "total": money,
                                            "time": ["type": "string", "description": "As list_receipts gives it, when two receipts are alike otherwise"],
                                            "clear_lines": ["type": "boolean", "description": "Also take off the lines this receipt gave its transaction. Default false."]]]]
        ] + readingTools + actionTools + transactionTools + catalogTools + [scheduleTool, recordTool, editTool, updateMortgageTool, closeTool, payeeRuleTool,
                                                     categoryTool, raiseTool, budgetPlanTool, coverTool, editScheduleTool]
    }

    public static let readOnly: Set<String> = reading.union(["get_finance_context", "get_setup_status", "list_receipts", "find_regular_items",
                                                            "list_items"])

    /// A short fingerprint of the tool list, instructions and ready-made prompts: it changes when they do.
    public static var fingerprint: String { fingerprint(tools: list, instructions: instructions, prompts: promptList) }

    public static func fingerprint(tools: [[String: Any]], instructions: String, prompts: [[String: Any]] = []) -> String {
        var obj: [String: Any] = ["tools": tools, "instructions": instructions]
        if !prompts.isEmpty { obj["prompts"] = prompts }
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data()
        // FNV-1a, 64 bits: enough to notice a change, not a security measure.
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in data { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        return String(h, radix: 16)
    }
}

// MARK: - Running the tools

/// The outcome of a tool: its text for the assistant, and a short line for the app's banner when it changed
/// something.
public struct AssistantResult: Sendable {
    public var text: String
    /// What was done, without who did it ("marked Telus as paid."): `banner(by:)` puts the assistant's name in front.
    public var banner: String?
    /// For a reading tool, what the assistant was shown ("your balances"), for the note in Settings.
    public var looked: String?
    /// A change the person has to confirm in the app before it's made (delete_transaction): the tool itself changed
    /// nothing.
    public var confirm: AssistantConfirm?
    public init(text: String, banner: String? = nil, looked: String? = nil) { self.text = text; self.banner = banner; self.looked = looked }

    /// The banner's line: "Claude marked Telus as paid.", or "An assistant marked…" when the app gave no name.
    public func banner(by client: String?) -> String? { banner.map { "\(AssistantClient.subject(client)) \($0)" } }
}

extension AppData {
    /// Runs one tool. Changes go into `self`; nothing is saved here. The reading tools answer from `forecast` (the
    /// app's own), or work one out. `client` is the assistant's name (`AssistantClient.name`), for labelling what
    /// it adds; `learnRules` is Import's switch for rules learned from filing (`learnRules(from:)`).
    public mutating func runAssistantTool(_ name: String, _ args: [String: Any], today: Day, documents: BillDocuments?,
                                          forecast: AssistantForecast? = nil, client: String? = nil,
                                          learnRules: Bool = false) throws -> AssistantResult {
        // A receipt can start or stop waiting because of another change (a transaction recorded, edited or deleted, a
        // statement added): the answer says so, rather than the receipt moving unseen.
        let before = receiptStatus
        var r = try runTool(name, args, today: today, documents: documents, forecast: forecast, client: client, learnRules: learnRules)
        if name != "add_receipt", name != "remove_receipt", let moved = receiptMoves(since: before) { r.text += "\n" + moved }
        return r
    }

    /// What became of receipts that were here before a change and still are: matched now, or waiting again.
    public func receiptMoves(since before: [UUID: UUID?]) -> String? {
        let after = receiptStatus
        let lines: [String] = (receipts ?? []).compactMap { s in
            guard let was = before[s.id], let now = after[s.id], was != now else { return nil }
            let what = "\(s.receipt.store), \(Money.format(s.receipt.totalCents)) on \(s.receipt.date.medium)"
            let tx = now.flatMap { id in transactions.first { $0.id == id } }
            if let tx {
                // Its description, date and account only to an assistant that may read transactions.
                let to = settings.allows(.reading) ? "“\(tx.payee)” on \(tx.date.medium) in \(account(tx.accountID)?.name ?? "an account") " : "a transaction "
                return "Receipt \(what): \(was == nil ? "was waiting" : "was matched to another transaction"), now matched to \(to)(transaction id \(tx.id.uuidString))."
            }
            return "Receipt \(what): was matched, now waiting again (its transaction is gone)."
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private mutating func runTool(_ name: String, _ args: [String: Any], today: Day, documents: BillDocuments?,
                                  forecast: AssistantForecast?, client: String?, learnRules: Bool) throws -> AssistantResult {
        if name == "get_transaction" {
            try requireReading()
            return try assistantGetTransaction(args)
        }
        if AssistantTools.reading.contains(name) {
            try requireReading()
            let f = forecast ?? assistantForecast(today: today)
            switch name {
            case "get_balances": return assistantBalances(f, today: today)
            case "get_calendar": return try assistantCalendar(args, f, today: today)
            case "get_retirement": return assistantRetirement(f, today: today)
            case "get_investments": return assistantInvestments(today: today)
            case "get_mortgage": return assistantMortgage(f, today: today)
            case "get_pay": return assistantPay(today: today)
            case "get_spending": return try assistantSpending(args, today: today)
            case "get_bills": return try assistantBills(args, f, today: today)
            default: return try assistantBudget(args, f, today: today)
            }
        }
        if AssistantTools.actions.contains(name) {
            try requireActing()
            let f = forecast ?? assistantForecast(today: today)
            switch name {
            case "mark_paid": return try assistantMarkPaid(args, f, today: today)
            case "skip_occurrence": return try assistantSkip(args, f, today: today)
            case "categorize_transaction": return try assistantCategorize(args, learning: learnRules)
            case "add_scheduled_item": return try assistantAddScheduledItem(args, today: today)
            case "set_budget_plan": return try assistantSetBudgetPlan(args, today: today)
            case "cover_overspending": return try assistantCover(args, f, today: today)
            case "edit_scheduled_item": return try assistantEditScheduledItem(args, f, today: today)
            case "record_raise": return try assistantRecordRaise(args, today: today)
            case "record_transaction": return try assistantRecordTransaction(args, today: today)
            case "close_budget_month": return try assistantCloseMonth(args, f, today: today)
            case "update_mortgage": return try assistantUpdateMortgage(args, today: today)
            case "edit_transaction": return try assistantEditTransaction(args, today: today)
            case "add_payee_rule": return try assistantAddPayeeRule(args)
            case "manage_category": return try assistantManageCategory(args, today: today)
            case "update_transaction": return try assistantUpdateTransaction(args, today: today)
            case "delete_transaction": return try assistantDeleteTransaction(args, client: client)
            case "rename_item", "merge_items", "delete_item", "add_written_as", "remove_written_as":
                return try assistantCatalogChange(name, args)
            default: return try assistantSetBalance(args, f, today: today)
            }
        }
        switch name {
        case "get_finance_context": return AssistantResult(text: assistantContext(today: today))
        case "get_setup_status": return AssistantResult(text: assistantSetupStatus(today: today))
        case "add_receipt": return try assistantAddReceipt(args, client: client)
        case "add_bill": return try assistantAddBill(args, today: today, documents: documents)
        case "set_up_biller": return try assistantSetUpBiller(args, today: today, documents: documents)
        case "add_pay_statement": return try assistantAddPayStatement(args, documents: documents)
        case "set_tax_details": return try assistantSetTaxDetails(args)
        case "add_statement": return try assistantAddStatement(args, today: today, client: client)
        case "add_account": return try assistantAddAccount(args, today: today)
        case "find_regular_items": return assistantFindRegularItems()
        case "schedule_regular_items": return try assistantScheduleRegularItems(args)
        case "set_up_mortgage": return try assistantSetUpMortgage(args, today: today)
        case "list_receipts": return AssistantResult(text: assistantReceipts())
        case "list_items": return AssistantResult(text: assistantItems(args))
        case "remove_receipt": return try assistantRemoveReceipt(args)
        default: throw AssistantError("There's no tool called \(name).")
        }
    }

    /// Dollars that print exactly in JSON (36.34, not 36.340000000000003).
    static func dollars(_ c: Cents) -> NSDecimalNumber { NSDecimalNumber(decimal: Decimal(c) / 100) }

    static func json(_ obj: Any) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: d, as: UTF8.self)
    }

    func assistantContext(today: Day) -> String {
        let cats = categories.filter { !$0.isArchived }.map { path(of: $0.id) }.sorted()
        let items: [[String: Any]] = catalog.sorted { $0.name < $1.name }.map { c in
            var o: [String: Any] = ["name": c.name]
            if let u = c.unit { o["unit"] = u }
            if c.categoryID != nil { o["category"] = path(of: c.categoryID) }
            if !c.aliases.isEmpty { o["writtenAs"] = c.aliases }
            return o
        }
        let cal = BusinessCalendar(years: (today.year - 2)...(today.year + 2), settings: settings)
        let billers: [[String: Any]] = rules.filter(\.hasBill).map { r in
            let t = r.bill!
            var o: [String: Any] = [
                "name": r.name,
                "meters": t.meters.map { ["name": $0.name, "unit": $0.unit] },
                "lines": t.lines.map { l -> [String: Any] in
                    var x: [String: Any] = ["name": l.name, "charged": l.basis.rawValue, "rate": l.rateText(unit: t.meter(l.meterID)?.unit)]
                    if let m = t.meter(l.meterID) { x["meter"] = m.name }
                    if let e = l.ends { x["ends"] = e.description }
                    return x
                }
            ]
            if let last = r.bills?.max(by: { $0.date < $1.date }) {
                o["lastBill"] = ["date": last.date.description, "total": AppData.dollars(last.total)]
            }
            o["frequency"] = HowOften(r.schedule.recurrence)?.rawValue ?? r.schedule.recurrence.label
            if r.isActive, let next = r.nextPayment(onOrAfter: today, calendar: cal) { o["nextDue"] = next.actual.description }
            return o
        }
        let accounts: [[String: Any]] = accounts.map { a in
            var o: [String: Any] = ["name": a.name, "kind": a.kind.label]
            if !a.cardEndings.isEmpty { o["cardNumbers"] = a.cardEndings.sorted() }
            return o
        }
        let waiting: [[String: Any]] = waitingReceipts.map {
            var o: [String: Any] = ["store": $0.receipt.store, "date": $0.receipt.date.description, "total": AppData.dollars($0.receipt.totalCents)]
            o.merge(receiptPayment($0.receipt)) { a, _ in a }
            if let why = receiptWaitReason($0.receipt) { o["waitingBecause"] = why }
            return o
        }
        let live = Dictionary(transactions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let matched: [[String: Any]] = (receipts ?? []).compactMap { s -> (StoredReceipt, Transaction)? in
            s.transactionID.flatMap { live[$0] }.map { (s, $0) }
        }.sorted { $0.0.added > $1.0.added }.prefix(10).map { s, t in
            var o: [String: Any] = ["store": s.receipt.store, "date": s.receipt.date.description, "total": AppData.dollars(s.receipt.totalCents),
                                    "transactionId": t.id.uuidString, "account": account(t.accountID)?.name ?? "?"]
            o.merge(receiptPayment(s.receipt)) { a, _ in a }
            return o
        }
        var province: [String: Any] = ["name": settings.home.name, "code": settings.home.rawValue, "payAndTaxRulesBuilt": settings.home.rulesBuilt,
                                     "retirementPlanRulesBuilt": settings.home.planRulesBuilt]
        if let notice = settings.home.notices { province["note"] = notice }
        var context: [String: Any] = [
            "today": today.description,
            "province": province,
            "categories": cats,
            "items": items,
            "billers": billers,
            "accounts": accounts,
            "receiptsWaitingForStatements": waiting,
            "receiptsMatchedLately": matched,
            "pay": payroll.map { p -> [String: Any] in
                var o: [String: Any] = ["employer": p.employer, "statements": p.statements.count]
                if let last = p.statements.map(\.payDate).max() { o["lastStatement"] = last.description }
                if let others = otherJobs, !others.isEmpty {
                    o["otherJobs"] = others.map { j -> [String: Any] in
                        var x: [String: Any] = ["employer": j.employer, "statements": j.statements.count]
                        if let r = rule(j.ruleID) { x["depositedBy"] = r.name }
                        return x
                    }
                }
                return o
            } ?? [:]
        ]
        if let m = mortgage { context["mortgage"] = ["extraPayments": m.extras.map { mortgageExtraContext($0, today: today, calendar: cal) }] }
        return AppData.json(context)
    }

    /// An extra mortgage payment as get_finance_context lists it: no amount, as it gives none of the household's money.
    func mortgageExtraContext(_ p: ExtraPaymentPlan, today: Day, calendar: BusinessCalendar) -> [String: Any] {
        var o: [String: Any] = ["name": p.name, "enabled": p.enabled]
        if case .once(let day) = p.schedule.recurrence {
            o["frequency"] = "once"; o["date"] = day.description
        } else {
            o["frequency"] = HowOften(p.schedule.recurrence)?.rawValue ?? p.schedule.recurrence.label
            o["startDate"] = p.schedule.start.description
            if case .on(let last) = p.schedule.end { o["endDate"] = last.description }
            if p.enabled, let next = p.schedule.occurrences(from: today, through: today.adding(months: 24), calendar: calendar).first {
                o["nextDue"] = next.actual.description
            }
        }
        return o
    }

    /// Reads a receipt or bill from a tool's arguments with the file reader, checking its dates first: the reader
    /// takes 2026-11-31 as 1 Dec. `field` names the object in the arguments it came from, for the refusal.
    static func decode<T>(_ args: [String: Any], format: String, field: String? = nil, read: (Data) throws -> T) throws -> T {
        for key in ["date", "from", "to"] { _ = try assistantDay(args[key], field.map { "\($0).\(key)" } ?? key) }
        var obj = args
        obj["format"] = format
        obj["version"] = 1
        obj.removeValue(forKey: "document")
        let raw = try JSONSerialization.data(withJSONObject: obj)
        do { return try read(raw) } catch { throw AssistantError(error.localizedDescription) }
    }

    mutating func assistantAddReceipt(_ args: [String: Any], client: String? = nil) throws -> AssistantResult {
        let names: ReceiptNames
        if let raw = try AppData.assistantText(args["itemNames"], "itemNames") {
            guard let n = ReceiptNames(rawValue: raw) else {
                throw AssistantError("`itemNames` should be \(ReceiptNames.allCases.map(\.rawValue).joined(separator: ", ")). Nothing was changed.")
            }
            names = n
        } else { names = .auto }
        var fields = args
        fields.removeValue(forKey: "itemNames")
        let r = try AppData.decode(fields, format: Receipt.formatName, read: Receipts.read)
        let unknown = Set(r.lines.compactMap(\.category).filter { categoryID(fromText: $0) == nil })
        let newItems = Set(r.lines.filter { r.total < 0 ? $0.amount < 0 : $0.amount > 0 }.compactMap(\.name)
            .filter { item(matching: $0) == nil })
        let added = addReceiptSaying(r, fileName: "From \(AssistantClient.inSentence(client))", names: names)
        let what = "\(r.store), \(Money.format(r.totalCents)) on \(r.date.medium)"
        func on(_ id: UUID) -> String {
            guard let t = transactions.first(where: { $0.id == id }) else { return "a transaction" }
            // Its description and date only to an assistant that may read transactions.
            guard settings.allows(.reading) else {
                return "a transaction in \(account(t.accountID)?.name ?? "an account") (transaction id \(t.id.uuidString))"
            }
            return "“\(t.payee)” on \(t.date.medium) in \(account(t.accountID)?.name ?? "an account") (transaction id \(t.id.uuidString))"
        }
        var s: String
        switch added.outcome {
        case .matched(let id):
            s = "Added the receipt from \(what). Status: matched. It matched \(on(id)), which is now split into \(r.lines.count + (r.taxes?.count ?? 0)) lines."
        case .waiting:
            s = "Added the receipt from \(what). Status: waiting. " + (added.waitingBecause
                ?? "No transaction matches it yet (same amount, from the day before to five days after, in an account its card can be in), so it will be matched when the statement with that purchase is imported.")
        case .updated(let id):
            s = "This receipt (\(what)) was already in the app; it's been replaced with this copy."
            if let r = added.released {
                // What that transaction holds only to an assistant that may read transactions.
                s += " " + (settings.allows(.reading) ? r
                    : "It was matched to a transaction in an account its card isn't on, so the lines it gave that transaction were taken off" + (added.releasedFrom.map { " (id \($0.uuidString))" } ?? "") + ".")
            }
            if let id {
                s += " Status: matched to \(on(id))."
                // What the lines were is the user's own; only an assistant that may read transactions is told.
                let n = r.lines.count + (r.taxes ?? []).filter { Receipts.cents($0.amount) != 0 }.count
                s += settings.allows(.reading) ? "\nIts transaction's lines: " + added.lineChanges.joined(separator: "; ")
                    : "\nIts transaction now has this receipt's \(n) line\(n == 1 ? "" : "s")."
            } else {
                s += " Status: waiting. " + (added.waitingBecause ?? "No transaction matches it yet.")
            }
        }
        if !added.catalogue.isEmpty { s += "\nCatalogue: " + added.catalogue.joined(separator: " ") }
        let made = newItems.filter { n in !added.catalogue.contains { $0.contains("“\(n)”") } }
        if !made.isEmpty { s += "\nNew in the item catalogue: \(made.sorted().joined(separator: ", "))." }
        if !unknown.isEmpty { s += "\nNot categories the app has, so those lines go under the transaction's category: \(unknown.sorted().joined(separator: ", "))." }
        return AssistantResult(text: s, banner: "added a receipt from \(what).")
    }

    /// The next bill's estimate, for saying how a new bill changed it.
    /// For a bill paid for a term, the estimate on the payment after the one the bill pays (`RecurringRule.nextBillDay`),
    /// so a line that ends before then is left out, as the forecast leaves it out. Otherwise a month after the bill.
    func nextEstimate(_ rule: UUID, after b: BillFile) -> Cents? {
        guard let r = rules.first(where: { $0.id == rule }), let t = r.bill else { return nil }
        let day = r.paysForATerm
            ? r.nextBillDay(after: b.date, from: b.from, wholeTerm: r.coversWholeTerm(Bill(date: b.date, from: b.from, to: b.to)),
                            calendar: BusinessCalendar(years: (b.date.year - 1)...(b.date.year + 3), settings: settings))
            : nil
        return t.estimate(on: day ?? b.date.adding(months: 1)).reduce(0) { $0 + $1.amount }
    }

    func rateTexts(_ rule: UUID) -> [UUID: (String, String)] {
        guard let t = rules.first(where: { $0.id == rule })?.bill else { return [:] }
        return Dictionary(uniqueKeysWithValues: t.lines.map { ($0.id, ($0.name, $0.rateText(unit: t.meter($0.meterID)?.unit))) })
    }

    mutating func assistantAddBill(_ args: [String: Any], today: Day, documents: BillDocuments?) throws -> AssistantResult {
        let b = try AppData.decode(args, format: BillFile.formatName, read: BillFiles.read)
        let problems = billProblems(b)
        guard problems.isEmpty, let r = billRule(for: b.biller) else { throw AssistantError(problems.joined(separator: " ")) }
        var doc: String?
        if let path = args["document"] as? String, !path.isEmpty, let documents {
            doc = try documents.store(URL(fileURLWithPath: (path as NSString).expandingTildeInPath), biller: r.name, date: b.date)
        }
        let beforeRates = rateTexts(r.id)
        let beforeNext = nextEstimate(r.id, after: b)
        let f = try fileBill(b, document: doc, followTermOn: today)
        var s = "Filed the \(f.ruleName) bill dated \(b.date.medium): \(Money.format(b.totalCents))\(f.replaced ? ", replacing the copy with that date" : "")."
        if let r = rules.first(where: { $0.id == f.ruleID }), let n = termNote(r, bill: f.billID) {
            s += " It pays for \(b.from.map { f in b.to.map { "the term \(f.medium) to \($0.medium)" } ?? "the term from \(f.medium)" } ?? "a term"): \(n)."
        }
        if doc != nil { s += " Kept a copy of the document with it." }
        // The payment is a transaction the assistant hasn't been shown unless reading is on; the banner, on the
        // person's own screen, keeps its amount.
        if let p = settings.claudeReads == true ? f.payment : f.paymentWithoutAmounts { s += "\n" + p }
        if !f.unlinked.isEmpty {
            s += "\nNot on the template, so kept on this bill but left out of estimates: \(f.unlinked.joined(separator: ", ")). If one is a regular charge, it needs a line on the template (Bills screen) or the template line's name."
        }
        let changes = rateTexts(r.id).compactMap { id, now -> String? in
            guard let was = beforeRates[id], was.1 != now.1 else { return nil }
            return "\(now.0): \(was.1) → \(now.1)"
        }.sorted()
        if !changes.isEmpty { s += "\nRates refitted from this bill: \(changes.joined(separator: "; "))." }
        if let n = nextEstimate(r.id, after: b) {
            s += "\nEstimate for the next bill: \(Money.format(n))" + (beforeNext.map { $0 != n ? " (was \(Money.format($0)))" : "" } ?? "") + "."
        }
        return AssistantResult(text: s, banner: "filed the \(f.ruleName) bill dated \(b.date.medium) (\(Money.format(b.totalCents)))." + (f.payment.map { " " + $0 } ?? ""))
    }

    mutating func assistantSetUpBiller(_ args: [String: Any], today: Day, documents: BillDocuments?) throws -> AssistantResult {
        guard let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            throw AssistantError("It needs a name.")
        }
        // A recurring item you already have (set up by hand) gets the bill template; its account, dates and
        // category stay as they are.
        let existing = rules.first(where: { Catalog.key($0.name) == Catalog.key(name) })
        if let existing, existing.hasBill {
            throw AssistantError("\(existing.name) is already set up with a bill template; use add_bill for its bills. Nothing was changed.")
        }
        if let existing, existing.direction != .expense {
            throw AssistantError("\(existing.name) is a scheduled \(existing.direction == .income ? "income" : "transfer"), not a bill. Nothing was changed.")
        }
        var acct: Account? = existing.flatMap { account($0.accountID) }
        if existing == nil {
            let accountText = args["account"] as? String ?? ""
            guard let a = accounts.first(where: { Catalog.key($0.name) == Catalog.key(accountText) }) else {
                throw AssistantError("No account is called “\(accountText)”. Accounts: \(accounts.map(\.name).joined(separator: ", ")).")
            }
            acct = a
        }
        var category: UUID? = existing?.categoryID
        if existing == nil, let c = args["category"] as? String, !c.isEmpty {
            guard let id = categoryID(fromText: c) else { throw AssistantError("No category is called “\(c)”. Use a path from get_finance_context.") }
            category = id
        }
        let how: HowOften
        if let raw = args["frequency"], !(raw is NSNull) {
            guard let h = (raw as? String).flatMap({ HowOften(rawValue: $0.lowercased()) }), AssistantTools.billFrequencies.contains(h) else {
                throw AssistantError("frequency should be \(HowOften.list(AssistantTools.billFrequencies)). Nothing was changed.")
            }
            how = h
        } else { how = .monthly }
        var recurrence: Recurrence = .monthly(.day(1))
        var firstPayment: Day?
        if existing == nil {
            let paymentDay = args["paymentDay"].flatMap { $0 is NSNull ? nil : $0 }
            if how == .monthly {
                if let d = args["paymentDate"], !(d is NSNull) {
                    throw AssistantError("paymentDate is for a quarterly, semiannual or yearly bill; a monthly one takes paymentDay. Nothing was changed.")
                }
                if let n = paymentDay as? Int, (1...31).contains(n) { recurrence = .monthly(.day(n)) }
                else if let n = paymentDay as? Double, n == n.rounded(), (1...31).contains(n) { recurrence = .monthly(.day(Int(n))) }
                else if (paymentDay as? String)?.lowercased() == "last" { recurrence = .monthly(.last) }
                else { throw AssistantError("paymentDay should be a day of the month (1–31) or \"last\".") }
            } else {
                guard paymentDay == nil else {
                    throw AssistantError("A \(how.rawValue) bill takes paymentDate (yyyy-mm-dd, the first payment), not paymentDay. Nothing was changed.")
                }
                guard let d = try AppData.assistantDay(args["paymentDate"], "paymentDate") else {
                    throw AssistantError("A \(how.rawValue) bill needs paymentDate: yyyy-mm-dd of its first payment, usually the day its term starts. Nothing was changed.")
                }
                guard abs(today.days(until: d)) <= AssistantTools.farthestStartYears * 366 else {
                    throw AssistantError("`paymentDate` is more than \(AssistantTools.farthestStartYears) years from today. Nothing was changed.")
                }
                recurrence = how.recurrence(from: d)
                firstPayment = d
            }
        }

        var meters: [BillMeter] = []
        for m in args["meters"] as? [[String: Any]] ?? [] {
            guard let n = m["name"] as? String, let u = m["unit"] as? String, !n.isEmpty, !u.isEmpty else {
                throw AssistantError("Each meter needs a name and a unit.")
            }
            meters.append(BillMeter(name: n, unit: u))
        }
        func meter(_ text: Any?) -> BillMeter? {
            guard let t = text as? String, !t.isEmpty else { return nil }
            return meters.first { Catalog.key($0.name) == Catalog.key(t) || Catalog.key($0.unit) == Catalog.key(t) }
        }
        var lines: [BillLine] = []
        var problems: [String] = []
        for x in args["lines"] as? [[String: Any]] ?? [] {
            guard let n = x["name"] as? String, !n.isEmpty else { problems.append("A line has no name."); continue }
            let ends: Day?
            do { ends = try AppData.assistantDay(x["ends"], "ends") } catch {
                problems.append("“\(n)”: \(error.localizedDescription)")
                continue
            }
            guard let basis = (x["charged"] as? String).flatMap(BillBasis.init(rawValue:)) else {
                problems.append("“\(n)” needs charged: usage, daily, dailyAndUsage, fixed or tax."); continue
            }
            let m = meter(x["meter"])
            if x["meter"] as? String != nil, m == nil { problems.append("“\(n)” names a meter that isn't in meters.") }
            if basis.needsMeter && m == nil {
                if meters.count == 1 { } else { problems.append("“\(n)” is charged by use, so it needs a meter."); continue }
            }
            var l = BillLine(name: n, basis: basis, meterID: (m ?? (basis.needsMeter ? meters.first : nil))?.id,
                             rate: basis == .tax ? 0.05 : 0, isUsage: basis == .usage,
                             ends: ends)
            if x["untaxed"] as? Bool == true { l.untaxed = true }
            lines.append(l)
        }
        if lines.isEmpty { problems.append("It needs at least one line.") }
        if Set(lines.map { Catalog.key($0.name) }).count != lines.count { problems.append("Two lines have the same name; give each its own.") }
        guard problems.isEmpty else { throw AssistantError(problems.joined(separator: " ") + " Nothing was changed.") }

        guard var first = args["firstBill"] as? [String: Any] else { throw AssistantError("It needs firstBill.") }
        first["biller"] = name
        let b = try AppData.decode(first, format: BillFile.formatName, field: "firstBill", read: BillFiles.read)
        let match = (args["matchText"] as? [String])?.filter { !$0.isEmpty }.map { $0.lowercased() }
        var rule = existing ?? RecurringRule(name: name, direction: .expense, amount: .fixed(b.totalCents),
                                             schedule: Schedule(recurrence, start: firstPayment ?? b.date), accountID: acct!.id,
                                             categoryID: category, matchText: match?.isEmpty == false ? match! : [name.lowercased()])
        rule.setUpBill(BillTemplate(meters: meters, lines: lines, days: Double(b.from.flatMap { f in b.to.map { f.days(until: $0) + 1 } } ?? 30),
                                    followsBills: true))
        // Checked on a copy first, so a bill that doesn't fit leaves nothing behind.
        var trial = self
        if let existing, let i = trial.rules.firstIndex(where: { $0.id == existing.id }) { trial.rules[i] = rule } else { trial.rules.append(rule) }
        let probs = trial.billProblems(b)
        guard probs.isEmpty else { throw AssistantError(probs.joined(separator: " ") + " Nothing was changed.") }
        var doc: String?
        if let path = first["document"] as? String, !path.isEmpty, let documents {
            doc = try documents.store(URL(fileURLWithPath: (path as NSString).expandingTildeInPath), biller: name, date: b.date)
        }
        // The payment date given is the one to keep: the first bill doesn't move it.
        let f = try trial.fileBill(b, document: doc)
        self = trial
        let t = rules.first { $0.id == f.ruleID }!.bill!
        let when: String = {
            if case .monthly(let md) = rule.schedule.recurrence { return "on the \(md.label)" }
            switch HowOften(rule.schedule.recurrence) {
            case .quarterly?: return "quarterly"
            case .semiannual?: return "twice a year"
            case .yearly?: return "yearly"
            default: return rule.schedule.recurrence.label.lowercased()
            }
        }() + (rules.first { $0.id == f.ruleID }.flatMap { termNote($0, bill: f.billID) }.map { " (\($0))" } ?? "")
        var s = (existing != nil ? "Added a bill template to your existing scheduled item \(rule.name) (its account, dates and category are unchanged): paid from \(acct?.name ?? "its account") \(when), with"
                                 : "Set up \(name), paid from \(acct?.name ?? "") \(when), with") + " \(t.lines.count) line\(t.lines.count == 1 ? "" : "s"), and filed the \(b.date.medium) bill (\(Money.format(b.totalCents)))."
        s += "\nRates from that bill: " + t.lines.map { "\($0.name) \($0.rateText(unit: t.meter($0.meterID)?.unit))" }.joined(separator: "; ") + "."
        if !f.unlinked.isEmpty { s += "\nNot matched to a line, so left out of estimates: \(f.unlinked.joined(separator: ", "))." }
        if !meters.isEmpty { s += "\nUse is the same every month until more bills arrive; each new bill refines the seasons and rates." }
        if let n = nextEstimate(f.ruleID, after: b) { s += "\nEstimate for the next bill: \(Money.format(n))." }
        return AssistantResult(text: s, banner: "set up \(name) and filed its \(b.date.medium) bill.")
    }

    /// For a bill paid for a term: "this bill is due Aug 24, 2026; the next Aug 24, 2027". Nil for one paid monthly or
    /// more often.
    func termNote(_ r: RecurringRule, bill: UUID) -> String? {
        guard r.paysForATerm, let b = r.bills?.first(where: { $0.id == bill }) else { return nil }
        let cal = BusinessCalendar(years: (b.date.year - 1)...(b.date.year + 2), settings: settings)
        guard let due = r.billPaymentDays(calendar: cal)[b.id] else { return nil }
        var s = "this bill is due \(due.medium)"
        if let next = r.payment(after: due, calendar: cal) { s += "; the next \(next.due.medium)" }
        return s
    }

    /// A receipt's payment method and last four digits, for the answers.
    func receiptPayment(_ r: Receipt) -> [String: Any] {
        var x: [String: Any] = [:]
        if let m = r.payment?.method, !m.isEmpty { x["paymentMethod"] = m }
        if let l = r.payment?.last4.flatMap(Receipts.lastFour) { x["paymentLast4"] = l }
        return x
    }

    func assistantReceipts() -> String {
        let ids = Set(transactions.map(\.id))
        let all = receipts ?? []
        func o(_ s: StoredReceipt) -> [String: Any] {
            var x: [String: Any] = ["store": s.receipt.store, "date": s.receipt.date.description, "total": AppData.dollars(s.receipt.totalCents),
                                    "lines": s.receipt.lines.count]
            if let t = s.receipt.time { x["time"] = t }
            x.merge(receiptPayment(s.receipt)) { a, _ in a }
            if let t = s.transactionID, ids.contains(t), let tx = transactions.first(where: { $0.id == t }) {
                x["transaction"] = "\(tx.payee) on \(tx.date) in \(account(tx.accountID)?.name ?? "?")"
                x["transactionId"] = tx.id.uuidString
                x["account"] = account(tx.accountID)?.name ?? "?"
                x["status"] = "matched"
            } else {
                x["status"] = "waiting"
                if let why = receiptWaitReason(s.receipt) { x["waitingBecause"] = why }
            }
            return x
        }
        let matched = all.filter { $0.transactionID.map(ids.contains) ?? false }.sorted { $0.added > $1.added }.prefix(20)
        return AppData.json(["waiting": waitingReceipts.map(o), "matched": matched.map(o)] as [String: Any])
    }

    mutating func assistantRemoveReceipt(_ args: [String: Any]) throws -> AssistantResult {
        guard let store = args["store"] as? String, let d = try AppData.assistantDay(args["date"], "date"),
              let total = (args["total"] as? Double) ?? (args["total"] as? Int).map(Double.init),
              let cents = Money.cents(checking: total) else {
            throw AssistantError("It needs the receipt's store, date (yyyy-mm-dd) and total.")
        }
        let time = (args["time"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let k = Catalog.key(store)
        let found = (receipts ?? []).filter { $0.receipt.date == d && $0.receipt.totalCents == cents
            && (Catalog.key($0.receipt.store).contains(k) || k.contains(Catalog.key($0.receipt.store)))
            && (time == nil || $0.receipt.time == time) }
        guard found.count == 1, let s = found.first else {
            throw AssistantError(found.isEmpty ? "No receipt from \(store) on \(d) for \(Money.format(cents))\(time.map { " at \($0)" } ?? "")."
                                 : "More than one receipt fits; give the store's full name, or the time list_receipts shows.")
        }
        let clear = try AppData.assistantFlag(args["clear_lines"], "clear_lines") ?? false
        let before = s.transactionID.flatMap { t in transactions.first { $0.id == t } }
        let affected = deleteReceipt(s.id, clearingLines: clear)
        var text = "Removed the receipt from \(s.receipt.store) on \(d.medium)."
        if let id = affected, let tx = transactions.first(where: { $0.id == id }) {
            let cleared = clear && (before?.lines?.isEmpty == false) && tx.lines == nil
            text += " Its transaction (“\(tx.payee)”, \(Money.format(tx.amount)), transaction id \(id.uuidString)) "
            text += cleared ? "no longer has its lines: it's filed under \(tx.categoryID.map { path(of: $0) } ?? "no category yet") as one amount."
                : clear ? "keeps its lines: they didn't come from this receipt." : "keeps its lines (clear_lines takes them off)."
            text += " A receipt can be matched to it again."
            if tx.isManual, before?.memo == "Receipt from \(s.receipt.store)" {
                text += " It was typed in, maybe recorded from this receipt: the user can delete it (delete_transaction) if it shouldn't be there."
            }
        } else {
            text += " It wasn't matched to a transaction."
        }
        return AssistantResult(text: text, banner: "removed the receipt from \(s.receipt.store) on \(d.medium).")
    }
}
