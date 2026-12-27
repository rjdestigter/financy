import Foundation
import FinanceCore

/// The chores an assistant can do: mark as paid, skip, file under a category, set a balance. Each does what the app's own
/// button does, and nothing when what's meant isn't clear.
struct ActChecks {
    let today = Day(2026, 12, 5)

    func run(_ d: inout AppData, _ tool: String, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool(tool, args, today: today, documents: nil)
    }
    /// The refusal's message, or nil if it went through. Nothing may change when it's refused.
    func refused(_ d: AppData, _ tool: String, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try copy.runAssistantTool(tool, args, today: today, documents: nil); return nil } catch {
            expect(copy.transactions.count == d.transactions.count && copy.rules == d.rules && copy.accounts == d.accounts, "\(tool) refused but changed something")
            return error.localizedDescription
        }
    }
    func project(_ d: AppData) -> Projection { ProjectionEngine.project(d, today: today) }

    /// Demo data with "Let assistants make changes you ask for" turned on. Reading stays off.
    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        return d
    }

    /// Off until it's turned on: each of the four is refused with where the switch is, and nothing changes. Reading
    /// being on doesn't allow them, and adding a receipt doesn't need it.
    func offByDefault() throws {
        var d = Demo.make(today: today)
        expect(d.settings.claudeActs == nil, "off in new data")
        d.settings.claudeReads = true
        let p = project(d)
        guard let it = p.items.first(where: { if case .rule = $0.source { return !$0.isLate }; return false }),
              let t = d.transactions.last(where: { !$0.isSplit && !$0.isTransfer }), let a = d.accounts.first(where: { $0.kind == .investment }),
              let cat = d.categories.first(where: { !$0.isArchived && !$0.isIncome }) else { return expect(false, "demo data") }
        let calls: [(String, [String: Any])] = [
            ("mark_paid", ["id": it.id]), ("skip_occurrence", ["id": it.id]),
            ("categorize_transaction", ["id": t.id.uuidString, "category": d.path(of: cat.id)]),
            ("set_balance", ["account": a.name, "balance": 1]),
            ("add_scheduled_item", ["name": "Savings top-up", "kind": "transfer", "amount": 750.0, "account": "Everyday Chequing",
                                    "toAccount": "High-Interest Savings", "frequency": "twiceMonthly", "startDate": "2027-03-01",
                                    "secondDay": 15, "shift": "before", "calendar": "payroll"]),
            ("set_budget_plan", ["category": d.path(of: cat.id), "amount": 10]),
            ("cover_overspending", ["category": d.path(of: cat.id), "from": "nextMonth"]),
            ("edit_scheduled_item", ["name": it.name, "amount": 10]),
            ("record_raise", ["from": "2027-04-01", "gross": 4_100]),
            ("record_transaction", ["amount": 180.0, "account": "Everyday Chequing", "payee": "Plumber"]),
            ("close_budget_month", ["to": "nextMonth"]),
            ("update_mortgage", ["termName": "6-year fixed"]),
            ("edit_transaction", ["id": t.id.uuidString, "newPayee": "Plumber"]),
            ("add_payee_rule", ["contains": ["northside market"], "category": d.path(of: cat.id)]),
            ("manage_category", ["action": "add", "category": "Pets"]),
            ("update_transaction", ["id": t.id.uuidString, "description": "Plumber"]),
            ("delete_transaction", ["id": t.id.uuidString]),
            ("rename_item", ["item": d.catalog[0].name, "newName": "Renamed"]),
            ("merge_items", ["item": d.catalog[0].name, "into": d.catalog[1].name]),
            ("delete_item", ["item": d.catalog[0].name, "reassignTo": d.catalog[1].name]),
            ("add_written_as", ["item": d.catalog[0].name, "text": "MADE UP TEXT"]),
            ("remove_written_as", ["item": d.catalog[0].name, "text": "MADE UP TEXT"])]
        expect(Set(calls.map(\.0)) == AssistantTools.actions, "every action is covered")
        let before = try JSONEncoder().encode(d.transactions.map(\.id))
        for (tool, args) in calls {
            for off: Bool? in [nil, false] {
                d.settings.claudeActs = off
                let m = refused(d, tool, args) ?? ""
                expect(m.contains("turned off") && m.contains("nothing was changed") && m.contains(AssistantTools.actingSwitch) && m.contains("Settings → AI assistants") && !m.contains("Claude"), "\(tool): \(m)")
                expect(!m.contains("$") && !m.contains(it.name) && !m.contains(a.name), "the refusal says nothing about the data: \(m)")
            }
        }
        d.settings.claudeActs = nil
        expect(try JSONEncoder().encode(d.transactions.map(\.id)) == before && d.rule({ if case .rule(let r) = it.source { return r }; return nil }())?.skipped == nil)
        // Reading still works, and so does what never needed a switch.
        expect((try? run(&d, "get_balances", [:])) != nil && (try? run(&d, "list_receipts", [:])) != nil)
        // Once it's on, the same call goes through.
        d.settings.claudeActs = true
        expect((try? run(&d, "set_balance", ["account": a.name, "balance": 1]))?.banner != nil)
    }

    /// Marking by name records the next occurrence as the app would, with reading off; an id from get_calendar
    /// picks one exactly, and the amount and date can differ.
    func markPaid() throws {
        var d = allowed()
        expect(d.settings.claudeReads == nil && d.settings.claudeActs == true, "works with reading off")
        let p = project(d)
        // A plain bill: a recurring item paid from one account, not overdue, with a name of its own.
        let bills = p.items.filter { it in
            guard case .rule = it.source, it.amount < 0, it.toAccountID == nil, !it.isLate else { return false }
            return p.items.filter { $0.name.lowercased().contains(it.name.lowercased()) }.allSatisfy { $0.name == it.name }
        }
        guard let it = bills.first, case .rule(let rule) = it.source else { return expect(false, "the demo has a bill coming") }
        let count = d.transactions.count
        let r = try run(&d, "mark_paid", ["name": it.name.uppercased()])
        expect(d.transactions.count == count + 1, "one transaction")
        let t = d.transactions.last!
        expect(t.amount == it.amount && t.accountID == it.accountID && t.date == today && t.ruleID == rule && t.fulfills == it.nominal, "as scheduled, dated today")
        expect(r.text.contains("Marked \(it.name) as paid") && r.banner(by: "Claude")?.hasPrefix("Claude marked \(it.name) as paid") == true, r.text)
        let after = project(d)
        expect(!after.items.contains { $0.id == it.id }, "off the forecast")
        expect(after.balance(it.accountID, on: today) == (p.balance(it.accountID, on: today) ?? 0) + it.amount, "counts in today's balance")
        // The next call by name takes the occurrence after it.
        if let next = after.items.filter({ $0.name == it.name }).min(by: { $0.date < $1.date }) {
            expect(next.nominal > it.nominal, "the next one is later")
        }

        // By id, with what was really paid and when.
        d.settings.claudeReads = true
        let week = try run(&d, "get_calendar", ["from": today.description, "through": today.adding(days: 40).description])
        let moves = ((try? JSONSerialization.jsonObject(with: Data(week.text.utf8)) as? [String: Any])?["movements"] as? [[String: Any]]) ?? []
        expect(moves.allSatisfy { ($0["id"] as? String)?.isEmpty == false }, "every movement has an id")
        guard let other = after.items.first(where: { o in
            guard case .rule = o.source, o.amount < 0, o.toAccountID == nil, o.name != it.name else { return false }
            return moves.contains { $0["id"] as? String == o.id }
        }) else { return expect(false, "another bill in the next 40 days") }
        let paid = abs(other.amount) + 123
        let r2 = try run(&d, "mark_paid", ["id": other.id, "amount": Double(paid) / 100, "date": today.adding(days: -1).description])
        let t2 = d.transactions.last!
        expect(t2.amount == -paid && t2.date == today.adding(days: -1) && t2.fulfills == other.nominal && !t2.isSplit, "the amount and date given")
        expect(r2.text.contains("The expected amount was \(Money.format(abs(other.amount)))"), r2.text)

        // Refused, with nothing changed.
        expect(refused(d, "mark_paid", ["id": other.id])?.contains("Nothing expected has that id") == true, "the same one twice")
        expect(refused(d, "mark_paid", ["id": t2.id.uuidString])?.contains("already recorded") == true)
        expect(refused(d, "mark_paid", ["name": "No such thing"])?.contains("Nothing expected is called") == true)
        expect(refused(d, "mark_paid", [:])?.contains("needs an `id`") == true)
        expect(refused(d, "mark_paid", ["name": it.name, "date": today.adding(days: 1).description])?.contains("after today") == true)
        expect(refused(d, "mark_paid", ["name": it.name, "amount": 0]) != nil && refused(d, "mark_paid", ["name": it.name, "due": "2026-12-99"]) != nil)
        expect(refused(d, "mark_paid", ["name": it.name, "due": "2026-12-06"])?.contains("isn't expected on") == true || it.date == Day(2026, 12, 6))
        if let interest = after.items.first(where: { if case .interest = $0.source { return true }; return false }) {
            expect(refused(d, "mark_paid", ["id": interest.id])?.contains("interest or growth") == true)
            expect(Manual.entry(for: interest, in: d, today: today) == nil)
        }
        // Two card payments share "payment": the name has to say which.
        let cards = Set(after.items.filter { if case .cardPayment = $0.source { return true }; return false }.map(\.name))
        if cards.count > 1 { expect(refused(d, "mark_paid", ["name": "payment"])?.contains("More than one item matches") == true) }
    }

    /// The side a transfer arrives on, as a list for that account shows it, marks the transfer itself. Only a scheduled
    /// item that isn't late can be skipped.
    func shownSideMarksTheTransfer() {
        let d = Demo.make(today: today), p = project(d)
        var arriving = 0
        for a in d.accounts {
            for shown in p.items(for: a.id) {
                let moved = p.items.first { $0.id == (shown.sideOf ?? shown.id) }
                let own = moved.flatMap { Manual.entry(for: $0, in: d, today: today) }, marked = Manual.entry(forShown: shown.id, in: p, data: d)?.entry
                expect((own == nil) == (marked == nil), "\(shown.id) marks differently")
                if let x = own, let y = marked {
                    if shown.sideOf != nil { arriving += 1 }
                    expect(x.amount == y.amount && x.accountID == y.accountID && x.toAccountID == y.toAccountID && x.date == y.date
                           && x.fulfils == y.fulfils && x.kind == y.kind, "\(shown.id) marks \(y), not \(x)")
                }
            }
        }
        expect(arriving > 0, "the demo has no transfer arriving in an account to check")
        for it in p.items {
            let isScheduled = if case .rule = it.source { true } else { false }
            expect(Manual.canSkip(it) == (isScheduled && !it.isLate), "\(it.name) on \(it.date)")
        }
    }

    /// A transfer marked as done adds both sides.
    func markTransfer() throws {
        var d = allowed()
        let p = project(d)
        guard let it = p.items.first(where: { $0.toAccountID != nil && Manual.canConfirm($0) }) else { return expect(false, "the demo has a transfer coming") }
        let count = d.transactions.count
        let r = try run(&d, "mark_paid", ["id": it.id])
        let added = d.transactions.suffix(d.transactions.count - count)
        expect(added.count == 2 && added.allSatisfy(\.isTransfer) && added.map(\.amount).reduce(0, +) == 0, "both sides")
        expect(Set(added.map(\.accountID)) == [it.accountID, it.toAccountID!], r.text)
        expect(r.text.contains(" to \(d.account(it.toAccountID)!.name)"), r.text)
    }

    /// What's recorded for a loan payment, a bill and a receipt that was waiting: each keeps what it's filed under.
    func markPaidFiling() throws {
        let d = allowed()
        // A loan payment is a transfer with a category: the side the money leaves keeps it.
        guard let pay = project(d).items.first(where: { d.account($0.toAccountID)?.kind == .loan }), let cat = pay.categoryID else {
            return expect(false, "the demo has a loan payment with a category")
        }
        for args: [String: Any] in [["id": pay.id], ["id": pay.id, "amount": Double(abs(pay.amount) + 1_000) / 100, "date": today.adding(days: -1).description]] {
            var loan = d
            _ = try run(&loan, "mark_paid", args)
            let sides = loan.transactions.suffix(2)
            expect(sides.first { $0.accountID == pay.accountID }?.categoryID == cat, "the loan payment keeps its category")
            expect(sides.contains { $0.accountID == pay.toAccountID && $0.categoryID == nil }, "the loan's side has none")
        }

        // A bill keeps its lines when it was paid in full; another amount doesn't add up to them.
        guard let bill = project(d).items.first(where: { Manual.canConfirm($0) && !($0.lines ?? []).isEmpty && $0.amount < 0 }), let lines = bill.lines else {
            return expect(false, "the demo has a bill with lines")
        }
        var full = d
        _ = try run(&full, "mark_paid", ["id": bill.id, "amount": Double(abs(bill.amount)) / 100])
        // Estimated lines get new ids with each forecast, so the rest of each is compared.
        func said(_ ls: [LineItem]?) -> [String] { (ls ?? []).map { "\($0.name)|\($0.amount)|\($0.categoryID?.uuidString ?? "")|\($0.billLineID?.uuidString ?? "")" } }
        expect(said(full.transactions.last?.lines) == said(lines) && full.transactions.last?.categoryID == bill.categoryID,
               "the bill's lines and category")
        var other = d
        _ = try run(&other, "mark_paid", ["id": bill.id, "amount": Double(abs(bill.amount) + 1) / 100])
        expect(other.transactions.last?.lines == nil, "recorded whole")

        // A receipt waiting for the payment is matched to it, and gives it its lines.
        var shop = d
        guard let plain = project(shop).items.first(where: { it in
            guard case .rule = it.source, it.amount < -1_000, it.toAccountID == nil, (it.lines ?? []).isEmpty, !it.isLate else { return false }
            return !shop.transactions.contains { $0.amount == it.amount && $0.date >= today.adding(days: -7) }
        }) else { return expect(false, "the demo has a payment with no lines") }
        let total = Double(abs(plain.amount)) / 100
        let receipt = Receipt(store: plain.name, date: today, lines: [ReceiptLine(text: "MADE UP ITEM", name: "Made-up item", quantity: 1, amount: total)], total: total)
        expect(shop.addReceipt(receipt, fileName: "made-up.json") == .waiting && shop.waitingReceipts.count == 1, "nothing to match it to yet")
        _ = try run(&shop, "mark_paid", ["id": plain.id])
        expect(shop.waitingReceipts.isEmpty && shop.receipts?.last?.transactionID == shop.transactions.last?.id, "matched to the payment")
        expect(shop.transactions.last?.lines?.map(\.name) == ["Made-up item"], "split into the receipt's lines")
    }

    /// Skipping takes one occurrence off the forecast and leaves the rest; restoring puts it back.
    func skip() throws {
        var d = allowed()
        let p = project(d)
        guard let it = p.items.first(where: { if case .rule = $0.source { return !$0.isLate && $0.amount < 0 }; return false }),
              case .rule(let rule) = it.source else { return expect(false, "something to skip") }
        let later = p.items.filter { $0.name == it.name }.count
        let r = try run(&d, "skip_occurrence", ["id": it.id])
        expect(d.rule(rule)?.skipped == [it.nominal] && r.banner != nil && r.text.hasPrefix("Skipped \(it.name)"), r.text)
        let after = project(d)
        expect(!after.items.contains { $0.id == it.id } && after.skipped.contains { $0.id == it.id }, "off the forecast, kept as skipped")
        expect(after.items.filter { $0.name == it.name }.count == later - 1, "the rest of its schedule stays")
        expect(d.transactions.count == Demo.make(today: today).transactions.count, "nothing recorded")
        expect(refused(d, "mark_paid", ["id": it.id])?.contains("is skipped") == true, "a skipped one isn't marked paid")
        // get_calendar's id for a skipped one puts it back.
        let back = try run(&d, "skip_occurrence", ["id": "skip|" + it.id, "restore": true])
        expect(d.rule(rule)?.skipped == nil && back.text.hasPrefix("Put back \(it.name)"), back.text)
        expect(project(d).items.contains { $0.id == it.id })
        expect(refused(d, "skip_occurrence", ["name": it.name, "restore": true])?.contains("Nothing skipped") == true)

        // Not for what the app works out itself, or what's overdue.
        if let card = p.items.first(where: { if case .cardPayment = $0.source { return true }; return false }) {
            expect(refused(d, "skip_occurrence", ["id": card.id])?.contains("Only scheduled items") == true)
        }
        var late = d
        if let i = late.rules.firstIndex(where: { $0.id == rule }) {
            // Its last occurrence went unpaid: move the clock on past it.
            let then = it.date.adding(days: 3)
            late.rules[i].autoRecordFrom = nil
            let lp = ProjectionEngine.project(late, today: then)
            if let overdue = lp.items.first(where: { $0.id == it.id && $0.isLate }) {
                var copy = late
                let m = (try? copy.runAssistantTool("skip_occurrence", ["id": overdue.id], today: then, documents: nil))
                expect(m == nil, "an overdue one isn't skipped")
            }
        }
    }

    /// Filing changes one transaction's category, found by id or by payee, date and amount.
    func categorize() throws {
        var d = allowed()
        let plain = d.transactions.filter { !$0.isSplit && !$0.isTransfer && $0.amount < 0 && $0.categoryID != nil }
        guard let t = plain.last, let other = d.categories.first(where: { !$0.isArchived && !$0.isIncome && $0.id != t.categoryID && d.children(of: $0.id).isEmpty }) else {
            return expect(false, "a plain transaction")
        }
        let path = d.path(of: other.id)
        let r = try run(&d, "categorize_transaction", ["id": t.id.uuidString, "category": path])
        let now = d.transactions.first { $0.id == t.id }!
        expect(now.categoryID == other.id && !now.needsReview && now.amount == t.amount && now.payee == t.payee, "only the category")
        expect(r.text.contains("under \(path)") && r.text.contains("It was under") && r.banner?.contains(other.name) == true, r.text)
        expect(d.transactions.count == Demo.make(today: today).transactions.count)
        let again = try run(&d, "categorize_transaction", ["id": t.id.uuidString, "category": path])
        expect(again.banner == nil && again.text.contains("already under"), "the same again changes nothing")

        // By what it says: one that's alone on its day under that payee.
        let alone = plain.first { x in x.id != t.id && plain.filter { $0.date == x.date && $0.payee.lowercased().contains(x.payee.lowercased()) }.count == 1
            && d.transactions.filter { $0.date == x.date && $0.payee.lowercased().contains(x.payee.lowercased()) }.count == 1 }
        if let x = alone {
            _ = try run(&d, "categorize_transaction", ["payee": x.payee.lowercased(), "date": x.date.description, "category": path])
            expect(d.transactions.first { $0.id == x.id }?.categoryID == other.id, "found by payee and date")
            expect(refused(d, "categorize_transaction", ["payee": x.payee, "date": x.date.description, "amount": 0.01, "category": path])?.contains("No transaction") == true)
        } else { expect(false, "a transaction alone on its day") }

        // Two on a day: refused without saying what they are, until the amount tells them apart.
        var two = d
        let a = Transaction(accountID: t.accountID, date: today, payee: "CORNER STORE 1", amount: -500)
        let b = Transaction(accountID: t.accountID, date: today, payee: "CORNER STORE 2", amount: -725)
        two.transactions += [a, b]
        let m = refused(two, "categorize_transaction", ["payee": "corner store", "date": today.description, "category": path]) ?? ""
        expect(m.hasPrefix("2 transactions") && !m.contains("5.00") && !m.contains("CORNER"), m)
        _ = try run(&two, "categorize_transaction", ["payee": "corner store", "date": today.description, "amount": 7.25, "category": path])
        expect(two.transactions.first { $0.id == b.id }?.categoryID == other.id && two.transactions.first { $0.id == a.id }?.categoryID == nil)

        // Left alone: split, a move between accounts, a category that isn't there.
        if let split = d.transactions.first(where: \.isSplit) {
            expect(refused(d, "categorize_transaction", ["id": split.id.uuidString, "category": path])?.contains("split into") == true)
        } else { expect(false, "the demo has a split transaction") }
        if let move = d.transactions.first(where: { $0.isTransfer && !$0.isSplit }) {
            expect(refused(d, "categorize_transaction", ["id": move.id.uuidString, "category": path])?.contains("between the user's own accounts") == true)
        }
        expect(refused(d, "categorize_transaction", ["id": t.id.uuidString, "category": "Nonsense"])?.contains("isn't a category") == true)
        expect(refused(d, "categorize_transaction", ["category": path])?.contains("needs an `id`") == true)
        expect(refused(d, "categorize_transaction", ["id": "not-an-id", "category": path]) != nil)
    }

    /// A balance is set the way Update balance does; a debt is given as what's owed.
    func setBalance() throws {
        var d = allowed()
        guard let inv = d.accounts.first(where: { $0.kind == .investment }), let card = d.accounts.first(where: { $0.kind == .creditCard }) else {
            return expect(false, "accounts")
        }
        let r = try run(&d, "set_balance", ["account": inv.name.lowercased(), "balance": 30_000.5])
        expect(d.account(inv.id)?.balance == 3_000_050 && d.account(inv.id)?.balanceDate == today, "the value, as of today")
        expect(project(d).balance(inv.id, on: today) == 3_000_050)
        expect(r.text.contains("\(inv.name) now shows $30,000.50") && !r.text.contains("It showed"), "what it was isn't said with reading off: \(r.text)")
        expect(r.banner(by: nil) == "An assistant set \(inv.name) to $30,000.50.")
        let same = try run(&d, "set_balance", ["account": inv.name, "balance": 30_000.5])
        expect(same.banner == nil && same.text.contains("Nothing changed"))

        d.settings.claudeReads = true
        let owed = try run(&d, "set_balance", ["account": card.name, "balance": 250])
        expect(project(d).balance(card.id, on: today) == -25_000, "a debt is what's owed")
        expect(owed.text.contains("$250.00 owed") && owed.text.contains("It showed"), owed.text)
        if let m = d.mortgage, let acct = d.account(m.accountID) {
            _ = try run(&d, "set_balance", ["account": acct.name, "balance": 300_000])
            expect(d.mortgage?.balance == 30_000_000 && d.mortgage?.balanceDate == today, "the mortgage follows")
        }
        expect(refused(d, "set_balance", ["account": "Nowhere", "balance": 1])?.contains(inv.name) == true, "says which accounts there are")
        expect(refused(d, "set_balance", ["account": inv.name])?.contains("needs the `balance`") == true)
        expect(refused(d, "set_balance", ["balance": 5]) != nil)
    }

    /// The tools are listed and aren't read-only; what they're built on agrees with the app's own buttons.
    func listed() {
        let names = Set(AssistantTools.list.compactMap { $0["name"] as? String })
        expect(AssistantTools.actions.isSubset(of: names) && AssistantTools.actions.isDisjoint(with: AssistantTools.readOnly))
        expect(names.count == AssistantTools.list.count, "no tool is listed twice")
        let d = allowed()
        for it in project(d).items.prefix(200) {
            let e = Manual.entry(for: it, in: d, today: today)
            expect((e != nil) == Manual.canConfirm(it), it.name)
            if let e { expect(e.amount == abs(it.amount) && e.accountID == it.accountID && (e.kind == .transfer) == (it.toAccountID != nil), it.name) }
        }
    }
}

extension ActChecks: CheckList {
    static var checks: [Check] {
        [
            ("offByDefault", { try ActChecks().offByDefault() }),
            ("markPaid", { try ActChecks().markPaid() }),
            ("markPaidFiling", { try ActChecks().markPaidFiling() }),
            ("markTransfer", { try ActChecks().markTransfer() }),
            ("shownSideMarksTheTransfer", { ActChecks().shownSideMarksTheTransfer() }),
            ("skip", { try ActChecks().skip() }),
            ("categorize", { try ActChecks().categorize() }),
            ("setBalance", { try ActChecks().setBalance() }),
            ("listed", { ActChecks().listed() }),
        ]
    }
}
