import Foundation
import FinanceCore

/// get_spending: the Where it went screen's figures for an assistant, only with reading on, and in the history.
struct SpendingToolChecks {
    let today = Day(2026, 12, 7)
    let noon = Date(timeIntervalSince1970: 1_796_000_000)
    let base = WhereItWentChecks()

    func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:] }
    func cents(_ v: Any?) -> Cents? { (v as? NSNumber).map { Int(($0.doubleValue * 100).rounded()) } }
    func rows(_ o: [String: Any], _ key: String) -> [[String: Any]] { o[key] as? [[String: Any]] ?? [] }
    func notes(_ o: [String: Any]) -> String { (o["notes"] as? [String] ?? []).joined(separator: "\n") }
    func allowed(_ data: AppData? = nil) -> AppData {
        var d = data ?? Demo.make(today: today)
        d.settings.claudeReads = true
        return d
    }
    func ask(_ d: AppData, _ args: [String: Any], on day: Day? = nil) throws -> [String: Any] {
        var copy = d
        let r = try copy.runAssistantTool("get_spending", args, today: day ?? today, documents: nil)
        expect(copy == d, "changed nothing")
        expect(r.looked == "where your money went" && r.banner == nil, "\(r.looked ?? "-")")
        return object(r.text)
    }

    /// An answer's rows are the screen's: names, amounts, what they're set against, and the rows inside.
    func same(_ listed: [[String: Any]], _ screen: [WhereItWent.Row], _ key: String, _ what: String) {
        expect(listed.count == screen.count, "\(what): \(listed.count) rows, not \(screen.count)")
        for (o, r) in zip(listed, screen) {
            expect(o[key] as? String == r.name && cents(o["amount"]) == r.amount && cents(o["before"]) == r.compared,
                   "\(what): \(o) vs \(r.name) \(r.amount) \(String(describing: r.compared))")
            expect(cents(o["change"]) == r.compared.map { r.amount - $0 }, "\(what): \(r.name)'s change")
            same(rows(o, "inside"), r.children, key, "\(what) › \(r.name)")
        }
    }

    /// A month, a year, a run of days and one account, each set against what the screen sets it against: every figure
    /// is the one `WhereItWent` gives the screen.
    func matchesTheScreen() throws {
        let d = allowed()
        guard let visa = d.accounts.first(where: { $0.name == "Rewards Visa" }) else { expect(false, "no Rewards Visa"); return }
        let month = SpendingPeriod(.month, containing: today), november = month.moved(by: -1)
        let year = SpendingPeriod(.year, containing: today)
        let run = SpendingPeriod(from: Day(2026, 10, 20), through: Day(2026, 11, 18))
        let cases: [(what: String, args: [String: Any], period: SpendingPeriod, how: Comparison, account: Account?)] = [
            ("this month", [:], month, .previous, nil),
            ("November", ["month": "2026-11"], november, .previous, nil),
            ("November against last year", ["month": "2026-11", "compareWith": "yearEarlier"], november, .yearEarlier, nil),
            ("the year", ["year": 2026], year, .previous, nil),
            ("30 days", ["from": "2026-10-20", "through": "2026-11-18"], run, .previous, nil),
            ("30 days against last year", ["from": "2026-10-20", "through": "2026-11-18", "compareWith": "yearEarlier"], run, .yearEarlier, nil),
            ("against nothing", ["month": "2026-11", "compareWith": "nothing"], november, .nothing, nil),
            ("one card", ["month": "2026-11", "account": "rewards visa"], november, .previous, visa),
            ("one card's 30 days", ["from": "2026-10-20", "through": "2026-11-18", "account": "Rewards Visa"], run, .previous, visa)
        ]
        for c in cases {
            let other = c.how.period(for: c.period), filter = AccountFilter(c.account?.id)
            let w = WhereItWent(d, period: c.period, comparedWith: other, accounts: filter)
            let o = try ask(d, c.args)
            let p = o["period"] as? [String: Any], then = o["comparedWith"] as? [String: Any]
            expect(p?["from"] as? String == c.period.first.description && p?["through"] as? String == c.period.last.description
                   && p?["name"] as? String == c.period.name && p?["days"] as? Int == c.period.days, "\(c.what): \(p ?? [:])")
            expect(then?["from"] as? String == other?.first.description && then?["through"] as? String == other?.last.description,
                   "\(c.what): \(then ?? [:])")
            expect(o["account"] as? String == c.account?.name ?? "every account", c.what)
            expect(w.moneyOut.amount > 0 && !w.out.isEmpty, "\(c.what): the demo has spending to compare")
            for (key, t) in [("moneyIn", w.moneyIn), ("moneyOut", w.moneyOut)] {
                let x = o[key] as? [String: Any]
                expect(cents(x?["amount"]) == t.amount && cents(x?["before"]) == t.compared, "\(c.what): \(key) \(x ?? [:])")
            }
            same(rows(o, "spendingByCategory"), w.out, "category", c.what)
            same(rows(o, "moneyInByCategory"), w.in, "category", "\(c.what), in")
            same(rows(o, "spendingByPayee"), Array(w.payees(d, moneyIn: false).prefix(AssistantTools.spendingRows)), "payee", "\(c.what), payees")
            let items = d.itemSpending(in: c.period, accounts: filter), listed = rows(o, "spendingByItem")
            expect(listed.map { cents($0["amount"]) } == items.items.prefix(AssistantTools.spendingRows).map(\.spent), "\(c.what): items")
            expect(listed.first?["item"] as? String == items.items.first.flatMap { d.item($0.itemID)?.name }, "\(c.what): top item")
            expect(cents(o["linesWithNoItem"]) == items.notInCatalogue, "\(c.what): lines with no item")
        }
        expect((try ask(d, [:])["period"] as? [String: Any])?["soFar"] as? Bool == true, "December isn't over")
        expect((try ask(d, ["month": "2026-11"])["period"] as? [String: Any])?["soFar"] == nil, "November is")
    }

    /// The made-up household's own amounts, worked out by hand: a split, a refund, a card payment and unfiled money.
    func knownAmounts() throws {
        let o = try ask(allowed(base.household()), [:])
        let food = rows(o, "spendingByCategory").first
        expect(cents((o["moneyOut"] as? [String: Any])?["amount"]) == 25_200 && cents((o["moneyIn"] as? [String: Any])?["amount"]) == 305_000)
        let left = o["leftOver"] as? [String: Any]
        expect(cents(left?["amount"]) == 279_800 && cents(left?["before"]) == -19_500 && cents(left?["change"]) == 299_300, "\(left ?? [:])")
        expect(food?["category"] as? String == "Food" && cents(food?["amount"]) == 22_000 && cents(food?["before"]) == 19_500
               && cents(food?["change"]) == 2_500, "\(food ?? [:])")
        expect(rows(food ?? [:], "inside").map { cents($0["amount"]) } == [17_500, 4_500])
        let grocer = rows(o, "spendingByPayee").first
        expect(grocer?["payee"] as? String == "Corner Grocer" && cents(grocer?["amount"]) == 11_000, "less its refund: \(grocer ?? [:])")
        expect(o["accountsWithActivity"] as? [String] == ["Chequing", "Visa"], "\(o["accountsWithActivity"] ?? "-")")
    }

    /// Money is conserved: categories add up to money out, payees listed and left out do too, and the accounts add up to
    /// the whole, items included.
    func partsAddUp() throws {
        let d = allowed()
        func sum(_ list: [[String: Any]]) -> Cents { list.reduce(0) { $0 + (cents($1["amount"]) ?? 0) } }
        func out(_ o: [String: Any]) -> Cents { cents((o["moneyOut"] as? [String: Any])?["amount"]) ?? 0 }
        func items(_ o: [String: Any]) -> Cents {
            sum(rows(o, "spendingByItem")) + (cents(((o["leftOut"] as? [String: Any])?["items"] as? [String: Any])?["amount"]) ?? 0)
                + (cents(o["linesWithNoItem"]) ?? 0)
        }
        for args in [[:], ["month": "2026-11"], ["year": 2026], ["from": "2026-10-20", "through": "2026-11-18"]] as [[String: Any]] {
            let all = try ask(d, args)
            let rest = (all["leftOut"] as? [String: Any])?["payees"] as? [String: Any]
            expect(out(all) > 0 && sum(rows(all, "spendingByCategory")) == out(all), "\(args): categories")
            expect(sum(rows(all, "spendingByPayee")) + (cents(rest?["amount"]) ?? 0) == out(all), "\(args): payees")
            let each = try d.accounts.map { a in try ask(d, args.merging(["account": a.name]) { x, _ in x }) }
            expect(each.reduce(0) { $0 + out($1) } == out(all), "\(args): accounts")
            expect(items(all) != 0 && each.reduce(0) { $0 + items($1) } == items(all), "\(args): items by account")
        }
    }

    /// More payees than it lists: the largest are listed, and what's left out is counted, added up and said.
    func longListsAreBounded() throws {
        var d = base.household()
        let extra = 5, many = AssistantTools.spendingRows + extra
        d.transactions = (1...many).map { base.tx(Day(2026, 12, 2), "Shop \(Self.letters($0))", -100 * $0, base.home) }
        let o = try ask(allowed(d), [:])
        let listed = rows(o, "spendingByPayee"), rest = (o["leftOut"] as? [String: Any])?["payees"] as? [String: Any]
        expect(listed.count == AssistantTools.spendingRows && cents(listed.first?["amount"]) == 100 * many, "\(listed.count)")
        expect(rest?["count"] as? Int == extra && cents(rest?["amount"]) == 100 * (1...extra).reduce(0, +) && cents(rest?["before"]) == 0,
               "\(rest ?? [:])")
        expect(notes(o).contains("Only the \(AssistantTools.spendingRows) largest"), notes(o))
        d.transactions.removeFirst(extra)
        expect(try ask(allowed(d), [:])["leftOut"] == nil, "nothing left out when they all fit")
    }

    /// A name of letters only for each number: a shop's trailing digits come off its name.
    static func letters(_ n: Int) -> String {
        let a = Array("ABCDEFGHIJ")
        return "Q\(a[n / 10])\(a[n % 10])"
    }

    /// A category's months are the ones the screen's chart shows, for every account and for one.
    func categoryByMonth() throws {
        let d = allowed()
        guard let groceries = d.categories.first(where: { $0.name == "Groceries" }), let food = groceries.parentID,
              let visa = d.accounts.first(where: { $0.name == "Rewards Visa" }) else { expect(false, "no Groceries"); return }
        for (id, account) in [(groceries.id, nil), (food, nil), (groceries.id, visa)] as [(UUID, Account?)] {
            var args: [String: Any] = ["month": "2026-12", "category": d.path(of: id)]
            args["account"] = account?.name
            let t = CategoryTrend(d, categories: CategoryTrend.categories(under: id, in: d), endingIn: today, today: today,
                                  accounts: AccountFilter(account?.id))
            let o = try ask(d, args)["categoryByMonth"] as? [String: Any] ?? [:]
            expect(o["category"] as? String == d.path(of: id), "\(o)")
            expect(!t.months.isEmpty && rows(o, "months").map { cents($0["amount"]) } == t.months.map(\.spent), "\(d.path(of: id))")
            expect(rows(o, "months").last?["month"] as? String == "2026-12" && rows(o, "months").last?["soFar"] as? Bool == true)
            expect(cents(o["averageOfFinishedMonths"]) == t.average, "\(o)")
        }
        expect(try ask(d, [:])["categoryByMonth"] == nil, "only when asked")
    }

    /// An archived category still has past spending, so its months are found by path or name; one in use with the same
    /// name comes first, and tools that file under a category still don't find it.
    func archivedCategory() throws {
        var d = allowed()
        guard let coffee = d.categoryID(fromText: "Food › Coffee") else { return expect(false, "no Coffee") }
        let before = try ask(d, ["category": "Food › Coffee"])["categoryByMonth"] as? [String: Any] ?? [:]
        d.setArchived(coffee, true)
        for text in ["Food › Coffee", "coffee"] {
            let o = try ask(d, ["category": text])["categoryByMonth"] as? [String: Any] ?? [:]
            expect(o["category"] as? String == "Food › Coffee" && !rows(o, "months").isEmpty, "\(text): \(o)")
            expect(rows(o, "months").map { cents($0["amount"]) } == rows(before, "months").map { cents($0["amount"]) }, text)
            expect(d.categoryID(fromText: text) == nil, "\(text) isn't offered for filing")
        }
        let inUse = FinanceCore.Category(name: "Coffee", group: "Coffee")
        d.categories.append(inUse)
        expect(d.categoryID(fromText: "Coffee", orArchived: true) == inUse.id, "the one in use comes first")
        expect(d.categoryID(fromText: "Food › Coffee", orArchived: true) == coffee, "the path still finds the archived one")
    }

    /// One day, a run across a year end, a run from a date to today, and today on a month's first and last day.
    func boundaryDays() throws {
        let d = allowed(base.household())
        func out(_ args: [String: Any], on day: Day? = nil) throws -> Cents? {
            cents((try ask(d, args, on: day)["moneyOut"] as? [String: Any])?["amount"])
        }
        expect(try out(["from": "2026-12-04", "through": "2026-12-04"]) == 4_500, "one day")
        expect(try out(["from": "2025-12-20", "through": "2026-01-05"]) == 11_000, "across a year end")
        expect(try out(["from": "2026-11-30"], on: Day(2026, 12, 2)) == 15_000 + 12_000, "to today when `through` is left out")
        expect(try out([:], on: Day(2026, 12, 1)) == 25_200 && out([:], on: Day(2026, 11, 30)) == 19_500, "a month's first and last day")
        let last = try ask(d, [:], on: Day(2026, 11, 30))["period"] as? [String: Any]
        expect(last?["soFar"] == nil && last?["through"] as? String == "2026-11-30", "\(last ?? [:])")
    }

    /// An empty file, and an account nothing went through, say so rather than show bare zeros.
    func nothingRecorded() throws {
        let empty = try ask(allowed(AppData(accounts: [])), [:])
        expect(notes(empty).hasPrefix("No transactions are recorded yet") && rows(empty, "spendingByCategory").isEmpty, notes(empty))
        let savings = try ask(allowed(base.household()), ["account": "Savings"])
        expect(notes(savings).hasPrefix("Nothing is recorded for Savings in December 2026 or November 2026"), notes(savings))
    }

    /// What it can't answer is refused in plain words, and nothing changes.
    func badInputRefused() {
        let d = allowed()
        let cases: [(args: [String: Any], says: String)] = [
            (["account": "Nobody's card"], "No account is called"),
            (["account": 5], "`account` should be text"),
            (["from": "2026-12-05", "through": "2026-12-01"], "is before `from`"),
            (["through": "2026-12-01"], "`through` needs `from`"),
            (["from": "2026-02-30"], "`from` should be a date"),
            (["month": "December"], "`month` should be like"),
            (["month": "2026-13"], "`month` should be like"),
            (["year": 26], "`year` should be like"),
            (["year": 2026.5], "`year` should be like"),
            (["year": true], "`year` should be like"),
            (["year": 2026, "month": "2026-11"], "only one of them"),
            (["year": 2026, "from": "2026-11-01"], "only one of them"),
            (["month": "2027-01"], "hasn't come yet"),
            (["from": "2026-12-08", "through": "2026-12-09"], "hasn't come yet"),
            (["year": 2026, "compareWith": "yearEarlier"], "set against the year before"),
            (["compareWith": "budget"], "`compareWith` should be one of"),
            (["category": "Nothing like it"], "isn't a category"),
            (["category": "Income"], "is an income category")
        ]
        for c in cases {
            var copy = d
            do {
                _ = try copy.runAssistantTool("get_spending", c.args, today: today, documents: nil)
                expect(false, "\(c.args) answered")
            } catch let e as AssistantError { expect(e.message.contains(c.says), "\(c.args): \(e.message)") }
            catch { expect(false, "\(c.args): \(error)") }
            expect(copy == d)
        }
    }

    /// Refused while reading is off, with where the switch is and no figures, and nothing changes.
    func refusedWhileOff() {
        var d = Demo.make(today: today)
        d.settings.claudeReads = false
        let before = d
        do {
            _ = try d.runAssistantTool("get_spending", [:], today: today, documents: nil)
            expect(false, "answered with reading off")
        } catch let off as AssistantSwitchOff {
            expect(off.which == .reading && off.message.contains(AssistantTools.readingSwitch) && !off.message.contains("$"), off.message)
        } catch { expect(false, "\(error)") }
        expect(d == before)
        expect(AssistantTools.reach(of: "get_spending") == .sees && AssistantSwitch(tool: "get_spending") == .reading)
    }

    /// A look goes in the history with its own words, and the app's question names it.
    func recordedInHistory() throws {
        let d = allowed()
        var log: [AssistantActivity] = [], copy = d
        let r = try copy.runAssistantTool("get_spending", [:], today: today, documents: nil, client: "Claude")
        log.record("get_spending", by: "Claude", result: r, dataChanged: copy != d, at: noon)
        expect(log.count == 1 && log[0].tool == "get_spending" && !log[0].changed, "\(log)")
        expect(log[0].sentence == "Claude looked at where your money went", log[0].sentence)
        let ask = AssistantAsk(which: .reading, who: "Claude", tool: "get_spending", date: noon)
        expect(ask.line == "Claude asked to see where your money went.", ask.line)
    }
}

extension SpendingToolChecks: CheckList {
    static var checks: [Check] {
        [
            ("matchesTheScreen", { try SpendingToolChecks().matchesTheScreen() }),
            ("knownAmounts", { try SpendingToolChecks().knownAmounts() }),
            ("partsAddUp", { try SpendingToolChecks().partsAddUp() }),
            ("longListsAreBounded", { try SpendingToolChecks().longListsAreBounded() }),
            ("categoryByMonth", { try SpendingToolChecks().categoryByMonth() }),
            ("archivedCategory", { try SpendingToolChecks().archivedCategory() }),
            ("boundaryDays", { try SpendingToolChecks().boundaryDays() }),
            ("nothingRecorded", { try SpendingToolChecks().nothingRecorded() }),
            ("badInputRefused", { SpendingToolChecks().badInputRefused() }),
            ("refusedWhileOff", { SpendingToolChecks().refusedWhileOff() }),
            ("recordedInHistory", { try SpendingToolChecks().recordedInHistory() }),
        ]
    }
}
