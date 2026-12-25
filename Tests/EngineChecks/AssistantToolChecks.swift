import Foundation
import FinanceCore

/// The AI-assistant tools as an assistant calls them (`runAssistantTool`), on the made-up household on Thu 10 Dec
/// 2026: which switch each one needs, what it says with reading off, that a refusal changes nothing, that the same
/// call twice is safe, and that Undo takes back a whole run of changes.
struct AssistantToolChecks {
    let today = Day(2026, 12, 10)

    /// One call of a tool, and what it should need.
    struct Call {
        let tool: String
        let args: [String: Any]
        /// The switch it needs, or nil for none.
        let needs: AssistantSwitch?
        /// Only looks: the app doesn't save after it (`AssistantTools.readOnly`).
        let readOnly: Bool
        /// Changes the mortgage, so it's run on the household with the demo's mortgage set up.
        var needsMortgage = false
    }

    enum Outcome {
        case answered(AssistantResult)
        case switchOff(AssistantSwitch)
        case refused(String)

        var answer: AssistantResult? { if case .answered(let r) = self { return r }; return nil }
        var refusal: String? { if case .refused(let m) = self { return m }; return nil }
    }

    func call(_ d: inout AppData, _ tool: String, _ args: [String: Any]) -> Outcome {
        do { return .answered(try d.runAssistantTool(tool, args, today: today, documents: nil)) }
        catch let off as AssistantSwitchOff { return .switchOff(off.which) }
        catch { return .refused(error.localizedDescription) }
    }
    func call(_ d: inout AppData, _ c: Call) -> Outcome { call(&d, c.tool, c.args) }

    /// The household as a call needs it: with the demo's mortgage back on its account, for one that changes it.
    func base(_ d: AppData, for c: Call) -> AppData {
        guard c.needsMortgage, d.mortgage == nil, var m = Demo.make(today: today).mortgage,
              let account = d.accounts.first(where: { $0.kind == .mortgage }), let chequing = d.accounts.first(where: { $0.name == "Everyday Chequing" })
        else { return d }
        m.accountID = account.id
        m.payFromAccountID = chequing.id
        var with = d
        with.mortgage = m
        return with
    }

    func encoded(_ d: AppData) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(d)) ?? Data()
    }

    func withSwitches(_ d: AppData, reading: Bool, acting: Bool) -> AppData {
        var d = d
        d.settings.allow(.reading, reading)
        d.settings.allow(.acting, acting)
        return d
    }

    /// The demo with both switches off, a receipt from Corner Bakery ($6.25 on 9 Dec) waiting for its statement so
    /// remove_receipt has one to remove, and its mortgage taken off so set_up_mortgage has one to set up.
    func household() -> AppData {
        var d = Demo.make(today: today)
        let bread = Receipt(store: "Corner Bakery", date: Day(2026, 12, 9),
                            lines: [ReceiptLine(text: "SOURDOUGH", name: "Sourdough loaf", quantity: 1, amount: 6.25)], total: 6.25)
        _ = d.addReceipt(bread, fileName: "made-up.json")
        d.mortgage = nil
        return d
    }

    /// One call of every tool that works on `household()`, with the switch it needs worked out by hand from what it
    /// shows or changes: the three that show balances, transactions and the budget need reading; the four chores
    /// need acting; what files a document the person handed over, or only says what's set up, needs neither.
    func calls(_ d: AppData) -> [Call] {
        let gym = ProjectionEngine.project(d, today: today).items.first { $0.name == "Gym membership" && Manual.canConfirm($0) }
        let items = d.catalog
        let written = items.first { !$0.aliases.isEmpty } ?? CatalogItem(name: "no item written another way", aliases: ["none"])
        let telusLines: [[String: Any]] = [["name": "Internet 1 Gbps", "amount": 85.0], ["name": "Mobile, 2 lines", "amount": 115.0],
                                           ["name": "Phone payment", "amount": 33.5], ["name": "GST", "amount": 10.0]]
        return [
            Call(tool: "get_finance_context", args: [:], needs: nil, readOnly: true),
            Call(tool: "get_setup_status", args: [:], needs: nil, readOnly: true),
            Call(tool: "add_receipt", args: ["store": "Riverside Market", "date": "2026-12-09", "total": 4.5,
                                             "lines": [["text": "APPLES GALA", "name": "Gala apples", "amount": 4.5]]], needs: nil, readOnly: false),
            Call(tool: "add_bill", args: ["biller": "Telus", "date": "2026-12-09", "lines": telusLines, "total": 243.5], needs: nil, readOnly: false),
            Call(tool: "set_up_biller", args: ["name": "Bow River Water", "account": "Everyday Chequing", "category": "Utilities", "paymentDay": 20,
                                               "lines": [["name": "Service", "charged": "fixed"]],
                                               "firstBill": ["date": "2026-11-20", "lines": [["name": "Service", "amount": 40.0]], "total": 40.0]],
                 needs: nil, readOnly: false),
            Call(tool: "add_pay_statement", args: payStatement(net: 3_155.0, items: [("Regular", "earning", 4_000.0), ("Federal Tax", "incomeTax", 600.0),
                                                                                   ("CPP", "cpp", 200.0), ("EI", "ei", 45.0)]),
                 needs: nil, readOnly: false),
            Call(tool: "set_tax_details", args: ["otherIncome": 500.0], needs: nil, readOnly: false),
            Call(tool: "add_statement", args: ["account": ["name": "Credit Union Savings", "kind": "savings", "lastDigits": "4321"],
                                               "from": "2026-11-01", "to": "2026-11-30", "openingBalance": 100.0, "closingBalance": 100.25,
                                               "rows": [["date": "2026-11-30", "description": "INTEREST", "amount": 0.25]]],
                 needs: nil, readOnly: false),
            Call(tool: "add_account", args: ["name": "Line of credit", "kind": "loan"], needs: nil, readOnly: false),
            Call(tool: "find_regular_items", args: [:], needs: nil, readOnly: true),
            Call(tool: "schedule_regular_items", args: ["items": ["Indigo"]], needs: nil, readOnly: false),
            Call(tool: "set_up_mortgage", args: ["balance": 318_000.0, "balanceDate": "2026-12-01", "interestRate": 4.29, "payment": 1_850.0,
                                                 "frequency": "monthly", "paymentDate": "2026-12-01", "name": "Mortgage"],
                 needs: nil, readOnly: false),
            Call(tool: "list_receipts", args: [:], needs: nil, readOnly: true),
            Call(tool: "remove_receipt", args: ["store": "Corner Bakery", "date": "2026-12-09", "total": 6.25], needs: nil, readOnly: false),
            Call(tool: "get_balances", args: [:], needs: .reading, readOnly: true),
            Call(tool: "get_calendar", args: ["from": "2026-12-10", "through": "2026-12-16"], needs: .reading, readOnly: true),
            Call(tool: "get_budget", args: [:], needs: .reading, readOnly: true),
            Call(tool: "get_retirement", args: [:], needs: .reading, readOnly: true),
            Call(tool: "get_investments", args: [:], needs: .reading, readOnly: true),
            Call(tool: "get_mortgage", args: [:], needs: .reading, readOnly: true),
            Call(tool: "get_pay", args: [:], needs: .reading, readOnly: true),
            Call(tool: "get_spending", args: [:], needs: .reading, readOnly: true),
            Call(tool: "get_bills", args: ["biller": "Enmax"], needs: .reading, readOnly: true),
            Call(tool: "mark_paid", args: ["id": gym?.id ?? "no gym membership"], needs: .acting, readOnly: false),
            Call(tool: "skip_occurrence", args: ["id": gym?.id ?? "no gym membership"], needs: .acting, readOnly: false),
            Call(tool: "categorize_transaction", args: ["payee": "Indigo", "date": "2026-12-06", "category": "Home › Household supplies"],
                 needs: .acting, readOnly: false),
            Call(tool: "set_balance", args: ["account": "TFSA", "balance": 43_000.0], needs: .acting, readOnly: false),
            Call(tool: "add_scheduled_item", args: ["name": "Savings top-up", "kind": "transfer", "amount": 750.0, "account": "Everyday Chequing",
                                                    "toAccount": "High-Interest Savings", "frequency": "twiceMonthly", "startDate": "2027-03-01",
                                                    "secondDay": 15, "shift": "before", "calendar": "payroll"],
                 needs: .acting, readOnly: false),
            Call(tool: "set_budget_plan", args: ["category": "Food › Groceries", "amount": 600.0], needs: .acting, readOnly: false),
            Call(tool: "cover_overspending", args: ["category": "Gifts & donations", "from": "nextMonth"], needs: .acting, readOnly: false),
            Call(tool: "edit_scheduled_item", args: ["name": "Netflix", "amount": 22.99], needs: .acting, readOnly: false),
            Call(tool: "record_raise", args: ["from": "2027-04-01", "gross": 4_100], needs: .acting, readOnly: false),
            Call(tool: "record_transaction", args: ["amount": 180.0, "account": "Everyday Chequing", "payee": "Plumber",
                                                    "category": "Irregular › Home & yard"],
                 needs: .acting, readOnly: false),
            Call(tool: "close_budget_month", args: ["month": "2026-11", "to": "nextMonth"], needs: .acting, readOnly: false),
            Call(tool: "update_mortgage", args: ["termName": "6-year fixed"], needs: .acting, readOnly: false, needsMortgage: true),
            Call(tool: "edit_transaction", args: ["payee": "Indigo", "date": "2026-12-06", "newPayee": "Indigo Books"],
                 needs: .acting, readOnly: false),
            Call(tool: "add_payee_rule", args: ["contains": ["northside market"], "category": "Food › Groceries"],
                 needs: .acting, readOnly: false),
            Call(tool: "manage_category", args: ["action": "add", "category": "Pets", "under": "Home"], needs: .acting, readOnly: false),
            Call(tool: "list_items", args: [:], needs: nil, readOnly: true),
            Call(tool: "get_transaction", args: ["id": d.transactions[0].id.uuidString], needs: .reading, readOnly: true),
            Call(tool: "update_transaction", args: ["id": d.transactions[0].id.uuidString, "note": "Checked"], needs: .acting, readOnly: false),
            Call(tool: "delete_transaction", args: ["id": d.transactions[0].id.uuidString], needs: .acting, readOnly: false),
            Call(tool: "rename_item", args: ["item": items[0].name, "newName": "Renamed item"], needs: .acting, readOnly: false),
            Call(tool: "merge_items", args: ["item": items[0].name, "into": items[1].name], needs: .acting, readOnly: false),
            Call(tool: "delete_item", args: ["item": items[0].name, "reassignTo": items[1].name], needs: .acting, readOnly: false),
            Call(tool: "add_written_as", args: ["item": items[0].name, "text": "MADE UP TEXT"], needs: .acting, readOnly: false),
            Call(tool: "remove_written_as", args: ["item": written.name, "text": written.aliases[0]], needs: .acting, readOnly: false)
        ]
    }

    /// add_pay_statement's arguments for Prairie Ridge Engineering's pay on 30 Nov 2026, or `payDate`.
    func payStatement(net: Double, items: [(String, String, Double)], payDate: String = "2026-11-30") -> [String: Any] {
        ["employer": "Prairie Ridge Engineering", "payDate": payDate, "net": net,
         "items": items.map { ["name": $0.0, "kind": $0.1, "amount": $0.2] as [String: Any] }]
    }

    // MARK: Switches

    /// Every tool is in the table, and each needs exactly the switch the table says: with it off the call is refused
    /// for that switch and nothing changes, the other switch alone isn't enough, and with it on the same call goes
    /// through. A tool that needs no switch goes through with both off.
    func everyToolHonoursItsSwitch() {
        let home = household()
        let table = calls(home)
        let listed = AssistantTools.list.compactMap { $0["name"] as? String }
        expect(Set(table.map(\.tool)) == Set(listed) && table.count == listed.count,
               "one row per listed tool: missing \(Set(listed).subtracting(table.map(\.tool)).sorted())")
        for c in table {
            let d = base(home, for: c)
            let before = encoded(d)
            var off = d
            switch call(&off, c) {
            case .switchOff(let which):
                expect(c.needs == which, "\(c.tool) was refused for the \(which) switch")
                expect(encoded(off) == before, "\(c.tool) refused for its switch, but changed something")
            case .refused(let m):
                expect(false, "\(c.tool) refused with both switches off: \(m)")
            case .answered:
                expect(c.needs == nil, "\(c.tool) answered with its switch off")
            }
            guard let needs = c.needs else { continue }
            var other = withSwitches(d, reading: needs == .acting, acting: needs == .reading)
            let otherBefore = encoded(other)
            if case .switchOff(let which) = call(&other, c) {
                expect(which == needs, "\(c.tool) with only the other switch on: refused for \(which)")
                expect(encoded(other) == otherBefore, "\(c.tool) refused with only the other switch on, but changed something")
            } else {
                expect(false, "\(c.tool) went through with only the other switch on")
            }
            var on = withSwitches(d, reading: needs == .reading, acting: needs == .acting)
            let m = call(&on, c)
            expect(m.answer != nil, "\(c.tool) with its own switch on: \(m.refusal ?? "refused for a switch")")
        }
    }

    /// A tool listed as only looking changes nothing, so the app is right not to save after it; every other tool in
    /// the table changes the data, so the app saves it and offers Undo. Both switches on.
    func readOnlyToolsChangeNothing() {
        let all = withSwitches(household(), reading: true, acting: true)
        for c in calls(all) {
            let d = base(all, for: c)
            let before = encoded(d)
            expect(c.readOnly == AssistantTools.readOnly.contains(c.tool), "\(c.tool): read-only in the table and the tool list disagree")
            var copy = d
            guard let r = call(&copy, c).answer else { expect(false, "\(c.tool) didn't go through"); continue }
            if c.readOnly || r.confirm != nil {
                // A delete is asked in the app first, so the tool itself changes nothing.
                expect(encoded(copy) == before, "\(c.tool) only looks or asks, but changed the data")
                expect(r.banner == nil, "\(c.tool) only looks or asks, but has a banner: \(r.banner ?? "")")
            } else {
                expect(encoded(copy) != before, "\(c.tool) changed nothing: \(r.text)")
            }
        }
    }

    /// With reading off, no answer gives an account's balance: not the reading tools, which are refused, and not a
    /// tool that goes through, such as set_balance, which says what an account showed only with reading on.
    func noBalanceWithReadingOff() {
        let d = household()
        let p = ProjectionEngine.project(d, today: today)
        // Each balance as an answer would write it: in words ("$3,184.52", or what's owed on a debt), or in JSON as
        // plain dollars ("3184.52", "-1286.44"). The smallest are left out as too likely to turn up as some other amount.
        let cents = d.accounts.map { d.balanceToday($0, p, today: today) }.filter { abs($0) >= 100_000 }
        let inWords = cents.map { Money.format(abs($0)) }
        let inJSON = cents.map { "\(Decimal(abs($0)) / 100)" }
        expect(cents.count >= 8, "the demo's balances: \(inWords)")
        let acting = withSwitches(d, reading: false, acting: true)
        for c in calls(d) {
            var copy = base(acting, for: c)
            guard let r = call(&copy, c).answer else { expect(c.needs == .reading, "\(c.tool) didn't go through"); continue }
            let shown = (inWords + inJSON).filter { r.text.contains($0) }
            expect(shown.isEmpty, "\(c.tool) gave \(shown) with reading off: \(r.text)")
        }
        // With reading on, get_balances gives every one of them in its JSON, so a balance would be seen if it were given.
        var looking = withSwitches(d, reading: true, acting: false)
        let all = call(&looking, "get_balances", [:]).answer?.text ?? ""
        let missing = inJSON.filter { !all.contains($0) }
        expect(missing.isEmpty, "get_balances doesn't write \(missing) that way: \(all.prefix(300))")
        // The same set_balance with reading on says what the TFSA showed, so a balance would be seen if it were given.
        guard let tfsa = d.accounts.first(where: { $0.name == "TFSA" }) else { return expect(false, "the demo has a TFSA") }
        var reading = withSwitches(d, reading: true, acting: true)
        let r = call(&reading, "set_balance", ["account": "TFSA", "balance": 43_000.0]).answer
        let was = Money.format(d.balanceToday(tfsa, p, today: today))
        expect(r?.text.contains("It showed \(was)") == true, "with reading on: \(r?.text ?? "refused")")
    }

    // MARK: Refusals, repeats and Undo

    /// What's refused changes nothing: a due date past the long forecast, an amount paid that's less than zero, a
    /// date that isn't a day, an amount that isn't a number, and a category that's archived, by its path. Acting on,
    /// reading off.
    func refusalsChangeNothing() {
        var d = withSwitches(Demo.make(today: today), reading: false, acting: true)
        guard let coffee = d.categoryID(fromText: "Food › Coffee") else { return expect(false, "the demo has Food › Coffee") }
        d.setArchived(coffee, true)
        let refused: [(tool: String, args: [String: Any], says: String)] = [
            ("mark_paid", ["name": "Telus", "due": "2060-01-26"], "isn't expected on Jan 26, 2060"),
            ("mark_paid", ["name": "Telus", "amount": -5.0], "more than zero"),
            ("mark_paid", ["name": "Telus", "amount": "lots"], "more than zero"),
            ("skip_occurrence", ["name": "Telus", "due": "2026-13-08"], "should be a date like"),
            ("categorize_transaction", ["payee": "Indigo", "date": "2026-11-31", "category": "Gifts & donations"], "should be a date like"),
            ("categorize_transaction", ["payee": "Indigo", "date": "2026-12-06", "category": "Food › Coffee"], "isn't a category the app has"),
            ("set_balance", ["account": "TFSA", "balance": "lots"], "needs the `balance`")
        ]
        let before = encoded(d)
        for x in refused {
            var copy = d
            let m = call(&copy, x.tool, x.args).refusal ?? "not refused"
            expect(m.contains(x.says), "\(x.tool) \(x.args): \(m)")
            expect(encoded(copy) == before, "\(x.tool) was refused but changed something")
        }
    }

    /// The same call sent twice leaves the data as it was after the first: refused (an id that's been used, a biller
    /// or mortgage that's set up, a receipt that's gone, an item that's scheduled) or changing nothing more (an
    /// account or statement that's there, a document filed again over its copy, a category or balance that's so).
    /// Nothing is added twice, and nothing but the ids of a refiled document's lines differs.
    /// mark_paid and skip_occurrence go by id here: by name the second call is for the next one, as asked.
    func sameCallTwiceIsSafe() {
        let d = withSwitches(household(), reading: false, acting: true)
        for c in calls(d) where !c.readOnly {
            var once = base(d, for: c)
            guard call(&once, c).answer != nil else { expect(false, "\(c.tool) didn't go through"); continue }
            var twice = once
            let second = call(&twice, c)
            expect(withoutLineIDs(twice) == withoutLineIDs(once), "\(c.tool) sent again changed the data: \(second.answer?.text ?? second.refusal ?? "")")
        }
    }

    /// The data as JSON with the `id` of each line left blank, and every other id kept: a bill or pay statement filed
    /// again over its copy gives its own lines (`lines`, `items`) new ids, and so do the split transactions it's
    /// applied to. Accounts, transactions, rules, bills and statements keep theirs.
    func withoutLineIDs(_ d: AppData) -> Data {
        func blank(_ value: Any, isLine: Bool) -> Any {
            if let list = value as? [Any] { return list.map { blank($0, isLine: isLine) } }
            guard var object = value as? [String: Any] else { return value }
            if isLine { object["id"] = nil }
            for (key, inner) in object { object[key] = blank(inner, isLine: key == "lines" || key == "items") }
            return object
        }
        guard let json = try? JSONSerialization.jsonObject(with: encoded(d)) else { return Data() }
        return (try? JSONSerialization.data(withJSONObject: blank(json, isLine: false), options: [.sortedKeys])) ?? Data()
    }

    /// Undo puts back the data from before an assistant's first change, whatever it did since: the app keeps that
    /// copy (`DataUndo`), and a tool changes only the data it's run on, so the copy is whole.
    func undoTakesBackARunOfChanges() {
        let d = withSwitches(household(), reading: true, acting: true)
        let before = encoded(d)
        var now = d
        var changed: [String] = []
        for c in calls(d) where !c.readOnly {
            let was = encoded(now)
            if call(&now, c).answer != nil && encoded(now) != was { changed.append(c.tool) }
        }
        expect(changed.count >= 10, "a run of changes: \(changed)")
        expect(encoded(d) == before, "the data from before is untouched by the tools run on the copy")
        let undo = DataUndo(before: d, after: now)
        expect(undo.isSafe(on: now), "Undo is offered right after the run")
        expect(encoded(undo.before) == before, "Undo puts back every byte from before the first change")
    }

    // MARK: Money

    /// Amounts are dollars, written as a number or as text with a dollar sign and thousands commas, and kept to the
    /// cent; a receipt's lines add up in cents, not in floating point.
    ///
    /// Not checked: an amount of 10^17 dollars or more, which overflows `Int` when it's turned into cents and stops
    /// the program, so it would end this run rather than fail one check. See #226.
    func amountsAreDollarsToTheCent() {
        let d = withSwitches(Demo.make(today: today), reading: false, acting: true)
        guard let tfsa = d.accounts.first(where: { $0.name == "TFSA" }) else { return expect(false, "the demo has a TFSA") }
        let written: [(Any, Cents)] = [(1_250.5, 125_050), ("1,250.50", 125_050), ("$1,250.50", 125_050), (0.1 + 0.2, 30), (19.999, 2_000)]
        for (given, cents) in written {
            var copy = d
            _ = call(&copy, "set_balance", ["account": "TFSA", "balance": given])
            expect(copy.account(tfsa.id)?.balance == cents, "\(given) should be \(Money.format(cents)): \(copy.account(tfsa.id).map { Money.format($0.balance) } ?? "")")
        }
        // Ten cents and twenty cents come to thirty cents, though 0.1 + 0.2 isn't 0.3 in floating point.
        var shop = d
        let r = call(&shop, "add_receipt", ["store": "Corner Store", "date": "2026-12-09", "total": 0.3,
                                            "lines": [["text": "GUM", "amount": 0.1], ["text": "MINTS", "amount": 0.2]]])
        expect(r.answer?.text.contains(Money.format(30)) == true && shop.waitingReceipts.count == 1, r.answer?.text ?? r.refusal ?? "")
    }

    // MARK: Fixed, and one known difference

    /// The demo with Telus's 26 Nov bill not filed yet, and its 8 Dec payment from Rewards Visa recorded as $200.00,
    /// whole, as on an equal-payment plan.
    func telusAwaitingItsBill() -> AppData {
        var d = Demo.make(today: today)
        guard let r = d.rules.firstIndex(where: { $0.name == "Telus" }) else { return d }
        let telus = d.rules[r].id
        d.rules[r].bills?.removeAll { $0.date == Day(2026, 11, 26) }
        if let t = d.transactions.firstIndex(where: { $0.ruleID == telus && $0.date == Day(2026, 12, 8) }) {
            d.transactions[t].amount = -20_000
            d.transactions[t].lines = nil
        }
        return d
    }

    /// #222: with reading off, add_bill doesn't say what a recorded payment was.
    ///
    /// Telus's 26 Nov bill comes in: Internet 1 Gbps $85.00, Mobile, 2 lines $115.00, Phone payment $33.50, GST $10.00
    /// (5% of $200.00), $243.50. Its 8 Dec payment was $200.00, so it's left as it is, unsplit. With reading off the
    /// answer says it was a different amount, without the $200.00, as set_balance holds back what an account showed;
    /// the banner, on the person's own screen, keeps it. With reading on the answer gives it.
    func addBillHoldsBackThePaymentWithReadingOff() {
        let d = telusAwaitingItsBill()
        let bill: [String: Any] = ["biller": "Telus", "date": "2026-11-26", "total": 243.5,
                                   "lines": [["name": "Internet 1 Gbps", "amount": 85.0], ["name": "Mobile, 2 lines", "amount": 115.0],
                                             ["name": "Phone payment", "amount": 33.5], ["name": "GST", "amount": 10.0]]]
        var off = d
        guard let r = call(&off, "add_bill", bill).answer else { return expect(false, "the bill is filed") }
        let payment = off.transactions.first { $0.date == Day(2026, 12, 8) && $0.payee == "Telus" }
        expect(payment?.amount == -20_000 && payment?.isSplit == false, "the payment is left as it is")
        expect(!r.text.contains(Money.format(20_000)) && r.text.contains("Rewards Visa was a different amount from the bill, so it's left as it is"),
               "with reading off: \(r.text)")
        expect(r.banner?.contains(Money.format(20_000)) == true, "the banner keeps it: \(r.banner ?? "")")
        var on = withSwitches(d, reading: true, acting: false)
        expect(call(&on, "add_bill", bill).answer?.text.contains(Money.format(20_000)) == true, "with reading on it's given")
    }

    /// #223: the payroll RRSP contribution stands for the pay, so mark_paid and skip_occurrence refuse it and say to
    /// mark or skip the pay itself; nothing changes, and the 15 Dec deposit into Everyday Chequing is still expected.
    func payrollRRSPIsMarkedWithThePay() {
        let d = withSwitches(Demo.make(today: today), reading: false, acting: true)
        let p = ProjectionEngine.project(d, today: today)
        let dec15 = Day(2026, 12, 15)
        let dec16 = Day(2026, 12, 16)
        guard let rrsp = p.items.first(where: { $0.comesWithPay && $0.date == dec15 }), case .rule(let payRule) = rrsp.source,
              let pay = p.items.first(where: { $0.source == rrsp.source && $0.nominal == rrsp.nominal && !$0.comesWithPay }) else {
            return expect(false, "the demo expects the 15 Dec pay and its RRSP contribution")
        }
        let chequing = p.balance(pay.accountID, on: dec16)
        for (tool, args) in [("mark_paid", ["id": rrsp.id]), ("mark_paid", ["name": rrsp.name]), ("skip_occurrence", ["name": rrsp.name])] {
            var copy = d
            let m = call(&copy, tool, args)
            expect(m.refusal != nil, "\(tool) \(args): \(m.answer?.text ?? "")")
            expect(encoded(copy) == encoded(d) && copy.rule(payRule)?.skipped == d.rule(payRule)?.skipped, "\(tool) changed nothing")
            let after = ProjectionEngine.project(copy, today: today)
            expect(after.items.contains { $0.id == pay.id } && after.balance(pay.accountID, on: dec16) == chequing,
                   "the \(Money.format(pay.amount)) deposit is still expected on \(pay.date.medium)")
        }
        // The pay itself is still marked as it was.
        var marked = d
        expect(call(&marked, "mark_paid", ["id": pay.id]).answer != nil, "the pay can be marked")
    }

    /// #224: an archived category isn't found by its path either, so it can't shadow one in use.
    ///
    /// The Subscriptions group and Food › Coffee are archived, and Home › Subscriptions is added. "Subscriptions" is
    /// Home › Subscriptions, the only one in use with that name: the 6 Dec Indigo purchase is filed there and Crave TV
    /// is set up under it. A receipt line under "Food › Coffee" goes under the transaction's category, and the answer
    /// lists it as not a category the app has.
    func archivedCategoriesAreNotFound() {
        var d = withSwitches(Demo.make(today: today), reading: false, acting: true)
        guard let subs = d.categoryID(fromText: "Subscriptions"), let coffee = d.categoryID(fromText: "Food › Coffee"),
              let home = d.categoryID(fromText: "Home") else { return expect(false, "the demo's categories") }
        let flatWhite = d.addItem(name: "Flat white", categoryID: coffee, aliases: ["FLAT WHITE"])
        d.setArchived(subs, true)
        d.setArchived(coffee, true)
        guard let inUse = d.addCategory("Subscriptions", under: home, plan: 0, from: today.firstOfMonth) else { return expect(false, "Home › Subscriptions") }
        expect(d.categoryID(fromText: "Subscriptions") == inUse && d.categoryID(fromText: "Home › Subscriptions") == inUse)
        expect(d.categoryID(fromText: "Food › Coffee") == nil, "an archived path isn't found")

        var filed = d
        let m = call(&filed, "categorize_transaction", ["payee": "Indigo", "date": "2026-12-06", "category": "Subscriptions"])
        expect(m.answer != nil, m.refusal ?? "")
        expect(filed.transactions.first { $0.payee.contains("Indigo") && $0.date == Day(2026, 12, 6) }?.categoryID == inUse, "the Indigo purchase is under Home › Subscriptions")

        var biller = d
        _ = call(&biller, "set_up_biller", ["name": "Crave TV", "account": "Rewards Visa", "category": "Subscriptions", "paymentDay": 3,
                                            "lines": [["name": "Crave", "charged": "fixed"], ["name": "GST", "charged": "tax"]],
                                            "firstBill": ["date": "2026-11-20", "total": 21.0,
                                                          "lines": [["name": "Crave", "amount": 20.0], ["name": "GST", "amount": 1.0]]]])
        let crave = biller.rules.first { $0.name == "Crave TV" }?.categoryID
        expect(crave == inUse, "Crave TV is under \(biller.path(of: crave))")
        // A path to an archived one is refused, as one the app doesn't have.
        var archived = d
        let refused = call(&archived, "set_up_biller", ["name": "Crave TV", "account": "Rewards Visa", "category": "Food › Coffee", "paymentDay": 3,
                                                        "lines": [["name": "Crave", "charged": "fixed"]],
                                                        "firstBill": ["date": "2026-11-20", "total": 20.0, "lines": [["name": "Crave", "amount": 20.0]]]])
        expect(refused.refusal?.contains("No category is called “Food › Coffee”") == true && archived == d, refused.answer?.text ?? refused.refusal ?? "")

        var shop = d
        let r = call(&shop, "add_receipt", ["store": "Bean There Cafe", "date": "2026-12-09", "total": 7.35,
                                            "lines": [["text": "LATTE", "name": "Latte", "amount": 5.5, "category": "Food › Coffee"],
                                                      ["text": "MUFFIN", "name": "Muffin", "amount": 1.5, "category": "Food › Takeout"]],
                                            "taxes": [["name": "GST", "amount": 0.35]]])
        expect(shop.item(matching: "Latte").map { $0.categoryID != coffee } == true, "Latte is under \(shop.path(of: shop.item(matching: "Latte")?.categoryID))")
        expect(r.answer?.text.contains("Not categories the app has, so those lines go under the transaction's category: Food › Coffee.") == true,
               r.answer?.text ?? r.refusal ?? "")
        // A catalogue item already under the archived category doesn't take its line there either.
        var lines = d
        let items = lines.lineItems(for: Receipt(store: "Bean There Cafe", date: Day(2026, 12, 9),
                                                 lines: [ReceiptLine(text: "FLAT WHITE", amount: 5.25, category: "Food › Coffee")], total: 5.25))
        expect(items.first?.itemID == flatWhite && items.first?.categoryID == nil, "the line is under \(lines.path(of: items.first?.categoryID))")
    }

    /// Prairie Ridge Engineering's 30 Nov statement with a line printed negative: Regular $4,000.00, Unpaid leave
    /// −$200.00, Federal Tax $600.00, CPP $200.00, EI $45.00, Group RRSP $160.00 and an Employer RRSP match of $160.00
    /// as on the demo's statements, net $2,795.00 ($4,000.00 − $200.00 − $1,005.00).
    func unpaidLeave(regular: Double = 4_000.0, leave: Double? = -200.0, rrsp: Double = 160.0,
                     payDate: String = "2026-11-30") -> [String: Any] {
        let earnings = [("Regular", "earning", regular)] + (leave.map { [("Unpaid leave", "earning", $0)] } ?? [])
        let all = earnings + [("Federal Tax", "incomeTax", 600.0), ("CPP", "cpp", 200.0), ("EI", "ei", 45.0), ("Group RRSP", "rrsp", rrsp),
                              ("Employer RRSP match", "benefit", rrsp)]
        let net = all.reduce(0.0) { $0 + ($1.1 == "earning" ? $1.2 : $1.1 == "benefit" ? 0 : -$1.2) }
        return payStatement(net: net, items: all, payDate: payDate)
    }

    /// The statement filed for 30 Nov, and the 15 Dec pay worked out after it.
    func payAround(_ d: AppData) -> (filed: PayStatement?, next: (pay: PayStatement, isStatement: Bool)?) {
        let p = d.jobs.first
        return (p?.statements.first { $0.payDate == Day(2026, 11, 30) },
                p.flatMap { d.allPays(of: $0, through: Day(2026, 12, 31)).first { $0.pay.payDate == Day(2026, 12, 15) } })
    }

    /// #225: a negative earning is kept as printed and counts as one-time pay. The statement is filed with $3,800.00
    /// gross and $2,795.00 net, its deposit's lines add up to the net and its salary lines to the gross, and the 15 Dec
    /// pay is still worked out from $4,000.00 of salary: the same gross and net as after a statement without the leave.
    func negativePayLineIsOneTimePay() {
        let d = Demo.make(today: today)
        var leave = d, plain = d
        let m = call(&leave, "add_pay_statement", unpaidLeave())
        _ = call(&plain, "add_pay_statement", unpaidLeave(leave: nil))
        let (s, next) = payAround(leave)
        expect(m.answer != nil, m.refusal ?? "")
        expect(s?.items.contains { $0.name == "Unpaid leave" && $0.kind == .earning && $0.amount == -20_000 } == true, "\(s?.items ?? [])")
        expect(s?.gross == 380_000 && s?.net == 279_500 && s?.regularGross == 400_000,
               "gross \(s?.gross ?? 0), net \(s?.net ?? 0), regular \(s?.regularGross ?? 0)")
        let lines = s.map(leave.payLines) ?? []
        let salary = leave.categoryID(role: .salary)
        expect(lines.reduce(0) { $0 + $1.amount } == 279_500, "the deposit's lines come to \(lines.reduce(0) { $0 + $1.amount })")
        expect(lines.filter { $0.categoryID == salary }.reduce(0) { $0 + $1.amount } == 380_000, "\(lines)")
        expect(leave.payroll?.gross(on: Day(2026, 12, 15)) == 400_000, "salary \(leave.payroll?.gross(on: Day(2026, 12, 15)) ?? 0)")
        let was = payAround(plain).next
        expect(next?.isStatement == false && next?.pay.gross == 400_000 && next?.pay.gross == was?.pay.gross && next?.pay.net == was?.pay.net,
               "15 Dec: \(next?.pay.gross ?? 0) gross, \(next?.pay.net ?? 0) net; without the leave \(was?.pay.gross ?? 0), \(was?.pay.net ?? 0)")
    }

    /// #225: the calculator works out the tax, CPP and EI on a statement with unpaid leave on its $3,800.00 gross:
    /// the same as on a statement of $3,800.00 regular pay, and less of each than on $4,000.00. On the 15 Jan pay, as
    /// the demo's CPP and EI reach their maximums before 30 Nov.
    func negativePayLineIsTaxedOnItsGross() {
        let d = Demo.make(today: today)
        var leave = d, reduced = d, full = d
        _ = call(&leave, "add_pay_statement", unpaidLeave(payDate: "2026-01-15"))
        _ = call(&reduced, "add_pay_statement", unpaidLeave(regular: 3_800.0, leave: nil, payDate: "2026-01-15"))
        _ = call(&full, "add_pay_statement", unpaidLeave(leave: nil, payDate: "2026-01-15"))
        func calculated(_ x: AppData) -> [Cents] {
            x.jobs.first?.statements.first { $0.payDate == Day(2026, 1, 15) }.map { x.calculatorCheck($0).map(\.calculator) } ?? []
        }
        let a = calculated(leave), b = calculated(reduced), c = calculated(full)
        expect(a.count == 4 && a == b, "tax, CPP, CPP2, EI with the leave \(a), on $3,800 \(b)")
        expect(a.count == 4 && c.count == 4 && a[0] < c[0] && a[1] < c[1] && a[3] < c[3], "with the leave \(a), on $4,000 \(c)")
    }

    /// #225: a job's only statement has unpaid leave, with Group RRSP and the employer's match at $152.00 each, 4% of
    /// its $3,800.00 gross. The rates learned are 4%, and the 15 Dec pay takes $160.00 of each, 4% of $4,000.00.
    func negativePayLineRRSPRatesFromItsGross() {
        var d = Demo.make(today: today)
        d.payroll?.statements = []
        let m = call(&d, "add_pay_statement", unpaidLeave(rrsp: 152.0))
        let p = d.payroll, next = payAround(d).next?.pay
        expect(m.answer != nil && p?.statements.count == 1, m.refusal ?? "")
        expect(p.map { abs($0.rrspRate - 0.04) < 1e-9 && abs($0.employerRRSPRate - 0.04) < 1e-9 } == true,
               "rates \(p?.rrspRate ?? 0), \(p?.employerRRSPRate ?? 0)")
        expect(next?.total(.rrsp) == 16_000 && next?.items.first(where: \.isEmployerRRSP)?.amount == 16_000,
               "15 Dec: RRSP \(next?.total(.rrsp) ?? 0), match \(next?.items.first(where: \.isEmployerRRSP)?.amount ?? 0)")
    }

    /// #225: a bonus can cancel the unpaid leave (Regular $4,000.00, Bonus $200.00, Unpaid leave −$200.00), but the
    /// statement still has one-time pay, so the RRSP rates come from the demo's earlier statement without any: the
    /// 15 Dec pay takes $160.00 of RRSP, 4% of $4,000.00, not $168.42.
    func cancellingOneTimePayKeepsRRSPRates() {
        var d = Demo.make(today: today)
        let items = [("Regular", "earning", 4_000.0), ("Bonus", "earning", 200.0), ("Unpaid leave", "earning", -200.0),
                     ("Federal Tax", "incomeTax", 600.0), ("CPP", "cpp", 200.0), ("EI", "ei", 45.0), ("Group RRSP", "rrsp", 160.0),
                     ("Employer RRSP match", "benefit", 160.0)]
        let m = call(&d, "add_pay_statement", payStatement(net: 2_995.0, items: items))
        let next = payAround(d).next?.pay
        expect(m.answer != nil && next?.gross == 400_000, m.refusal ?? "15 Dec gross \(next?.gross ?? 0)")
        expect(next?.total(.rrsp) == 16_000, "15 Dec RRSP \(next?.total(.rrsp) ?? 0)")
    }

    /// #225: a statement for a pay still ahead (15 Dec) with unpaid leave is in the forecast with its lines, and the
    /// gross read back from them for retirement and tax is $3,800.00; with what came off, it comes to the deposit.
    func negativePayLineCountsInProjectedGross() {
        var d = Demo.make(today: today)
        _ = call(&d, "add_pay_statement", unpaidLeave(payDate: "2026-12-15"))
        let rule = d.payroll?.ruleID
        let item = ProjectionEngine.project(d, today: today).items
            .first { $0.source == .rule(rule ?? UUID()) && !$0.comesWithPay && $0.nominal == Day(2026, 12, 15) }
        let lines = item?.lines ?? []
        let salary = d.categoryID(role: .salary)
        let gross = AppData.payGross(lines, salary: salary)
        let off = lines.filter { $0.amount < 0 && $0.categoryID != salary }.reduce(0) { $0 + $1.amount }
        expect(gross == 380_000, "gross \(gross) from \(lines.map(\.amount))")
        expect(gross + off == item?.amount && item?.amount == 279_500, "gross \(gross), off \(off), deposit \(item?.amount ?? 0)")
    }

    /// #225: unpaid leave can leave more taken off than paid: Regular $4,000.00, Unpaid leave −$3,900.00 and CPP
    /// $200.00 come to −$100.00. Money going out can't be split into the pay's lines, so it's refused, and nothing changes.
    func negativeNetPayIsRefused() {
        let d = Demo.make(today: today)
        var copy = d
        let items = [("Regular", "earning", 4_000.0), ("Unpaid leave", "earning", -3_900.0), ("CPP", "cpp", 200.0)]
        let m = call(&copy, "add_pay_statement", payStatement(net: -100.0, items: items))
        expect(m.refusal?.contains(Money.format(-10_000)) == true, m.answer?.text ?? m.refusal ?? "")
        expect(encoded(copy) == encoded(d), "refused, so nothing changed")
    }

    /// #225: the same pay date filed again, now with the unpaid leave, replaces the first copy and leaves the salary at
    /// $4,000.00.
    func negativePayLineRefiledKeepsSalary() {
        var d = Demo.make(today: today)
        _ = call(&d, "add_pay_statement", unpaidLeave(leave: nil))
        let m = call(&d, "add_pay_statement", unpaidLeave())
        let on = d.payroll?.statements.filter { $0.payDate == Day(2026, 11, 30) } ?? []
        expect(m.answer != nil && on.count == 1 && on.first?.gross == 380_000, "\(on.map(\.gross))")
        expect(d.payroll?.gross(on: Day(2026, 12, 15)) == 400_000, "salary \(d.payroll?.gross(on: Day(2026, 12, 15)) ?? 0)")
    }

    /// #225: a statement that only takes pay back (Unpaid leave −$200.00, net −$200.00) has no pay to file, so it's
    /// refused, saying what its earnings come to, and nothing changes.
    func correctionOnlyPayStatementIsRefused() {
        let d = Demo.make(today: today)
        var copy = d
        let m = call(&copy, "add_pay_statement", payStatement(net: -200.0, items: [("Unpaid leave", "earning", -200.0)]))
        expect(m.refusal?.contains(Money.format(-20_000)) == true, m.answer?.text ?? m.refusal ?? "")
        expect(encoded(copy) == encoded(d), "refused, so nothing changed")
    }

    /// #227: a date that doesn't exist is refused by the tools that file a document, as the others refuse it, and
    /// nothing changes: a Telus bill dated 2026-11-31 or 2026-13-26, a pay statement for 2026-11-31, a receipt dated
    /// 2026-12-00, a new biller's first bill dated 2026-02-29 or a line ending 2026-04-31, and removing a receipt
    /// dated 2026-12-32.
    func impossibleDatesAreRefused() {
        let d = withSwitches(household(), reading: false, acting: true)
        let telus: ([String: Any]) -> [String: Any] = { extra in
            ["biller": "Telus", "date": "2026-11-26", "total": 243.5,
             "lines": [["name": "Internet 1 Gbps", "amount": 85.0], ["name": "Mobile, 2 lines", "amount": 115.0],
                       ["name": "Phone payment", "amount": 33.5], ["name": "GST", "amount": 10.0]]].merging(extra) { $1 }
        }
        let biller: (String, String?) -> [String: Any] = { date, ends in
            var line: [String: Any] = ["name": "Service", "charged": "fixed"]
            if let ends { line["ends"] = ends }
            return ["name": "Bow River Water", "account": "Everyday Chequing", "paymentDay": 20, "lines": [line],
                    "firstBill": ["date": date, "lines": [["name": "Service", "amount": 40.0]], "total": 40.0]]
        }
        let cases: [(String, [String: Any], String)] = [
            ("add_bill", telus(["date": "2026-11-31"]), "`date` should be a date like 2026-12-15."),
            ("add_bill", telus(["date": "2026-13-26"]), "`date` should be a date like 2026-12-15."),
            ("add_bill", telus(["from": "2026-10-32"]), "`from` should be a date like 2026-12-15."),
            ("add_pay_statement", payStatement(net: 3_155.0, items: [("Regular", "earning", 4_000.0), ("Federal Tax", "incomeTax", 600.0),
                                                                     ("CPP", "cpp", 200.0), ("EI", "ei", 45.0)], payDate: "2026-11-31"),
             "`payDate` should be a date like 2026-12-15."),
            ("add_receipt", ["store": "Corner Bakery", "date": "2026-12-00", "total": 6.25,
                             "lines": [["text": "SOURDOUGH", "name": "Sourdough loaf", "amount": 6.25]]], "`date` should be a date like 2026-12-15."),
            ("set_up_biller", biller("2026-02-29", nil), "`firstBill.date` should be a date like 2026-12-15."),
            ("set_up_biller", biller("2026-02-20", "2026-04-31"), "“Service”: `ends` should be a date like 2026-12-15."),
            ("remove_receipt", ["store": "Corner Bakery", "date": "2026-12-32", "total": 6.25], "`date` should be a date like 2026-12-15."),
        ]
        let before = encoded(d)
        for (tool, args, says) in cases {
            var copy = d
            let m = call(&copy, tool, args)
            expect(m.refusal?.hasPrefix(says) == true, "\(tool): \(m.answer?.text ?? m.refusal ?? "")")
            expect(encoded(copy) == before, "\(tool) refused, so nothing changed")
        }
        // The same calls with real dates go through.
        var ok = d
        expect(call(&ok, "set_up_biller", biller("2026-02-28", "2026-04-30")).answer != nil, "a real date goes through")
    }

    /// #226: an amount past a billion dollars is refused, as one that isn't a number is, instead of stopping the app
    /// where its cents don't fit in an `Int` ($92 quadrillion). A billion itself goes through.
    func hugeAmountsAreRefused() {
        let d = withSwitches(household(), reading: false, acting: true)
        let before = encoded(d)
        for big in [1e17, 1e300, -1e17, 1_000_000_000.01] {
            let cases: [(String, [String: Any])] = [
                ("add_account", ["name": "Big", "kind": "savings", "balance": big]),
                ("add_receipt", ["store": "X", "date": "2026-12-09", "total": big, "lines": [["text": "A", "amount": big]]]),
                ("add_receipt", ["store": "X", "date": "2026-12-09", "total": 1.0, "lines": [["text": "A", "amount": big], ["text": "B", "amount": -big + 1]]]),
                ("add_bill", ["biller": "Telus", "date": "2026-11-26", "total": big, "lines": [["name": "Internet 1 Gbps", "amount": big]]]),
                ("remove_receipt", ["store": "Corner Bakery", "date": "2026-12-09", "total": big]),
                ("set_balance", ["account": "TFSA", "balance": big]),
                ("add_pay_statement", payStatement(net: big, items: [("Regular", "earning", big)])),
                ("add_pay_statement", ["employer": "Prairie Ridge Engineering", "payDate": "2026-11-30", "net": 1.0,
                                       "items": [["name": "Regular", "kind": "earning", "amount": 1.0, "yearToDate": big]]]),
                ("set_up_biller", ["name": "Bow River Water", "account": "Everyday Chequing", "paymentDay": big, "lines": [["name": "Service", "charged": "fixed"]],
                                   "firstBill": ["date": "2026-11-20", "lines": [["name": "Service", "amount": 40.0]], "total": 40.0]]),
            ]
            for (tool, args) in cases {
                var copy = d
                let m = call(&copy, tool, args)
                expect(m.refusal != nil, "\(tool) with \(big): \(m.answer?.text ?? "")")
                expect(encoded(copy) == before, "\(tool) refused, so nothing changed")
            }
        }
        // A pay item with no amount is refused, not taken as zero.
        for missing in [["name": "CPP", "kind": "cpp", "amount": NSNull()], ["name": "CPP", "kind": "cpp"]] as [[String: Any]] {
            var copy = d
            let m = call(&copy, "add_pay_statement", ["employer": "Prairie Ridge Engineering", "payDate": "2026-11-30", "net": 1_000.0,
                                                      "items": [["name": "Regular", "kind": "earning", "amount": 1_000.0], missing]])
            expect(m.refusal != nil && encoded(copy) == before, "a CPP line with no amount: \(m.answer?.text ?? "")")
        }
        // An optional amount that can't be read is refused, not taken as one that wasn't given.
        var withPay = withSwitches(Demo.make(today: today), reading: false, acting: true)
        _ = call(&withPay, "set_tax_details", ["extraRRSP": 100.0])
        for (tool, args) in [("categorize_transaction", ["payee": "Indigo", "date": "2026-12-06", "category": "Food › Takeout", "amount": 1e17]),
                             ("set_tax_details", ["otherIncome": 1e17, "extraRRSP": 200.0])] as [(String, [String: Any])] {
            var copy = withPay
            let m = call(&copy, tool, args)
            expect(m.refusal != nil && encoded(copy) == encoded(withPay), "\(tool): \(m.answer?.text ?? "")")
        }
        var billion = d
        let m = call(&billion, "add_account", ["name": "Big", "kind": "savings", "balance": 1e9])
        expect(m.answer != nil && billion.accounts.first { $0.name == "Big" }?.balance == 100_000_000_000, m.answer?.text ?? m.refusal ?? "")
        // A receipt or bill file dropped on the app goes through the same readers.
        let file = Data(#"{"format": "\#(Receipt.formatName)", "version": 1, "store": "X", "date": "2026-12-09", "total": 1e17, "lines": [{"text": "A", "amount": 1e17}]}"#.utf8)
        expect((try? Receipts.read(file)) == nil, "a receipt file with 1e17 is refused")
        let bill = Data(#"{"format": "\#(BillFile.formatName)", "version": 1, "biller": "X", "date": "2026-12-09", "total": 1e17, "lines": [{"name": "A", "amount": 1e17}]}"#.utf8)
        expect((try? BillFiles.read(bill)) == nil, "a bill file with 1e17 is refused")
    }
}

extension AssistantToolChecks: CheckList {
    static var checks: [Check] {
        [
            ("everyToolHonoursItsSwitch", { AssistantToolChecks().everyToolHonoursItsSwitch() }),
            ("readOnlyToolsChangeNothing", { AssistantToolChecks().readOnlyToolsChangeNothing() }),
            ("noBalanceWithReadingOff", { AssistantToolChecks().noBalanceWithReadingOff() }),
            ("refusalsChangeNothing", { AssistantToolChecks().refusalsChangeNothing() }),
            ("sameCallTwiceIsSafe", { AssistantToolChecks().sameCallTwiceIsSafe() }),
            ("undoTakesBackARunOfChanges", { AssistantToolChecks().undoTakesBackARunOfChanges() }),
            ("amountsAreDollarsToTheCent", { AssistantToolChecks().amountsAreDollarsToTheCent() }),
            ("addBillHoldsBackThePaymentWithReadingOff", { AssistantToolChecks().addBillHoldsBackThePaymentWithReadingOff() }),
            ("payrollRRSPIsMarkedWithThePay", { AssistantToolChecks().payrollRRSPIsMarkedWithThePay() }),
            ("archivedCategoriesAreNotFound", { AssistantToolChecks().archivedCategoriesAreNotFound() }),
            ("negativePayLineIsOneTimePay", { AssistantToolChecks().negativePayLineIsOneTimePay() }),
            ("negativePayLineIsTaxedOnItsGross", { AssistantToolChecks().negativePayLineIsTaxedOnItsGross() }),
            ("negativePayLineRefiledKeepsSalary", { AssistantToolChecks().negativePayLineRefiledKeepsSalary() }),
            ("negativePayLineRRSPRatesFromItsGross", { AssistantToolChecks().negativePayLineRRSPRatesFromItsGross() }),
            ("cancellingOneTimePayKeepsRRSPRates", { AssistantToolChecks().cancellingOneTimePayKeepsRRSPRates() }),
            ("negativePayLineCountsInProjectedGross", { AssistantToolChecks().negativePayLineCountsInProjectedGross() }),
            ("negativeNetPayIsRefused", { AssistantToolChecks().negativeNetPayIsRefused() }),
            ("correctionOnlyPayStatementIsRefused", { AssistantToolChecks().correctionOnlyPayStatementIsRefused() }),
            ("impossibleDatesAreRefused", { AssistantToolChecks().impossibleDatesAreRefused() }),
            ("hugeAmountsAreRefused", { AssistantToolChecks().hugeAmountsAreRefused() }),
        ]
    }
}
