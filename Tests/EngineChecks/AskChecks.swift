import Foundation
import FinanceCore

/// When an assistant is refused because a switch is off, the app asks the person whether to turn it on: once per
/// switch, not again soon after Not now, and never about a switch that's on.
struct AskChecks {
    let today = Day(2026, 12, 5)
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// Each tool needs the switch it's refused for, and the tools that need neither have none.
    func switches() {
        for tool in AssistantTools.reading { expect(AssistantSwitch(tool: tool) == .reading, tool) }
        for tool in AssistantTools.actions { expect(AssistantSwitch(tool: tool) == .acting, tool) }
        let others = AssistantTools.list.compactMap { $0["name"] as? String }
            .filter { !AssistantTools.reading.contains($0) && !AssistantTools.actions.contains($0) }
        expect(!others.isEmpty && others.allSatisfy { AssistantSwitch(tool: $0) == nil }, "\(others)")
        expect(AssistantSwitch.reading.name == AssistantTools.readingSwitch && AssistantSwitch.acting.name == AssistantTools.actingSwitch)

        var s = Demo.make(today: today).settings
        expect(!s.allows(.reading) && !s.allows(.acting), "off in new data")
        s.allow(.reading, true)
        expect(s.claudeReads == true && s.allows(.reading) && !s.allows(.acting))
        s.allow(.acting, true)
        s.allow(.reading, false)
        expect(s.claudeReads == nil && s.claudeActs == true, "off is stored as nil, as the toggles store it")
    }

    /// A refusal for want of a switch says which one, and its words are the same as before.
    func refusalSaysWhich() {
        let d = Demo.make(today: today)
        let calls: [(String, [String: Any])] = [("get_balances", [:]), ("get_calendar", [:]), ("get_budget", [:]),
                                                ("mark_paid", ["name": "Nothing"]), ("skip_occurrence", ["name": "Nothing"]),
                                                ("categorize_transaction", ["payee": "Nothing", "category": "Nothing"]),
                                                ("set_balance", ["account": d.accounts[0].name, "balance": 1]),
                                                ("add_scheduled_item", ["name": "Nothing", "kind": "transfer", "frequency": "twiceMonthly"]),
                                                ("set_budget_plan", ["category": "Nothing"]),
                                                ("cover_overspending", ["category": "Nothing"]),
                                                ("edit_scheduled_item", ["name": "Nothing"]),
                                                ("record_raise", ["gross": 1]),
                                                ("record_transaction", ["amount": 1.0]),
                                                ("close_budget_month", [:]),
                                                ("edit_transaction", ["payee": "Nothing"]),
                                                ("update_mortgage", ["termName": "Nothing"]),
                                                ("add_payee_rule", ["contains": ["nothing"]]),
                                                ("manage_category", ["action": "add", "category": "Nothing"]),
                                                ("get_transaction", ["id": "Nothing"]),
                                                ("get_retirement", [:]),
                                                ("get_investments", [:]),
                                                ("get_mortgage", [:]),
                                                ("get_pay", [:]),
                                                ("get_spending", [:]),
                                                ("get_bills", [:]),
                                                ("update_transaction", ["id": "Nothing"]),
                                                ("delete_transaction", ["id": "Nothing"]),
                                                ("rename_item", ["item": "Nothing"]),
                                                ("merge_items", ["item": "Nothing"]),
                                                ("delete_item", ["item": "Nothing"]),
                                                ("add_written_as", ["item": "Nothing"]),
                                                ("remove_written_as", ["item": "Nothing"])]
        expect(Set(calls.map(\.0)) == AssistantTools.reading.union(AssistantTools.actions), "every tool behind a switch")
        for (tool, args) in calls {
            var copy = d
            do {
                _ = try copy.runAssistantTool(tool, args, today: today, documents: nil)
                expect(false, "\(tool) answered with its switch off")
            } catch let off as AssistantSwitchOff {
                expect(off.which == AssistantSwitch(tool: tool), tool)
                expect(off.localizedDescription.contains("turned off") && off.localizedDescription.contains(off.which.name), off.localizedDescription)
            } catch {
                expect(false, "\(tool): another refusal, \(error.localizedDescription)")
            }
        }
        // A refusal that isn't for a switch stays an ordinary one.
        var on = d
        on.settings.allow(.acting, true)
        do { _ = try on.runAssistantTool("mark_paid", ["name": "Nothing like it"], today: today, documents: nil); expect(false, "answered") }
        catch { expect(!(error is AssistantSwitchOff), error.localizedDescription) }
    }

    /// Asked once per switch; a newer call takes the older one's place; Not now keeps it quiet for a while; an
    /// unanswered question lapses; a switch that's on isn't asked about.
    func asking() {
        let off = Demo.make(today: today).settings
        var a = AssistantAsking()
        expect(a.pending(at: start, off).isEmpty)

        expect(a.refused("get_balances", needing: .reading, by: "Claude", at: start) == .asking)
        expect(a.refused("get_budget", needing: .reading, by: "Claude", at: start + 5) == .asking)
        var p = a.pending(at: start + 6, off)
        expect(p.count == 1 && p.first?.tool == "get_budget" && p.first?.who == "Claude", "the newer call for the same switch: \(p)")
        expect(a.refused("mark_paid", needing: .acting, by: nil, at: start + 7) == .asking)
        p = a.pending(at: start + 8, off)
        expect(p.map(\.which) == [.reading, .acting], "one for each switch, in the order first asked: \(p.map(\.which))")
        // A newer call for the top one replaces it where it is, so the other question doesn't move under the pointer.
        expect(a.refused("get_calendar", needing: .reading, by: "Claude", at: start + 9) == .asking)
        p = a.pending(at: start + 9, off)
        expect(p.map(\.which) == [.reading, .acting] && p.first?.tool == "get_calendar", "replaced in place: \(p.map(\.tool))")

        // Turned on: that one goes, and the other stays.
        a.answer(.reading, allow: true, at: start + 10)
        expect(a.pending(at: start + 11, off).map(\.which) == [.acting])
        // Not now: that one goes, and isn't asked again until the quiet time is up.
        a.answer(.acting, allow: false, at: start + 12)
        expect(a.pending(at: start + 13, off).isEmpty)
        expect(a.refused("set_balance", needing: .acting, by: "Claude", at: start + 12 + AssistantAsking.quiet - 1) == .declinedLately)
        expect(a.pending(at: start + 12 + AssistantAsking.quiet - 1, off).isEmpty, "nothing shown while it's quiet")
        // The other switch is still asked about.
        expect(a.refused("get_calendar", needing: .reading, by: "Claude", at: start + 20) == .asking)
        expect(a.refused("set_balance", needing: .acting, by: "Claude", at: start + 12 + AssistantAsking.quiet) == .asking)

        // Left unanswered, a question lapses.
        let late = start + 12 + AssistantAsking.quiet + AssistantAsking.lapse
        expect(a.pending(at: late - 1, off).map(\.which) == [.acting])
        expect(a.pending(at: late, off).isEmpty)

        // Turned on another way, it isn't shown, and once settled it doesn't come back when turned off again.
        var b = AssistantAsking()
        _ = b.refused("get_balances", needing: .reading, by: "Claude", at: start)
        var on = off
        on.allow(.reading, true)
        expect(b.pending(at: start + 1, on).isEmpty && b.pending(at: start + 1, off).count == 1)
        expect(b.settled(off) == nil, "nothing to settle while it's off")
        if let s = b.settled(on) { b = s } else { expect(false, "settles once it's on") }
        expect(b.pending(at: start + 2, off).isEmpty, "not asked again after being turned on elsewhere")
    }

    /// What the person is asked says who asked, for what, and that the switch is for every assistant; what the
    /// assistant is told stays neutral about which assistant it is.
    func wording() {
        var settings = Demo.make(today: today).settings
        let read = AssistantAsk(which: .reading, who: "Claude", tool: "get_balances", date: start)
        let act = AssistantAsk(which: .acting, who: nil, tool: "mark_paid", date: start)
        expect(read.line == "Claude asked to see your balances.", read.line)
        expect(act.line == "An assistant asked to mark something as paid.", act.line)
        for tool in AssistantTools.reading.union(AssistantTools.actions) {
            guard let which = AssistantSwitch(tool: tool) else { continue }
            let what = AssistantAsk(which: which, who: nil, tool: tool, date: start).what
            expect(!what.contains("_") && !what.isEmpty && what != "make a change", "\(tool): \(what)")
        }
        for ask in [read, act] {
            let d = ask.detail(settings)
            expect(d.contains("any assistant you connect") && d.contains(ask.which.name) && d.contains("Settings → \(AssistantTools.settingsSection)"), d)
        }
        expect(read.detail(settings).contains("provider") && act.detail(settings).contains("Undo") && act.detail(settings).contains("nothing is paid or moved"))
        settings.setupPending = true
        let during = read.detail(settings)
        expect(during.contains(AssistantTools.allowHeading) && !during.contains("Settings →"), "during setup, the setup's switches: \(during)")

        let notes = AssistantAsking.Outcome.asking.note + AssistantAsking.Outcome.declinedLately.note
        expect(!notes.contains("Claude") && AssistantAsking.Outcome.asking.note.contains("try again")
               && AssistantAsking.Outcome.declinedLately.note.contains("Not now"), notes)
        let told = String(data: AssistantRelay.listAnswer(), encoding: .utf8) ?? ""
        expect(told.contains("asking the user") && told.contains("asks the user in its own window"), "the instructions and tools say the app asks")
    }
}

extension AskChecks: CheckList {
    static var checks: [Check] {
        [
            ("switches", { AskChecks().switches() }),
            ("refusalSaysWhich", { AskChecks().refusalSaysWhich() }),
            ("asking", { AskChecks().asking() }),
            ("wording", { AskChecks().wording() }),
        ]
    }
}
