import Foundation
import FinanceCore

/// find_regular_items and schedule_regular_items: the setup's "What repeats" step, through an assistant. Every
/// payee and amount is made up.
struct AssistantRegularChecks {
    let today = Day(2026, 12, 7)

    /// Six months of a made-up household's statements: pay, rent, a utility bill that varies, a subscription on
    /// the card, and a class paid for twice so far.
    func household() -> RegularItemChecks.Book {
        var book = RegularItemChecks.Book()
        book.monthly(book.chequing, "PAYROLL HARBOUR DESIGN", 2_100.00, day: 15, months: 6...11)
        book.monthly(book.chequing, "RENT PAYMENT MAPLE COURT", -1_500.00, day: 1, months: 6...12)
        for (m, dollars) in zip(6...11, [-88.10, -92.45, -79.30, -101.15, -95.80, -110.02]) { book.add(book.chequing, Day(2026, m, 20), "CITY UTILITIES", dollars) }
        book.monthly(book.visa, "STREAMBOX", -15.99, day: 9, months: 7...11)
        book.monthly(book.chequing, "DANCE CLASS STUDIO", -60.00, day: 3, months: 11...12)
        return book
    }

    func encoded(_ d: AppData) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(d)) ?? Data()
    }

    func find(_ d: inout AppData) throws -> (items: [[String: Any]], notes: [String], result: AssistantResult) {
        let r = try d.runAssistantTool("find_regular_items", [:], today: today, documents: nil, client: "Claude")
        let o = (try? JSONSerialization.jsonObject(with: Data(r.text.utf8)) as? [String: Any]) ?? [:]
        return (o["found"] as? [[String: Any]] ?? [], o["notes"] as? [String] ?? [], r)
    }
    func item(_ items: [[String: Any]], _ name: String) -> [String: Any]? {
        items.first { ($0["name"] as? String ?? "").lowercased().hasPrefix(name) }
    }
    func schedule(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("schedule_regular_items", args, today: today, documents: nil, client: "Claude")
    }

    /// What repeats is listed with how often and how sure, and changes nothing. Amounts only when reading is on.
    func findsWithoutAmounts() throws {
        var d = household().data
        let before = encoded(d)
        let (items, notes, r) = try find(&d)
        expect(encoded(d) == before && AssistantTools.readOnly.contains("find_regular_items"), "it changes nothing")
        expect(items.count == 5, "\(items.count) found: \(items.compactMap { $0["name"] as? String })")
        expect(item(items, "payroll")?["kind"] as? String == "income" && item(items, "payroll")?["howOften"] as? String == "Monthly on the 15th", "\(item(items, "payroll") ?? [:])")
        let rent = item(items, "rent")
        expect(rent?["kind"] as? String == "bill or payment" && rent?["account"] as? String == "Everyday Chequing" && rent?["timesSeen"] as? Int == 7
               && rent?["sure"] as? Bool == true && rent?["lastSeen"] as? String == "2026-12-01", "\(rent ?? [:])")
        expect(item(items, "city")?["amountVaries"] as? Bool == true && item(items, "streambox")?["account"] as? String == "Rewards Visa")
        expect(item(items, "dance")?["sure"] as? Bool == false && item(items, "dance")?["timesSeen"] as? Int == 2, "twice isn't sure")
        // The ids are made from ids the app makes up, which differ every run and can hold any digits: they're taken out first.
        let said = r.text.replacingOccurrences(of: "r-[0-9a-f]+", with: "", options: .regularExpression)
        expect(items.allSatisfy { $0["amount"] == nil } && !said.contains("1500") && !said.contains("15.99") && !said.contains("2100"), "no amounts with reading off")
        expect(notes.contains { $0.contains("Amounts are left out") && $0.contains(AssistantTools.readingSwitch) } && r.looked == nil, "\(notes)")

        d.settings.claudeReads = true
        let shown = try find(&d)
        expect((item(shown.items, "rent")?["amount"] as? NSNumber)?.doubleValue == 1500 && (item(shown.items, "streambox")?["amount"] as? NSNumber)?.doubleValue == 15.99)
        expect(shown.result.looked == "what repeats in your statements", "and the app notes that it was looked at")

        // With no statements there's nothing to find, and it says how they get in.
        var empty = Seed.blank(today: today)
        let none = try find(&empty)
        expect(none.items.isEmpty && none.notes.contains { $0.contains("add_statement") }, "\(none.notes)")
        expect(AssistantTools.list.contains { $0["name"] as? String == "find_regular_items" } && AssistantTools.list.contains { $0["name"] as? String == "schedule_regular_items" })
        expect(!AssistantTools.actions.contains("schedule_regular_items") && !AssistantTools.readOnly.contains("schedule_regular_items"))
    }

    /// The ones the person keeps are scheduled, by id or by name, tied to their transactions, with neither switch
    /// on. The answer says what was scheduled and how often, not how much.
    func schedulesWhatIsKept() throws {
        var d = household().data
        expect(d.settings.claudeReads == nil && d.settings.claudeActs == nil)
        let items = try find(&d).items
        guard let rent = item(items, "rent")?["id"] as? String, let dance = item(items, "dance")?["name"] as? String else { return expect(false, "nothing to keep") }
        let r = try schedule(&d, ["items": [rent, dance.uppercased()]])
        expect(d.rules.count == 2, "\(d.rules.count) scheduled")
        guard let rule = d.rules.first(where: { $0.name.lowercased().hasPrefix("rent") }) else { return expect(false, "no rent") }
        expect(rule.direction == .expense && rule.amount == .fixed(150_000) && rule.schedule.recurrence.label == "Monthly on the 1st")
        expect(d.transactions.filter { $0.ruleID == rule.id }.count == 7, "every rent payment is tied to it")
        expect(r.text.hasPrefix("Scheduled 2 regular items: ") && r.text.contains("(bill or payment, monthly on the 1st, Everyday Chequing)") && r.text.contains("seen only twice"), r.text)
        expect(r.text.contains("9 transactions are tied to them") && r.text.contains("3 more found items aren't scheduled") && r.text.contains("Scheduled screen"), r.text)
        expect(!r.text.contains("1500") && !r.text.contains("1,500") && !r.text.contains("60.00"), "no amounts: \(r.text)")
        expect(r.banner(by: "Claude")?.hasPrefix("Claude scheduled 2 regular items found in your statements: ") == true, r.banner ?? "")

        // Once scheduled it isn't found, so it can't be scheduled twice.
        expect(try find(&d).items.count == 3)
        let once = encoded(d)
        do { _ = try schedule(&d, ["items": [rent]]); expect(false, "scheduled twice") }
        catch { expect(error.localizedDescription.contains("Not among what find_regular_items finds now") && error.localizedDescription.contains("Nothing was scheduled"), error.localizedDescription) }
        expect(encoded(d) == once)
        // One that's there goes in beside one that isn't, and the answer says which wasn't.
        let mixed = try schedule(&d, ["items": ["streambox", "No such payee"]])
        expect(d.rules.count == 3 && mixed.text.hasPrefix("Scheduled 1 regular item: ") && mixed.text.contains("1 transaction") == false && mixed.text.contains("Not among what was found, so not scheduled: No such payee"), mixed.text)
    }

    /// "Keep them all" is every one seen three times or more; the one seen twice waits for the person to say.
    func everySureOne() throws {
        var d = household().data
        let r = try schedule(&d, ["everySureOne": true])
        expect(d.rules.count == 4 && !d.rules.contains { $0.name.lowercased().hasPrefix("dance") }, "\(d.rules.map(\.name))")
        expect(r.text.hasPrefix("Scheduled 4 regular items: ") && r.text.contains("its amount an estimate because it varies") && r.text.contains("1 more found item isn't scheduled"), r.text)
        expect(r.banner == "scheduled 4 regular items found in your statements.", r.banner ?? "")
        expect(d.rules.first { $0.name.lowercased().hasPrefix("city") }?.amountVaries == true && !d.rules.contains(where: \.isEstimate) && d.rules.first { $0.name.lowercased().hasPrefix("payroll") }?.direction == .income)
        // Income first, as the setup lists them.
        expect(d.rules.first?.direction == .income)
        // With pay and bills scheduled, the household has what a forecast needs.
        let status = d.setupStatus(today: today)
        expect(status.part("regularItems")?.state == .done && status.isUsable, status.part("regularItems")?.summary ?? "")
        // Only the unsure one is left: keeping them all again has nothing sure to keep.
        do { _ = try schedule(&d, ["everySureOne": true]); expect(false, "kept one that isn't sure") }
        catch { expect(error.localizedDescription.contains("none is sure"), error.localizedDescription) }
    }

    /// One payee that is two subscriptions is told apart inside the app by amount. What an assistant is given to
    /// name each by says nothing of the amount with reading off, and still picks the right one.
    func idsSayNothing() throws {
        var book = RegularItemChecks.Book()
        book.monthly(book.visa, "CLOUD DRIVE", -3.99, day: 9, months: 5...11)
        book.monthly(book.visa, "CLOUD DRIVE", -14.99, day: 21, months: 5...11)
        var d = book.data
        expect(RegularItems.find(in: d).map(\.id).filter { $0.hasSuffix("|-399") || $0.hasSuffix("|-1499") }.count == 2, "the finder tells them apart by amount")
        let (items, _, r) = try find(&d)
        let ids = items.compactMap { $0["id"] as? String }
        expect(items.count == 2 && Set(ids).count == 2, "\(ids)")
        expect(ids.allSatisfy { $0.hasPrefix("r-") && $0.count > 2 && $0.dropFirst(2).allSatisfy(\.isHexDigit) }, "\(ids)")
        // The rest of the answer, with those taken out, has no amount in it either, and no account's own id.
        var rest = r.text
        for id in ids { rest = rest.replacingOccurrences(of: id, with: "") }
        expect(!["399", "3.99", "1499", "14.99", "|"].contains { rest.contains($0) } && !r.text.contains(book.visa.id.uuidString), rest)

        // Both have one name, so only the id says which.
        do { _ = try schedule(&d, ["items": ["Cloud Drive"]]); expect(false, "took a name two have") }
        catch { expect(error.localizedDescription.contains("More than one item found is called"), error.localizedDescription) }
        guard let later = items.first(where: { ($0["howOften"] as? String ?? "").contains("21st") })?["id"] as? String,
              let other = ids.first(where: { $0 != later }) else { return expect(false, "\(items)") }
        _ = try schedule(&d, ["items": [later]])
        expect(d.rules.count == 1 && d.rules.first?.amount == .fixed(1_499) && d.transactions.filter { $0.ruleID != nil }.count == 7, "\(d.rules.map(\.amount))")
        expect(try find(&d).items.compactMap { $0["id"] as? String } == [other], "the one left is still called what it was")
    }

    /// Two subscriptions alike in every way: once one is scheduled, asking for it again doesn't schedule the other.
    func oneOfTwoAlike() throws {
        var book = RegularItemChecks.Book()
        for _ in 1...2 { book.monthly(book.visa, "CLOUD DRIVE", -9.99, day: 9, months: 5...11) }
        var d = book.data
        let ids = try find(&d).items.compactMap { $0["id"] as? String }
        guard ids.count == 2, ids[0] != ids[1] else { return expect(false, "\(ids)") }
        _ = try schedule(&d, ["items": [ids[0]]])
        expect(d.rules.count == 1 && d.transactions.filter { $0.ruleID != nil }.count == 7)
        expect(try find(&d).items.compactMap { $0["id"] as? String } == [ids[1]], "the other keeps its own id")
        let once = encoded(d)
        do { _ = try schedule(&d, ["items": [ids[0]]]); expect(false, "the same id scheduled the other one") }
        catch { expect(error.localizedDescription.contains("Not among what find_regular_items finds now") && error.localizedDescription.contains("Nothing was scheduled"), error.localizedDescription) }
        expect(encoded(d) == once)
        _ = try schedule(&d, ["items": [ids[1]]])
        let none = try find(&d).items
        expect(d.rules.count == 2 && d.transactions.filter { $0.ruleID != nil }.count == 14 && none.isEmpty)
    }

    /// The first-run setup has items ticked, an assistant schedules some of the same ones, and the person presses
    /// Open Financy: each is scheduled once. The transactions are the same ones throughout.
    func keptInTheSetupToo() throws {
        var d = household().data
        d.settings.setupPending = true
        let kept = RegularItems.find(in: d).filter(\.isSure)
        expect(kept.count == 4)
        _ = try schedule(&d, ["items": ["streambox", "rent payment maple court"]])
        expect(d.rules.count == 2)
        var draft = SetupDraft()
        let built = draft.build(on: d, today: today)
        expect(built.data.transactions.map(\.id) == d.transactions.map(\.id) && built.data.rules.count == 2, "nothing is made afresh")
        let done = SetupDraft.finish(built, keeping: kept, starter: [])
        expect(done.rules.count == 4 && Set(done.rules.map(\.name)).count == 4 && done.settings.setupPending == nil, "\(done.rules.map(\.name))")
        expect(done.rules.allSatisfy { rule in done.transactions.contains { $0.ruleID == rule.id } }, "none is left with nothing tied to it")
        expect(done.transactions.filter { $0.ruleID != nil }.count == kept.reduce(0) { $0 + $1.timesSeen })
        expect(RegularItems.find(in: done).count == 1, "only the one seen twice is left")

        // The same with two alike, both ticked, one of them scheduled by the assistant.
        var book = RegularItemChecks.Book()
        for _ in 1...2 { book.monthly(book.visa, "CLOUD DRIVE", -9.99, day: 9, months: 5...11) }
        var two = book.data
        let both = RegularItems.find(in: two)
        guard let first = try find(&two).items.first?["id"] as? String, both.count == 2 else { return expect(false, "\(both.count)") }
        _ = try schedule(&two, ["items": [first]])
        var again = SetupDraft()
        let twins = SetupDraft.finish(again.build(on: two, today: today), keeping: both, starter: [])
        expect(twins.rules.count == 2 && twins.transactions.filter { $0.ruleID != nil }.count == 14, "\(twins.rules.count)")
    }

    /// What it won't do, and what the setup status says about it.
    func refusalsAndStatus() throws {
        var d = household().data
        let before = encoded(d)
        func refused(_ args: [String: Any], _ words: String, in data: inout AppData) {
            do { _ = try schedule(&data, args); expect(false, "taken: \(words)") }
            catch { expect(error.localizedDescription.contains(words) && error.localizedDescription.contains("Nothing was scheduled"), "\(words): \(error.localizedDescription)") }
        }
        refused([:], "Say which to schedule", in: &d)
        refused(["items": [String]()], "Say which to schedule", in: &d)
        // The same payee in two accounts is two items of one name: its id has to say which.
        var twice = household()
        twice.monthly(twice.visa, "DANCE CLASS STUDIO", -60.00, day: 3, months: 9...12)
        var two = twice.data
        refused(["items": ["Dance Class Studio"]], "More than one item found is called", in: &two)
        var empty = Seed.blank(today: today)
        refused(["everySureOne": true], "Nothing repeats in the transactions", in: &empty)
        expect(encoded(d) == before)

        // Before anything is scheduled, the status points at the tools; during the first-run setup, the answers say it's open.
        let how = d.setupStatus(today: today).part("regularItems")?.how ?? ""
        expect(how.contains("find_regular_items") && how.contains("schedule_regular_items"), how)
        d.settings.setupPending = true
        expect(try find(&d).notes.contains { $0.contains("first-run setup is on screen") })
        let r = try schedule(&d, ["items": ["streambox"]])
        expect(r.text.contains("The first-run setup is still on screen") && d.settings.setupPending == true, r.text)
        expect(AssistantTools.instructions.contains("find_regular_items") && AssistantTools.instructions.contains("schedule_regular_items"))
    }
}

extension AssistantRegularChecks: CheckList {
    static var checks: [Check] {
        [
            ("findsWithoutAmounts", { try AssistantRegularChecks().findsWithoutAmounts() }),
            ("schedulesWhatIsKept", { try AssistantRegularChecks().schedulesWhatIsKept() }),
            ("everySureOne", { try AssistantRegularChecks().everySureOne() }),
            ("refusalsAndStatus", { try AssistantRegularChecks().refusalsAndStatus() }),
            ("idsSayNothing", { try AssistantRegularChecks().idsSayNothing() }),
            ("oneOfTwoAlike", { try AssistantRegularChecks().oneOfTwoAlike() }),
            ("keptInTheSetupToo", { try AssistantRegularChecks().keptInTheSetupToo() }),
        ]
    }
}
