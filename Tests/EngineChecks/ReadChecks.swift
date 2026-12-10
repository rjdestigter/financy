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
        var d = Demo.make(today: today, oneForecast: false)
        d.settings.claudeReads = true
        return d
    }

    /// While the first-run setup is on screen, Settings can't be reached, so a refusal points to the setup's own
    /// switches instead; once setup is finished, it points to Settings again.
    func offDuringSetup() throws {
        var d = Demo.make(today: today, oneForecast: false)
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
        var d = Demo.make(today: today, oneForecast: false)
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
