import Foundation
import FinanceCore

/// The list the first-run setup shows while an assistant does the setup (`AppData.setupChecklist`): what's there,
/// what's waiting for the person, and what isn't there yet. Every payee and amount is made up.
struct SetupChecklistChecks {
    let today = Day(2026, 12, 7)

    func schedule(_ d: inout AppData, _ args: [String: Any]) throws {
        _ = try d.runAssistantTool("schedule_regular_items", args, today: today, documents: nil, client: "Claude")
    }

    /// A new profile: only the province is there, and nothing has been done.
    func nothingYet() {
        var d = Seed.blank(today: today)
        d.awaitSetup(timeZone: "Nowhere/Unknown")
        let list = d.setupChecklist(today: today, found: 0)
        expect(list.isWaiting && !list.hasAccounts && !list.regularWaiting)
        expect(list.rows.map(\.id) == ["province", "accounts", "regularItems", "pay", "bills", "mortgage"], "\(list.rows.map(\.id))")
        // The province isn't asked: it's shown with the forecast, where it can be changed.
        let province = list.row("province")
        expect(province?.mark == .done && province?.review == nil && province?.detail == "Alberta.", province?.detail ?? "")
        for id in ["accounts", "regularItems", "pay", "bills", "mortgage"] {
            expect(list.row(id)?.mark == .notYet && list.row(id)?.review == nil, id)
        }
        // The account a new profile starts with isn't theirs until something uses it.
        expect(list.row("accounts")?.detail.hasPrefix("None yet") == true, list.row("accounts")?.detail ?? "")

        // A province with all its rules built says nothing more; Quebec, whose aren't, says so.
        d.settings.home = .ontario
        let ontario = d.setupChecklist(today: today, found: 0).row("province")?.detail ?? ""
        expect(ontario == "Ontario.", ontario)
        d.settings.home = .quebec
        let quebec = d.setupChecklist(today: today, found: 0).row("province")?.detail ?? ""
        expect(quebec.hasPrefix("Quebec.") && quebec.contains("retirement plan") && quebec.contains("Income tax"), quebec)
    }

    /// Statements are in: the accounts are there, and what repeats waits to be ticked until it's all scheduled.
    func fillsInAsItGoes() throws {
        var d = AssistantRegularChecks().household().data
        d.settings.setupPending = true
        let found = { (d: AppData) in RegularItems.find(in: d).count }
        var list = d.setupChecklist(today: today, found: found(d))
        expect(!list.isWaiting && list.hasAccounts && list.regularWaiting && !list.regularLooking)
        let accounts = list.row("accounts")
        expect(accounts?.mark == .done && accounts?.review == nil, "\(String(describing: accounts?.mark))")
        expect(accounts?.detail.hasPrefix("3 accounts: Everyday Chequing, Rewards Visa, Rainy Day Savings.") == true
               && accounts?.detail.contains("29 transactions from statements, Jun 1, 2026 to Dec 4, 2026.") == true, accounts?.detail ?? "")
        var regular = list.row("regularItems")
        expect(regular?.mark == .needsYou && regular?.review == .regular && regular?.detail == "5 found repeating in your statements. Tick the ones to keep.", regular?.detail ?? "")

        // While the statements are still being looked through, it says so and asks nothing.
        let looking = d.setupChecklist(today: today, found: nil)
        expect(looking.row("regularItems")?.mark == .notYet && looking.row("regularItems")?.review == nil && !looking.regularWaiting
               && looking.row("regularItems")?.detail.hasPrefix("Looking through") == true, looking.row("regularItems")?.detail ?? "")
        // The way on to the forecast waits for the answer: what's found has to be seen before it's scheduled.
        expect(looking.regularLooking)
        var empty = Seed.blank(today: today)
        empty.awaitSetup(timeZone: "Nowhere/Unknown")
        expect(!empty.setupChecklist(today: today, found: nil).regularLooking, "nothing to look through")

        // The assistant schedules the sure ones: the one seen twice still waits for the person.
        try schedule(&d, ["everySureOne": true])
        // Looked through again after that, it isn't called done until it's known nothing more is found.
        let again = d.setupChecklist(today: today, found: nil)
        expect(again.regularLooking && again.row("regularItems")?.mark == .notYet
               && again.row("regularItems")?.detail == "Looking through your statements… 1 income, 3 bills and payments scheduled so far.", again.row("regularItems")?.detail ?? "")
        list = d.setupChecklist(today: today, found: found(d))
        regular = list.row("regularItems")
        expect(regular?.mark == .needsYou && regular?.detail == "1 found repeating in your statements, besides 1 income, 3 bills and payments already scheduled. Tick the ones to keep.", regular?.detail ?? "")
        try schedule(&d, ["items": ["dance class studio"]])
        list = d.setupChecklist(today: today, found: found(d))
        regular = list.row("regularItems")
        expect(regular?.mark == .done && regular?.review == nil && !list.regularWaiting && regular?.detail == "1 income, 4 bills and payments scheduled.", regular?.detail ?? "")
        // Nothing an assistant can't add is called done.
        expect(list.row("pay")?.mark == .notYet && list.row("bills")?.mark == .notYet && list.row("mortgage")?.mark == .notYet)
        expect(list.row("mortgage")?.detail.contains("mortgage statement") == true)
    }

    /// A household with everything in it: every row is done and none asks for anything.
    func everythingThere() {
        let d = Demo.make(today: today)
        let list = d.setupChecklist(today: today, found: 0)
        for row in list.rows { expect(row.mark == .done && row.review == nil, "\(row.id): \(row.detail)") }
        expect(!list.isWaiting && list.hasAccounts && !list.regularWaiting)
        expect(list.row("pay")?.detail.contains("pay statement") == true && list.row("bills")?.detail.contains("set up from") == true)
    }
}

extension SetupChecklistChecks: CheckList {
    static var checks: [Check] {
        [
            ("nothingYet", { SetupChecklistChecks().nothingYet() }),
            ("fillsInAsItGoes", { try SetupChecklistChecks().fillsInAsItGoes() }),
            ("everythingThere", { SetupChecklistChecks().everythingThere() }),
        ]
    }
}
