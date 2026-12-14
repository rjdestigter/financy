import Foundation
import FinanceCore

/// What an assistant can read through the connector: nothing until you allow it, then the same figures as the app's screens.
struct ReadChecks {
    let today = Day(2026, 12, 5) // a Saturday

    func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:] }
    func cents(_ v: Any?) -> Cents? { (v as? NSNumber).map { Int(($0.doubleValue * 100).rounded()) } }
    func encoded(_ d: AppData) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(d)) ?? Data()
    }

    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeReads = true
        return d
    }

    /// While the first-run setup is on screen, Settings can't be reached, so a refusal points to the setup's own
    /// switches instead; once setup is finished, it points to Settings again.
    func offDuringSetup() throws {
        var d = Demo.make(today: today)
        d.settings.setupPending = true
        // No monthly amounts yet, so setup status gives the budget's hint.
        for i in d.categories.indices { d.categories[i].monthlyBudget = 0 }
        for (tool, args, name) in [("get_balances", [String: Any](), AssistantTools.readingSwitch),
                                   ("set_balance", ["account": d.accounts[0].name, "balance": 1] as [String: Any], AssistantTools.actingSwitch)] {
            do {
                _ = try d.runAssistantTool(tool, args, today: today, documents: nil)
                expect(false, "\(tool) answered with its switch off")
            } catch {
                let m = error.localizedDescription
                expect(m.contains("turned off") && m.contains(name) && m.contains("setup screen") && m.contains(AssistantTools.allowHeading)
                       && !m.contains("Settings → AI assistants") && !m.contains("Claude"), "\(tool): \(m)")
            }
        }
        let status = object(try d.runAssistantTool("get_setup_status", [:], today: today, documents: nil).text)
        let budget = (status["parts"] as? [[String: Any]])?.first { $0["part"] as? String == "budget" }
        let how = budget?["how"] as? String ?? ""
        expect(how.contains(AssistantTools.actingSwitch) && how.contains(AssistantTools.allowHeading), "budget hint during setup: \(how)")
        d.settings.setupPending = nil
        do { _ = try d.runAssistantTool("get_balances", [:], today: today, documents: nil); expect(false, "answered") } catch {
            let m = error.localizedDescription
            expect(m.contains("Settings → AI assistants") && !m.contains(AssistantTools.allowHeading), m)
        }
    }

    /// Off until it's turned on: each reading tool is refused with where the switch is, and the rest still work.
    func offByDefault() throws {
        var d = Demo.make(today: today)
        expect(d.settings.claudeReads == nil, "off in new data")
        expect(AssistantTools.reading.isSubset(of: AssistantTools.readOnly))
        let listed = Set(AssistantTools.list.compactMap { $0["name"] as? String })
        expect(AssistantTools.reading.isSubset(of: listed), "the tools are listed, so an assistant can say how to turn them on")
        for tool in AssistantTools.reading.sorted() {
            do {
                _ = try d.runAssistantTool(tool, [:], today: today, documents: nil)
                expect(false, "\(tool) answered with reading off")
            } catch {
                let m = error.localizedDescription
                expect(m.contains("turned off") && m.contains("Settings → AI assistants") && !m.contains("Claude") && m.contains(AssistantTools.readingSwitch), m)
                expect(!m.contains("$") && !m.contains("balance\""), "no figures in the refusal")
            }
        }
        let context = try d.runAssistantTool("get_finance_context", [:], today: today, documents: nil)
        expect(context.text.contains("categories") && context.looked == nil)
        // Explicitly off is off too.
        d.settings.claudeReads = false
        expect((try? d.runAssistantTool("get_balances", [:], today: today, documents: nil)) == nil)
    }

    /// Balances are the forecast's for today, and the totals are theirs added up.
    func balances() throws {
        var d = allowed()
        let before = encoded(d)
        let p = ProjectionEngine.project(d, today: today)
        let r = try d.runAssistantTool("get_balances", [:], today: today, documents: nil)
        expect(encoded(d) == before, "reading changes nothing")
        expect(r.looked == "your balances" && r.banner == nil)
        let o = object(r.text)
        let list = o["accounts"] as? [[String: Any]] ?? []
        expect(list.count == d.accounts.count && o["today"] as? String == "2026-12-05")
        var net = 0, cash = 0
        for a in d.accounts {
            guard let row = list.first(where: { $0["name"] as? String == a.name }), let bal = cents(row["balance"]) else {
                expect(false, "\(a.name) is listed"); continue
            }
            expect(bal == p.balance(a.id, on: today), "\(a.name): \(bal)")
            net += bal
            if a.kind.isCash && a.includeInCash { cash += bal }
            if a.kind.isDebt { expect(cents(row["owed"]) == max(-bal, 0), "\(a.name) owed") } else { expect(row["owed"] == nil) }
            if a.kind.isCash {
                let low = p.lowPoint(a.id, within: d.settings.lookAheadDays, alert: a.lowBalanceAlert)
                let shown = row["lowestInLookAhead"] as? [String: Any]
                expect(cents(shown?["balance"]) == low?.balance && shown?["date"] as? String == low?.day.description, "\(a.name) low point")
            } else {
                expect(row["lowestInLookAhead"] == nil)
            }
        }
        expect(cents(o["netWorth"]) == net && cents(o["cashOnHand"]) == cash, "totals")
    }

    /// A made-up household for `balancesToday`: a payment still expected today, savings left out of cash on hand, a
    /// card in credit beside one that's owed, and a mortgage account with no mortgage set up, which the forecast
    /// doesn't cover.
    func householdForToday() -> AppData {
        let dec1 = Day(2026, 12, 1)
        let chequing = Account(name: "Chequing", kind: .chequing, balance: 100_000, balanceDate: dec1)
        let savings = Account(name: "Rainy day", kind: .savings, balance: 50_000, balanceDate: dec1, includeInCash: false)
        let credit = Account(name: "Travel card", kind: .creditCard, balance: 2_500, balanceDate: dec1)
        let owed = Account(name: "Store card", kind: .creditCard, balance: -30_000, balanceDate: dec1)
        let house = Account(name: "Old mortgage", kind: .mortgage, balance: -8_000_000, balanceDate: dec1, includeInCash: false)
        let gym = RecurringRule(name: "Gym", direction: .expense, amount: .fixed(4_000),
                                schedule: Schedule(.monthly(.day(5)), start: Day(2026, 1, 1)), accountID: chequing.id)
        let tx = [Transaction(accountID: chequing.id, date: Day(2026, 12, 3), payee: "Corner bakery", amount: -1_500),
                  Transaction(accountID: house.id, date: Day(2026, 12, 2), payee: "Mortgage payment", amount: 50_000)]
        var d = AppData(accounts: [chequing, savings, credit, owed, house], transactions: tx, rules: [gym])
        d.settings.claudeReads = true
        d.settings.claudeActs = true
        return d
    }

    /// An account's balance today is the forecast's at the end of today, so it counts the gym payment still expected
    /// today; an account the forecast doesn't cover shows its recorded balance. Cash on hand leaves out what's set
    /// not to count, a card in credit owes nothing, and an assistant setting the balance the screens show changes
    /// nothing.
    func balancesToday() throws {
        var d = householdForToday()
        let o = object(try d.runAssistantTool("get_balances", [:], today: today, documents: nil).text)
        let list = o["accounts"] as? [[String: Any]] ?? []
        func shown(_ name: String) -> Cents? { cents(list.first { $0["name"] as? String == name }?["balance"]) }
        guard let chequing = d.accounts.first else { return expect(false, "accounts") }
        // Recorded: $1,000 less the bakery's $15. Today's gym payment of $40 is still expected.
        expect(ProjectionEngine.currentBalance(chequing, d.transactions, today: today) == 98_500)
        expect(shown("Chequing") == 94_500, "chequing \(shown("Chequing") ?? 0)")
        expect(shown("Rainy day") == 50_000 && shown("Travel card") == 2_500 && shown("Store card") == -30_000)
        expect(shown("Old mortgage") == -7_950_000, "the recorded balance, with the payment since: \(shown("Old mortgage") ?? 0)")
        expect(cents(o["cashOnHand"]) == 94_500, "savings left out: \(cents(o["cashOnHand"]) ?? 0)")
        expect(cents(o["owedOnCards"]) == 30_000, "the card in credit owes nothing: \(cents(o["owedOnCards"]) ?? 0)")
        expect(cents(o["netWorth"]) == 94_500 + 50_000 + 2_500 - 30_000 - 7_950_000, "net worth \(cents(o["netWorth"]) ?? 0)")

        let same = try d.runAssistantTool("set_balance", ["account": "Chequing", "balance": 945], today: today, documents: nil)
        expect(same.banner == nil && same.text.contains("already shows $945.00"), same.text)
        let recorded = try d.runAssistantTool("set_balance", ["account": "Chequing", "balance": 985], today: today, documents: nil)
        expect(recorded.banner != nil && recorded.text.contains("It showed $945.00"), recorded.text)
    }

    /// `AppData.balanceToday` and the totals made from it are the figures above, and the ones get_balances gives, for
    /// the household above and the demo.
    func balancesTodayInOnePlace() throws {
        let d = householdForToday()
        let p = ProjectionEngine.project(d, today: today)
        let byName = Dictionary(uniqueKeysWithValues: d.accounts.map { ($0.name, d.balanceToday($0, p, today: today)) })
        expect(byName == ["Chequing": 94_500, "Rainy day": 50_000, "Travel card": 2_500, "Store card": -30_000,
                          "Old mortgage": -7_950_000], "\(byName)")
        expect(d.accounts.map(\.countsAsCashOnHand) == [true, false, false, false, false])
        expect(d.cashOnHand(p, today: today) == 94_500 && d.cardsOwed(p, today: today) == 30_000
               && d.netWorth(p, today: today) == 94_500 + 50_000 + 2_500 - 30_000 - 7_950_000)
        for var data in [d, allowed()] {
            let q = ProjectionEngine.project(data, today: today)
            let o = object(try data.runAssistantTool("get_balances", [:], today: today, documents: nil).text)
            for row in o["accounts"] as? [[String: Any]] ?? [] {
                guard let a = data.accounts.first(where: { $0.name == row["name"] as? String }) else { continue }
                expect(cents(row["balance"]) == data.balanceToday(a, q, today: today), a.name)
            }
            expect(cents(o["cashOnHand"]) == data.cashOnHand(q, today: today)
                   && cents(o["owedOnCards"]) == data.cardsOwed(q, today: today)
                   && cents(o["netWorth"]) == data.netWorth(q, today: today), "totals")
        }
    }

    /// A week is the Calendar screen's: the same totals, one movement per entry, a line per day.
    func calendar() throws {
        var d = allowed()
        let p = ProjectionEngine.project(d, today: today)
        let start = today.startOfWeek(firstWeekday: 7), end = start.adding(days: 6)
        let s = SnapshotEngine.snapshot(d, p, from: start, through: end)
        let r = try d.runAssistantTool("get_calendar", ["from": start.description, "through": end.description], today: today, documents: nil)
        let o = object(r.text)
        expect(cents(o["moneyIn"]) == s.moneyIn && cents(o["moneyOut"]) == s.moneyOut && cents(o["net"]) == s.net, "totals")
        let moves = o["movements"] as? [[String: Any]] ?? []
        expect(moves.count == s.entries.count && !moves.isEmpty, "\(moves.count) movements")
        expect(Set(moves.compactMap { $0["status"] as? String }).isSubset(of: ["recorded", "expected", "skipped"]))
        // Two weeks around today have both what happened and what's expected.
        let around = object(try d.runAssistantTool("get_calendar", ["from": today.adding(days: -7).description, "through": today.adding(days: 7).description],
                                                   today: today, documents: nil).text)
        let both = Set((around["movements"] as? [[String: Any]] ?? []).compactMap { $0["status"] as? String })
        expect(both.contains("recorded") && both.contains("expected"), "\(both)")
        expect((around["days"] as? [[String: Any]])?.count == 15)
        expect((o["days"] as? [[String: Any]])?.count == 7 && o["fromWeekday"] as? String == "Sunday" && o["when"] as? String == "includes today")
        let bals = o["balances"] as? [[String: Any]] ?? []
        for b in s.balances {
            let row = bals.first { $0["account"] as? String == d.account(b.accountID)?.name }
            expect(cents(row?["start"]) == b.opening && cents(row?["end"]) == b.closing, d.account(b.accountID)?.name ?? "?")
        }
        expect((o["spending"] as? [[String: Any]])?.count == s.spending.count)
        // A split names each category once, and its figures come to the movement's amount.
        for m in moves {
            guard let split = m["split"] as? [[String: Any]] else { continue }
            let names = split.compactMap { $0["category"] as? String }
            expect(split.count > 1 && Set(names).count == names.count, "\(names)")
        }
        expect(r.looked?.contains("to") == true, r.looked ?? "")

        // One day: today by default, with no day-by-day list.
        let one = object(try d.runAssistantTool("get_calendar", [:], today: today, documents: nil).text)
        expect(one["from"] as? String == "2026-12-05" && one["through"] as? String == "2026-12-05" && one["days"] == nil)

        // A day five years out comes from the long forecast.
        let far = Day(2031, 12, 5)
        let later = object(try d.runAssistantTool("get_calendar", ["from": far.description], today: today, documents: nil).text)
        let long = ProjectionEngine.project(d, today: today, months: AssistantTools.longRangeMonths)
        let chequing = d.accounts.first { $0.kind == .chequing }!
        let row = (later["balances"] as? [[String: Any]])?.first { $0["account"] as? String == chequing.name }
        expect(cents(row?["end"]) == long.balance(chequing.id, on: far) && row?["unknown"] == nil, "five years out")
        expect(later["when"] as? String == "future")

        // Refused: too long, backwards, not a date.
        for bad: [String: Any] in [["from": "2026-01-01", "through": "2026-12-31"], ["from": "2026-12-10", "through": "2026-12-01"],
                                   ["from": "next week"], ["from": "2026-13-01"], ["from": "2026-02-30"], ["from": 20261205]] {
            expect((try? d.runAssistantTool("get_calendar", bad, today: today, documents: nil)) == nil, "\(bad) is refused")
        }
        let longest = today.adding(days: AssistantTools.calendarDays - 1)
        expect((try? d.runAssistantTool("get_calendar", ["through": longest.description], today: today, documents: nil)) != nil, "93 days is allowed")
    }

    /// The budget is the Budget screen's.
    func budget() throws {
        var d = allowed()
        let p = ProjectionEngine.project(d, today: today)
        let b = BudgetEngine.month(d, projection: p, month: today)
        let r = try d.runAssistantTool("get_budget", [:], today: today, documents: nil)
        let o = object(r.text)
        expect(o["month"] as? String == "2026-12" && r.looked == "the budget for Dec 2026", r.looked ?? "")
        expect(cents(o["budgeted"]) == b.budgeted && cents(o["spent"]) == b.spent && cents(o["stillToCome"]) == b.scheduled, "totals")
        expect(cents(o["yoursToSpend"]) == b.yoursToSpend, "yours to spend")
        let day = o["dayToDay"] as? [String: Any]
        expect(cents(day?["left"]) == b.left && cents(day?["planned"]) == b.dayToDayPlanned, "day to day")
        let aside = o["setAside"] as? [String: Any]
        expect(cents(aside?["total"]) == b.setAside && (aside?["savings"] as? [[String: Any]])?.count == b.savings.count, "set aside")
        expect(cents((o["billsAndFixed"] as? [String: Any])?["total"]) == b.fixed, "fixed")
        let income = o["income"] as? [String: Any]
        expect(cents(income?["received"]) == b.incomeReceived && cents(income?["stillExpected"]) == b.incomeExpected)
        let groups = o["categories"] as? [[String: Any]] ?? []
        let active = b.groups.filter(\.hasActivity)
        expect(groups.count == active.count && !groups.isEmpty, "\(groups.count) groups")
        for g in active {
            let row = groups.first { $0["category"] as? String == g.category.name }
            expect(cents(row?["left"]) == g.left && cents(row?["spent"]) == g.spent, g.category.name)
            expect((row?["inside"] as? [[String: Any]])?.count ?? 0 == g.children.filter(\.hasActivity).count, "\(g.category.name) children")
        }
        let nov = object(try d.runAssistantTool("get_budget", ["month": "2026-11"], today: today, documents: nil).text)
        expect(nov["month"] as? String == "2026-11" && cents(nov["spent"]) == BudgetEngine.month(d, projection: p, month: Day(2026, 11, 1)).spent)
        for bad in ["December", "2026", "2026-13"] {
            expect((try? d.runAssistantTool("get_budget", ["month": bad], today: today, documents: nil)) == nil, "\(bad) is refused")
        }
    }
}

extension ReadChecks: CheckList {
    static var checks: [Check] {
        [
            ("offByDefault", { try ReadChecks().offByDefault() }),
            ("offDuringSetup", { try ReadChecks().offDuringSetup() }),
            ("balances", { try ReadChecks().balances() }),
            ("balancesToday", { try ReadChecks().balancesToday() }),
            ("balancesTodayInOnePlace", { try ReadChecks().balancesTodayInOnePlace() }),
            ("calendar", { try ReadChecks().calendar() }),
            ("budget", { try ReadChecks().budget() }),
        ]
    }
}
