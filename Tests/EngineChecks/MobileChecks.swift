import Foundation
import FinanceCore
import FinanceMobile

/// The phone bridge (FinanceMobile): every call round-tripped on the demo household, through the same JSON the
/// phone app sends, and the shape of each answer pinned so the Kotlin side has a stable contract.
struct MobileChecks {
    let today = Day(2026, 12, 7)
    var todayText: String { today.description }
    /// One demo household (each `Demo.make` has its own ids), as its data file's bytes.
    let bytes: Data
    /// The demo as read back from those bytes, and as a session holds it: brought up to date, as opening any file does.
    let file: AppData, opened: AppData

    init() {
        bytes = try! DataFile.encode(Demo.make(today: today))
        file = try! DataFile.decode(bytes)
        var d = file
        _ = d.bringUpToDate(today: today)
        opened = d
    }

    // MARK: Helpers

    func json(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
    }

    /// The result of a call that should work, or an empty object (and a failure).
    func ok(_ text: String, _ what: String, line: UInt = #line) -> [String: Any] {
        let a = json(text)
        expect(a["ok"] as? Bool == true, "\(what) failed: \(text)", line: line)
        return a["result"] as? [String: Any] ?? [:]
    }

    /// The error code of a call that should be refused.
    func refused(_ text: String) -> String? {
        let a = json(text)
        guard a["ok"] as? Bool == false, let e = a["error"] as? [String: Any], (e["message"] as? String)?.isEmpty == false
        else { return nil }
        return e["code"] as? String
    }

    /// A session on this demo household.
    func demoSession() -> Int {
        ok(MobileBridge.open(bytes, today: todayText), "open")["session"] as? Int ?? -1
    }

    func call(_ s: Int, _ request: [String: Any]) -> String {
        let raw = (try? JSONSerialization.data(withJSONObject: request)) ?? Data()
        return MobileBridge.call(s, String(decoding: raw, as: UTF8.self))
    }

    func items(_ s: Int, days: Int = 31) -> [[String: Any]] {
        ok(call(s, ["call": "upcoming", "days": days]), "upcoming")["items"] as? [[String: Any]] ?? []
    }

    /// The session's data, as the bytes it would save.
    func saved(_ s: Int) -> AppData? {
        MobileBridge.bytesToSave(s).flatMap { try? DataFile.decode($0) }
    }

    var chequing: UUID { opened.accounts.first { $0.kind == .chequing }!.id }

    /// The next payment out of chequing that can be marked, skipped and isn't overdue.
    func nextBill(_ s: Int) -> [String: Any]? {
        items(s).first {
            $0["canMark"] as? Bool == true && $0["canSkip"] as? Bool == true && $0["accountID"] as? String == chequing.uuidString
                && ($0["amount"] as? Int ?? 0) < 0 && $0["toAccountID"] == nil
        }
    }

    // MARK: Checks

    func version() {
        let r = ok(MobileBridge.version(), "version")
        expect(r["contract"] as? Int == MobileContract.version && r["fileVersion"] as? Int == AppData.currentVersion,
               "version says contract \(r["contract"] ?? "?") and file version \(r["fileVersion"] ?? "?")")
    }

    /// The demo opened from its bytes is the demo brought up to date, and its overview is the engine's figures.
    func openAndOverview() throws {
        let r = ok(MobileBridge.open(bytes, today: todayText), "open")
        guard let s = r["session"] as? Int else { return }
        defer { MobileBridge.close(s) }
        expect(r["today"] as? String == todayText, "open says today is \(r["today"] ?? "?")")
        expect(saved(s) == opened, "the bytes to save aren't the demo that was opened")
        expect(r["dirty"] as? Bool == (opened != file), "dirty says \(r["dirty"] ?? "?")")

        let data = opened
        let p = ProjectionEngine.project(data, today: today)
        let o = ok(call(s, ["call": "overview"]), "overview")
        expect(o["cashOnHand"] as? Int == data.cashOnHand(p, today: today), "cash on hand \(o["cashOnHand"] ?? "?")")
        expect(o["cardsOwed"] as? Int == data.cardsOwed(p, today: today), "cards owed \(o["cardsOwed"] ?? "?")")
        expect(o["netWorth"] as? Int == data.netWorth(p, today: today), "net worth \(o["netWorth"] ?? "?")")
        let safe = SafeToSpend.now(data, projection: p, freshness: data.freshness(today: today), today: today)
        expect(o["safeToSpend"] as? Int == safe.amount, "safe to spend \(o["safeToSpend"] ?? "?")")
        let pay = o["nextPay"] as? [String: Any]
        expect(pay?["date"] as? String == safe.nextPay?.day.description && pay?["amount"] as? Int == safe.nextPay?.amount,
               "next pay \(pay ?? [:])")
        let low = o["lowPoint"] as? [String: Any]
        expect(low?["date"] as? String == safe.lowest?.day.description && low?["balance"] as? Int == safe.lowest?.balance,
               "low point \(low ?? [:])")
    }

    /// A file a newer Financy wrote is refused by name, as the Mac refuses it; one that isn't a data file, as unreadable.
    func refusedFiles() throws {
        var raw = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        raw["version"] = AppData.currentVersion + 1
        let newer = MobileBridge.open(try JSONSerialization.data(withJSONObject: raw), today: todayText)
        expect(refused(newer) == "newerFile", "a newer file opened: \(newer.prefix(200))")
        let e = json(newer)["error"] as? [String: Any]
        expect(e?["version"] as? Int == AppData.currentVersion + 1, "the refusal names version \(e?["version"] ?? "?")")
        expect(e?["message"] as? String == DataFileRefusal.newer(version: AppData.currentVersion + 1).errorDescription,
               "the refusal says something other than the Mac's")
        expect(refused(MobileBridge.open(Data("not a data file".utf8), today: todayText)) == "unreadableFile", "junk opened")
        expect(refused(MobileBridge.open(bytes, today: "2026-02-30")) == "badRequest", "a day that doesn't exist")
    }

    func upcoming() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        let list = items(s, days: 14)
        let p = ProjectionEngine.project(opened, today: today)
        let end = today.adding(days: 14)
        expect(list.filter { $0["skipped"] as? Bool == false }.count == p.items.filter { $0.date <= end }.count,
               "upcoming lists \(list.count) of \(p.items.filter { $0.date <= end }.count)")
        expect(!list.isEmpty && list.allSatisfy { ($0["date"] as? String ?? "") <= end.description }, "an item after the 14 days")
        let dates = list.compactMap { $0["date"] as? String }
        expect(dates == dates.sorted(), "upcoming isn't in date order")
        for (row, it) in zip(list, p.items.filter { $0.date <= end }) {
            let verb = Manual.canConfirm(it) ? Manual.verb(for: it, in: opened) : nil
            expect(row["verb"] as? String == verb, "\(it.name) says “\(row["verb"] ?? "-")”, not “\(verb ?? "-")”")
            expect(row["canMark"] as? Bool == (Manual.canConfirm(it) && !it.comesWithPay), "\(it.name) can be marked")
        }
        expect(refused(call(s, ["call": "upcoming", "days": -1])) == "badRequest", "negative days")
        let all = ok(call(s, ["call": "upcoming", "days": Int.max]), "upcoming for ever")
        expect(all["through"] as? String == p.through.description, "upcoming for ever ends \(all["through"] ?? "?"), not with the forecast")
        expect(refused(call(s, ["call": "upcoming"])) == "badRequest", "no days")
    }

    /// Marking a bill paid records what the Mac records, takes it off the forecast, and Undo puts the data back.
    func markPaidAndUndo() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        guard let bill = nextBill(s), let id = bill["id"] as? String else { return expect(false, "no bill to mark") }
        let before = saved(s)!
        let r = ok(call(s, ["call": "markPaid", "itemID": id]), "markPaid")
        expect(r["dirty"] as? Bool == true && r["undo"] is String, "markPaid gave no undo")
        expect(!items(s).contains { $0["id"] as? String == id }, "the bill is still expected")

        // What the Mac records for the same item: its sheet's entry, saved the same way.
        var mac = opened
        let p = ProjectionEngine.project(mac, today: today)
        let (_, e) = Manual.entry(forShown: id, in: p, data: mac)!
        _ = Manual.save(e, from: .init(entry: e), in: &mac)
        let phone = saved(s)!
        let (a, b) = (phone.transactions.last!, mac.transactions.last!)
        expect(phone.transactions.count == mac.transactions.count, "recorded \(phone.transactions.count - before.transactions.count)")
        expect(a.amount == b.amount && a.date == b.date && a.payee == b.payee && a.ruleID == b.ruleID && a.fulfills == b.fulfills
               && a.accountID == b.accountID && a.categoryID == b.categoryID, "the phone recorded \(a), the Mac \(b)")
        expect(a.amount == bill["amount"] as? Int && a.date == today, "recorded \(a.amount) on \(a.date)")

        // The bytes were handed out after marking, so the data undone differs from them.
        expect(ok(call(s, ["call": "undo", "token": r["undo"] as? String ?? ""]), "undo")["dirty"] as? Bool == true,
               "undo says the data is as last handed out")
        expect(saved(s) == before, "undo didn't put the data back")
        expect(items(s).contains { $0["id"] as? String == id }, "the bill isn't expected again")
    }

    /// Money is conserved: marking a bill paid moves it from expected to recorded, so the balance it leaves at the
    /// end of the forecast is the same.
    func markPaidConserves() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        guard let bill = nextBill(s), let id = bill["id"] as? String else { return expect(false, "no bill to mark") }
        let end = { (d: AppData) in ProjectionEngine.project(d, today: today).balance(chequing, on: today.adding(days: 60)) }
        let was = end(saved(s)!)
        _ = ok(call(s, ["call": "markPaid", "itemID": id]), "markPaid")
        expect(end(saved(s)!) == was, "chequing in 60 days went from \(was ?? 0) to \(end(saved(s)!) ?? 0)")
    }

    /// A different amount is recorded whole, an earlier date is kept, and what can't be marked is refused.
    func markPaidChanges() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        guard let bill = nextBill(s), let id = bill["id"] as? String else { return expect(false, "no bill to mark") }
        expect(refused(call(s, ["call": "markPaid", "itemID": id, "amount": 0])) == "invalid", "zero amount")
        expect(refused(call(s, ["call": "markPaid", "itemID": id, "date": today.adding(days: 1).description])) == "invalid",
               "a date after today")
        expect(refused(call(s, ["call": "markPaid", "itemID": "nothing|2026-12-07"])) == "notFound", "an unknown item")
        expect(refused(call(s, ["call": "markPaid", "itemID": id, "amount": 12.5])) == "badRequest", "dollars, not cents")
        for huge in [Int.max, Int.min, Money.cents(Money.largestDollars) + 1] {
            expect(refused(call(s, ["call": "markPaid", "itemID": id, "amount": huge])) == "invalid", "an amount of \(huge)")
        }
        if let interest = items(s, days: 60).first(where: { $0["source"] as? String == "interest" }) {
            expect(refused(call(s, ["call": "markPaid", "itemID": interest["id"] as? String ?? ""])) == "notAllowed", "interest")
        }
        let r = ok(call(s, ["call": "markPaid", "itemID": id, "amount": 4_321, "date": today.adding(days: -1).description]),
                   "markPaid with changes")
        let t = saved(s)!.transactions.last!
        expect(r["amount"] as? Int == 4_321 && t.amount == -4_321 && t.date == today.adding(days: -1) && t.lines == nil,
               "recorded \(t.amount) on \(t.date) with \(t.lines?.count ?? 0) lines")
    }

    /// The side a transfer arrives on, as a list for that account shows it, marks the transfer itself, as on the Mac.
    func incomingSideMarksTheTransfer() {
        let p = ProjectionEngine.project(opened, today: today)
        var seen = 0
        for a in opened.accounts {
            for shown in p.items(for: a.id) {
                // The Mac's sheet before the move: the movement behind a shown item, then its entry.
                let before = p.items.first { $0.id == (shown.sideOf ?? shown.id) }.flatMap { Manual.entry(for: $0, in: opened, today: today) }
                let after = Manual.entry(forShown: shown.id, in: p, data: opened)?.entry
                expect((before == nil) == (after == nil), "\(shown.id) marks differently")
                guard let x = before, let y = after else { continue }
                if shown.sideOf != nil { seen += 1 }
                expect(x.amount == y.amount && x.accountID == y.accountID && x.toAccountID == y.toAccountID && x.date == y.date
                       && x.fulfils == y.fulfils && x.kind == y.kind, "\(shown.id) marks \(y), not \(x)")
            }
        }
        expect(seen > 0, "the demo has no transfer arriving in an account to check")
    }

    func skipAndUnskip() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        guard let bill = nextBill(s), let id = bill["id"] as? String else { return expect(false, "no bill to skip") }
        let before = saved(s)!
        let r = ok(call(s, ["call": "skip", "itemID": id]), "skip")
        let row = items(s).first { $0["id"] as? String == id }
        expect(row?["skipped"] as? Bool == true && row?["canMark"] as? Bool == false, "the bill isn't listed as skipped")
        expect(refused(call(s, ["call": "markPaid", "itemID": id])) == "notAllowed", "a skipped bill was marked")
        expect(refused(call(s, ["call": "skip", "itemID": id])) == "notAllowed", "skipped twice")
        _ = ok(call(s, ["call": "unskip", "itemID": id]), "unskip")
        expect(saved(s) == before, "unskip didn't put it back")
        expect(refused(call(s, ["call": "undo", "token": r["undo"] as? String ?? ""])) == "undoStale", "an older change undone")
        let again = ok(call(s, ["call": "skip", "itemID": id]), "skip again")
        _ = ok(call(s, ["call": "undo", "token": again["undo"] as? String ?? ""]), "undo skip")
        expect(saved(s) == before, "undoing the skip didn't put it back")
        expect(refused(call(s, ["call": "unskip", "itemID": id])) == "notFound", "unskipped what isn't skipped")
    }

    func ledger() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        let from = today.adding(days: -30), through = today.adding(days: 30)
        let r = ok(call(s, ["call": "ledger", "account": chequing.uuidString, "from": from.description,
                            "through": through.description]), "ledger")
        let rows = r["rows"] as? [[String: Any]] ?? []
        let p = ProjectionEngine.project(opened, today: today)
        let past = opened.ledgerPast(chequing, from: from, through: today, showTransfers: true)
        let ahead = opened.ledgerAhead(chequing, p, through: through, showTransfers: true)
        expect(rows.count == past.count + ahead.count, "\(rows.count) rows, not \(past.count) + \(ahead.count)")
        expect(rows.map { $0["amount"] as? Int ?? 0 } == (past + ahead).map(\.amount), "the rows' amounts differ")
        expect(rows.contains { $0["itemID"] is String && $0["status"] as? String == "scheduled" }, "no expected row with an item")
        expect(rows.contains { $0["transactionID"] is String && $0["status"] as? String == "cleared" }, "no recorded row")
        expect(refused(call(s, ["call": "ledger", "account": UUID().uuidString, "from": from.description,
                                "through": through.description])) == "notFound", "an unknown account")
        expect(refused(call(s, ["call": "ledger", "account": chequing.uuidString, "from": through.description,
                                "through": from.description])) == "badRequest", "from after through")
    }

    func budget() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        let r = ok(call(s, ["call": "budget", "month": "2026-12"]), "budget")
        let p = ProjectionEngine.project(opened, today: today)
        let b = BudgetEngine.month(opened, projection: p, month: today.firstOfMonth)
        let pace = BudgetEngine.pace(b, today: today)
        expect(r["left"] as? Int == b.left && r["yoursToSpend"] as? Int == b.yoursToSpend, "left \(r["left"] ?? "?")")
        let rp = r["pace"] as? [String: Any]
        expect(rp?["perWeek"] as? Int == pace.perWeek && rp?["daysLeft"] as? Int == pace.daysLeft, "pace \(rp ?? [:])")
        expect((rp?["status"] as? [String: Any])?["kind"] is String, "the pace has no kind")
        let u = BudgetEngine.untilPayday(opened, projection: p, in: b, today: today)
        expect((r["untilPayday"] as? [String: Any])?["toSpend"] as? Int == u?.toSpend, "until payday")
        expect((r["pots"] as? [Any])?.count == BudgetEngine.pots(opened, projection: p, month: today.firstOfMonth).count, "pots")
        expect(ok(call(s, ["call": "budget"]), "budget this month")["month"] as? String == "2026-12", "no month isn't this one")
        expect(refused(call(s, ["call": "budget", "month": "2026-13"])) == "badRequest", "month 13")
        // Only this month has an "until payday": next month's next pay after today isn't in it.
        let next = ok(call(s, ["call": "budget", "month": "2027-01"]), "next month")
        expect(next["untilPayday"] == nil && next["month"] as? String == "2027-01", "next month has an until payday")
        let jan = BudgetEngine.month(opened, projection: p, month: Day(2027, 1, 1))
        expect(BudgetEngine.untilPayday(opened, projection: p, in: jan, today: today) == nil, "the engine gives January one")
        let finished = ok(call(s, ["call": "budget", "month": "2026-11"]), "last month")
        expect(((finished["pace"] as? [String: Any])?["status"] as? [String: Any])?["kind"] as? String == "finished",
               "last month isn't finished")
    }

    /// Spending and a transfer typed in on the phone, as the Mac records them; what's wrong is refused.
    func record() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        let groceries = opened.categoryID(named: "Groceries")!.uuidString
        let savings = opened.accounts.first { $0.kind == .savings }!.id
        let spend: [String: Any] = ["call": "record", "kind": "spending", "accountID": chequing.uuidString, "amount": 5_678,
                                    "date": todayText, "payee": "Corner Market", "categoryID": groceries]
        let r = ok(call(s, spend), "record")
        let t = saved(s)!.transactions.last!
        expect(t.amount == -5_678 && t.payee == "Corner Market" && t.isManual && t.categoryID?.uuidString == groceries,
               "recorded \(t)")
        let move = ok(call(s, ["call": "record", "kind": "transfer", "accountID": chequing.uuidString,
                               "toAccountID": savings.uuidString, "amount": 10_000, "date": todayText, "payee": ""]), "transfer")
        let ids = Set((move["transactionIDs"] as? [String] ?? []).compactMap(UUID.init))
        let sides = saved(s)!.transactions.filter { ids.contains($0.id) }
        expect(sides.count == 2 && sides.reduce(0) { $0 + $1.amount } == 0, "the transfer's sides don't add up to nothing")
        expect(refused(call(s, ["call": "undo", "token": r["undo"] as? String ?? ""])) == "undoStale", "the older entry undone")

        var bad = spend
        bad["amount"] = 0
        expect(refused(call(s, bad)) == "invalid", "zero")
        bad = spend; bad["accountID"] = UUID().uuidString
        expect(refused(call(s, bad)) == "notFound", "an unknown account")
        bad = spend; bad["kind"] = "gift"
        expect(refused(call(s, bad)) == "badRequest", "an unknown kind")
        bad = spend; bad["kind"] = "transfer"
        expect(refused(call(s, bad)) == "invalid", "a transfer to nowhere")
        bad = spend; bad["amount"] = Int.max
        expect(refused(call(s, bad)) == "invalid", "an amount past what the app holds")
        bad = spend; bad["date"] = today.adding(days: 1).description
        expect(refused(call(s, bad)) == "invalid", "a date after today")
        if let mortgage = opened.accounts.first(where: { $0.kind == .mortgage })?.id.uuidString {
            bad = spend; bad["accountID"] = mortgage
            expect(refused(call(s, bad)) == "notAllowed", "spending from the mortgage")
            bad = spend; bad["kind"] = "transfer"; bad["toAccountID"] = mortgage
            expect(refused(call(s, bad)) == "notAllowed", "a transfer to the mortgage")
        } else {
            expect(false, "the demo has no mortgage to check")
        }
        bad = spend; bad.removeValue(forKey: "payee")
        expect(refused(call(s, bad)) == "badRequest", "no payee")
    }

    /// A receipt is read and checked as a receipt file is; with no purchase to match it waits, and Undo removes it.
    func addReceipt() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        let receipt: [String: Any] = [
            "format": "finances-receipt", "version": 1, "store": "Maple Grocer", "date": todayText,
            "lines": [["text": "APPLES", "amount": 4.5, "category": "Groceries"], ["text": "BREAD", "amount": 3.25]],
            "taxes": [["name": "GST", "amount": 0.39]], "total": 8.14]
        let before = saved(s)!
        let r = ok(call(s, ["call": "addReceipt", "receipt": receipt]), "addReceipt")
        expect((r["receipt"] as? [String: Any])?["kind"] as? String == "waiting", "the receipt says \(r["receipt"] ?? "?")")
        expect(saved(s)!.receipts?.count == (before.receipts?.count ?? 0) + 1, "the receipt wasn't kept")
        _ = ok(call(s, ["call": "undo", "token": r["undo"] as? String ?? ""]), "undo receipt")
        expect(saved(s) == before, "undo didn't take the receipt back")
        var wrong = receipt
        wrong["total"] = 9.14
        expect(refused(call(s, ["call": "addReceipt", "receipt": wrong])) == "invalid", "lines that don't add up")
        expect(refused(call(s, ["call": "addReceipt"])) == "badRequest", "no receipt")
    }

    /// The bytes handed out open again as the same household; `dirty` follows what's been handed out.
    func bytesRoundTrip() throws {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        guard let bill = nextBill(s) else { return expect(false, "no bill") }
        _ = ok(call(s, ["call": "markPaid", "itemID": bill["id"] as? String ?? ""]), "markPaid")
        let bytes = MobileBridge.bytesToSave(s)!
        expect(bytes == (try DataFile.encode(try DataFile.decode(bytes))), "the bytes aren't the file the Mac writes")
        let again = ok(MobileBridge.open(bytes, today: todayText), "open the saved bytes")
        let t = again["session"] as? Int ?? -1
        defer { MobileBridge.close(t) }
        expect(again["dirty"] as? Bool == false, "the saved bytes open dirty")
        expect(saved(t) == saved(s), "the saved bytes open as another household")
        let o1 = ok(call(s, ["call": "overview"]), "overview"), o2 = ok(call(t, ["call": "overview"]), "overview")
        expect(o1["cashOnHand"] as? Int == o2["cashOnHand"] as? Int, "the overview changed")
        let r = ok(call(s, ["call": "skip", "itemID": nextBill(s)?["id"] as? String ?? ""]), "skip")
        expect(r["dirty"] as? Bool == true, "a skip after saving isn't dirty")
    }

    /// The C functions the phone calls: strings and bytes in and out, freed by the caller.
    func cFunctions() throws {
        let bytes = [UInt8](self.bytes)
        let started = bytes.withUnsafeBufferPointer { b in
            todayText.withCString { financy_open(b.baseAddress, Int64(b.count), $0) }
        }
        let text = String(cString: started!)
        financy_free(started)
        guard let s = ok(text, "financy_open")["session"] as? Int else { return }
        let answer = "{\"call\":\"overview\"}".withCString { financy_call(Int64(s), $0) }
        expect(ok(String(cString: answer!), "financy_call")["netWorth"] is Int, "no net worth through C")
        financy_free(answer)
        var length: Int64 = 0
        let out = financy_bytes_to_save(Int64(s), &length)
        expect(out != nil && length > 0, "no bytes through C")
        if let out { expect((try? DataFile.decode(Data(bytes: out, count: Int(length)))) == opened, "the bytes through C differ") }
        financy_free_bytes(out)
        financy_close(Int64(s))
        expect(financy_bytes_to_save(Int64(s), &length) == nil && length == 0, "bytes from a closed session")
        let closed = "{\"call\":\"overview\"}".withCString { financy_call(Int64(s), $0) }
        expect(refused(String(cString: closed!)) == "noSession", "a closed session answered")
        financy_free(closed)
        let v = financy_version()
        expect(ok(String(cString: v!), "financy_version")["contract"] as? Int == MobileContract.version, "version through C")
        financy_free(v)
    }

    func badCalls() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        expect(refused(call(s, ["call": "sendMoney"])) == "unknownCall", "an unknown call")
        expect(refused(MobileBridge.call(s, "not json")) == "badRequest", "text that isn't JSON")
        expect(refused(MobileBridge.call(-5, #"{"call":"overview"}"#)) == "noSession", "a session that was never open")
        expect(refused(call(s, ["call": "undo", "token": "u999"])) == "undoStale", "a token never given")
    }

    /// A call from a later day moves the session on to it; an earlier one doesn't move it back.
    func todayMovesOn() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        let later = today.adding(days: 3)
        expect(ok(call(s, ["call": "overview", "today": later.description]), "overview")["today"] as? String == later.description,
               "the session didn't move on")
        expect(ok(call(s, ["call": "overview", "today": todayText]), "overview")["today"] as? String == later.description,
               "the session went back a day")
        expect(refused(call(s, ["call": "overview", "today": "tomorrow"])) == "badRequest", "today that isn't a date")
    }

    /// Recording what came due records the items set to record themselves, as the Mac does on opening.
    func recordDue() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        var mac = saved(s)!
        let done = Manual.recordDue(in: &mac, today: today)
        let r = ok(call(s, ["call": "recordDue"]), "recordDue")
        expect((r["recorded"] as? [Any])?.count == done.count, "recorded \(r["recorded"] ?? "?"), not \(done.count)")
        expect(saved(s)!.transactions.count == mac.transactions.count && r["undo"] == nil, "recordDue differs from the Mac")
    }

    /// An empty file, and month ends and a leap day, answer every reading call.
    func emptyFileAndMonthEnds() throws {
        let empty = ok(MobileBridge.open(try DataFile.encode(AppData()), today: todayText), "open an empty file")
        var sessions = [empty["session"] as? Int ?? -1]
        for day in ["2026-12-31", "2027-02-28", "2028-02-29", "2026-11-30"] {
            sessions.append(ok(MobileBridge.demo(today: day), "demo on \(day)")["session"] as? Int ?? -1)
        }
        for s in sessions {
            defer { MobileBridge.close(s) }
            for request in [["call": "context"], ["call": "overview"], ["call": "upcoming", "days": 45], ["call": "budget"],
                            ["call": "recordDue"]] as [[String: Any]] {
                _ = ok(call(s, request), "\(request["call"] ?? "") on session \(s)")
            }
        }
    }

    /// The keys of every answer, pinned: the Kotlin side reads these names. Change one only with the contract's version.
    func contractShape() {
        let s = demoSession()
        defer { MobileBridge.close(s) }
        func keys(_ o: Any?) -> [String] { ((o as? [String: Any]) ?? [:]).keys.sorted() }
        func pin(_ what: String, _ o: Any?, _ want: [String], optional: [String] = []) {
            let got = Set(keys(o))
            expect(Set(want).isSubset(of: got) && got.isSubset(of: Set(want + optional)),
                   "\(what) has \(got.sorted()), the contract \(want) and maybe \(optional)")
        }
        pin("an answer", json(MobileBridge.version()), ["ok", "result"])
        pin("a refusal", json(MobileBridge.call(-1, "{}")), ["error", "ok"])
        pin("an error", json(MobileBridge.call(-1, "{}"))["error"], ["code", "message"], optional: ["version"])
        pin("version", ok(MobileBridge.version(), "version"), ["contract", "fileVersion"])
        pin("open", ok(MobileBridge.demo(today: todayText), "demo"), ["dirty", "fileVersion", "session", "today"])

        let context = ok(call(s, ["call": "context"]), "context")
        pin("context", context, ["accounts", "categories", "today"])
        pin("an account", (context["accounts"] as? [Any])?.first,
            ["balance", "countsAsCashOnHand", "id", "isDebt", "kind", "name", "takesEntries"])
        pin("a category", (context["categories"] as? [Any])?.first,
            ["archived", "id", "isIncome", "name", "path"], optional: ["parentID"])

        let o = ok(call(s, ["call": "overview"]), "overview")
        pin("overview", o, ["cardsOwed", "cashOnHand", "lookAheadDays", "netWorth", "safeToSpend", "toReview", "today"],
            optional: ["belowZero", "lowPoint", "nextPay"])
        pin("next pay", o["nextPay"], ["amount", "date"])
        pin("low point", o["lowPoint"], ["accountID", "balance", "belowAlert", "date"], optional: ["alert", "tightFrom"])

        let up = ok(call(s, ["call": "upcoming", "days": 31]), "upcoming")
        pin("upcoming", up, ["items", "through", "today"])
        let rowKeys = ["accountID", "amount", "canMark", "canSkip", "date", "detail", "due", "id", "isEstimate", "isLate",
                       "isTransfer", "name", "skipped", "source"]
        for row in up["items"] as? [Any] ?? [] { pin("an upcoming item", row, rowKeys, optional: ["categoryID", "toAccountID", "verb"]) }

        let l = ok(call(s, ["call": "ledger", "account": chequing.uuidString, "from": today.adding(days: -7).description,
                            "through": today.adding(days: 7).description]), "ledger")
        pin("ledger", l, ["account", "forecastThrough", "from", "rows", "through"])
        for row in l["rows"] as? [Any] ?? [] {
            pin("a ledger row", row, ["amount", "date", "detail", "id", "isManual", "isTransfer", "name", "skipped", "status"],
                optional: ["balance", "categoryID", "itemID", "transactionID"])
        }

        let b = ok(call(s, ["call": "budget", "month": "2026-12"]), "budget")
        pin("budget", b, ["budgeted", "income", "left", "month", "pace", "pots", "scheduled", "spent", "yoursToSpend"],
            optional: ["untilPayday"])
        pin("pace", b["pace"], ["dayOfMonth", "daysLeft", "expectedByToday", "perWeek", "status"])
        pin("pace status", (b["pace"] as? [String: Any])?["status"], ["kind"], optional: ["by", "left", "mostly"])
        pin("until payday", b["untilPayday"], ["days", "goingOut", "pay", "payday", "perDay", "toSavings", "toSpend"])
        pin("a payment going out", ((b["untilPayday"] as? [String: Any])?["goingOut"] as? [Any])?.first,
            ["amount", "date", "id", "isPaid", "name"])
        for pot in b["pots"] as? [Any] ?? [] {
            pin("a pot", pot, ["balance", "categoryID", "monthly", "name", "onTrack", "path", "short", "spentThisMonth"],
                optional: ["due", "neededMonthly", "target"])
        }

        guard let bill = nextBill(s) else { return expect(false, "no bill") }
        pin("markPaid", ok(call(s, ["call": "markPaid", "itemID": bill["id"] as? String ?? ""]), "markPaid"),
            ["amount", "date", "dirty", "transactionIDs", "undo"])
        pin("skip", ok(call(s, ["call": "skip", "itemID": nextBill(s)?["id"] as? String ?? ""]), "skip"), ["dirty", "undo"])
        let receipt: [String: Any] = ["format": "finances-receipt", "version": 1, "store": "Maple Grocer", "date": todayText,
                                      "lines": [["text": "APPLES", "amount": 4.5]], "total": 4.5]
        let added = ok(call(s, ["call": "addReceipt", "receipt": receipt]), "addReceipt")
        pin("addReceipt", added, ["dirty", "receipt", "undo"])
        pin("a receipt outcome", added["receipt"], ["kind"], optional: ["transactionID"])
        pin("undo", ok(call(s, ["call": "undo", "token": added["undo"] as? String ?? ""]), "undo"), ["dirty"])
        pin("recordDue", ok(call(s, ["call": "recordDue"]), "recordDue"), ["dirty", "recorded"])
    }
}

extension MobileChecks: CheckList {
    static var checks: [Check] {
        [
            ("version", { MobileChecks().version() }),
            ("openAndOverview", { try MobileChecks().openAndOverview() }),
            ("refusedFiles", { try MobileChecks().refusedFiles() }),
            ("upcoming", { MobileChecks().upcoming() }),
            ("markPaidAndUndo", { MobileChecks().markPaidAndUndo() }),
            ("markPaidConserves", { MobileChecks().markPaidConserves() }),
            ("markPaidChanges", { MobileChecks().markPaidChanges() }),
            ("incomingSideMarksTheTransfer", { MobileChecks().incomingSideMarksTheTransfer() }),
            ("skipAndUnskip", { MobileChecks().skipAndUnskip() }),
            ("ledger", { MobileChecks().ledger() }),
            ("budget", { MobileChecks().budget() }),
            ("record", { MobileChecks().record() }),
            ("addReceipt", { MobileChecks().addReceipt() }),
            ("bytesRoundTrip", { try MobileChecks().bytesRoundTrip() }),
            ("cFunctions", { try MobileChecks().cFunctions() }),
            ("badCalls", { MobileChecks().badCalls() }),
            ("todayMovesOn", { MobileChecks().todayMovesOn() }),
            ("recordDue", { MobileChecks().recordDue() }),
            ("emptyFileAndMonthEnds", { try MobileChecks().emptyFileAndMonthEnds() }),
            ("contractShape", { MobileChecks().contractShape() }),
        ]
    }
}
