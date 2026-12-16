import Foundation
import FinanceCore

/// Accounts in your own order within each sidebar group, kept as the order of the data file's account list (#487).
struct AccountOrderChecks {
    let today = Day(2026, 12, 7)

    func demo() -> AppData { Demo.make(today: today) }

    func id(_ name: String, _ data: AppData) -> UUID { data.accounts.first { $0.name == name }!.id }

    func names(_ accounts: [Account]) -> [String] { accounts.map(\.name) }

    /// Dragging the Mastercard above the Visa: the cards swap, and no other account moves.
    func moveWithinGroup() {
        let before = demo()
        var data = before
        expect(names(data.accounts(in: .cards)) == ["Rewards Visa", "Cashback Mastercard"], "Demo cards start in the order added")
        expect(data.moveAccount(id("Cashback Mastercard", data), toIndexInGroup: 0), "The move happens")
        expect(names(data.accounts(in: .cards)) == ["Cashback Mastercard", "Rewards Visa"], "Cards: \(names(data.accounts(in: .cards)))")
        for (i, a) in before.accounts.enumerated() where AccountGroup(a.kind) != .cards {
            expect(data.accounts[i].id == a.id, "\(a.name) kept its place")
        }
        expect(Set(data.accounts) == Set(before.accounts), "The same accounts, unchanged, are still there")
    }

    /// Move up and Move down step one place, and stop at the group's ends.
    func upAndDown() {
        var data = demo()
        let rrsp = id("RRSP", data)
        expect(names(data.accounts(in: .investments)) == ["TFSA", "RRSP", "Group RRSP"], "\(names(data.accounts(in: .investments)))")
        expect(data.moveAccount(rrsp, .up), "RRSP moves up")
        expect(names(data.accounts(in: .investments)) == ["RRSP", "TFSA", "Group RRSP"], "\(names(data.accounts(in: .investments)))")
        expect(!data.canMoveAccount(rrsp, .up) && !data.moveAccount(rrsp, .up), "Nothing above the top")
        expect(data.moveAccount(rrsp, .down) && data.moveAccount(rrsp, .down), "Down twice")
        expect(names(data.accounts(in: .investments)) == ["TFSA", "Group RRSP", "RRSP"], "\(names(data.accounts(in: .investments)))")
        expect(!data.canMoveAccount(rrsp, .down) && !data.moveAccount(rrsp, .down), "Nothing below the bottom")
        let home = id("Home", data)
        expect(!data.canMoveAccount(home, .up) && !data.canMoveAccount(home, .down), "An account alone in its group stays put")
        expect(!data.moveAccount(UUID(), .up), "A missing account moves nothing")
    }

    /// A place past the group's ends goes to its end; the account never lands in another group.
    func staysInItsGroup() {
        var data = demo()
        let visa = id("Rewards Visa", data)
        expect(data.moveAccount(visa, toIndexInGroup: 99), "Past the end goes to the end")
        expect(names(data.accounts(in: .cards)) == ["Cashback Mastercard", "Rewards Visa"], "\(names(data.accounts(in: .cards)))")
        expect(data.account(visa)?.kind == .creditCard, "Still a card")
        for group in AccountGroup.allCases {
            expect(data.accounts(in: group).allSatisfy { AccountGroup($0.kind) == group }, "\(group.title) holds only its own kinds")
        }
        expect(AccountGroup.allCases.reduce(0) { $0 + data.accounts(in: $1).count } == data.accounts.count,
               "Every account is in exactly one group")
    }

    /// The order survives a save and a reload, and a move writes no new field.
    func saveAndReload() throws {
        let before = demo()
        var data = before
        data.moveAccount(id("High-Interest Savings", data), toIndexInGroup: 0)
        data.moveAccount(id("Group RRSP", data), .up)
        let raw = try DataFile.encode(data)
        let back = try DataFile.decode(raw)
        expect(back.accounts.map(\.id) == data.accounts.map(\.id), "The order came back as saved")
        expect(names(back.accounts(in: .cash)).prefix(2) == ["High-Interest Savings", "Everyday Chequing"],
               "\(names(back.accounts(in: .cash)))")
        func keys(_ raw: Data) throws -> Set<String> {
            let any = try JSONSerialization.jsonObject(with: raw)
            var found = Set<String>()
            func walk(_ v: Any, _ path: String) {
                if let d = v as? [String: Any] { for (k, x) in d { found.insert(path + "." + k); walk(x, path + "." + k) } }
                if let a = v as? [Any] { a.forEach { walk($0, path + "[]") } }
            }
            walk(any, "")
            return found
        }
        expect(try keys(raw) == keys(DataFile.encode(before)), "A move adds or drops no field in the file")
    }

    /// A file saved before there was a way to move accounts reads in its list's order, as it did.
    func oldFileReadsAsNow() throws {
        let data = demo()
        var json = try JSONSerialization.jsonObject(with: DataFile.encode(data)) as! [String: Any]
        json["version"] = AppData.currentVersion - 1
        let old = try DataFile.decode(JSONSerialization.data(withJSONObject: json))
        expect(old.accounts.map(\.id) == data.accounts.map(\.id), "An old file's accounts read in its list's order")
        expect(names(old.accounts(in: .cash)) == names(data.accounts.filter(\.kind.isCash)), "Cash reads as before")
        expect(names(old.accounts(in: .loans)) == ["Mortgage", "Car loan"], "\(names(old.accounts(in: .loans)))")
    }

    /// Lists built from the account list, flat (Settings, pickers) or by group (sidebar, Day), show the moved order.
    func everyListFollows() {
        var data = demo()
        data.moveAccount(id("Cashback Mastercard", data), .up)
        data.moveAccount(id("Car loan", data), .up)
        expect(names(data.accounts.filter { $0.kind == .creditCard }) == names(data.accounts(in: .cards)), "A flat list's cards")
        expect(names(data.accounts.filter { $0.kind.isDebt && $0.kind != .creditCard }) == ["Car loan", "Mortgage"],
               "Loans in a flat list: \(names(data.accounts.filter { $0.kind == .mortgage || $0.kind == .loan }))")
        expect(names(data.accountsInGroupOrder) == ["Everyday Chequing", "High-Interest Savings", "Wealthsimple Cash", "TFSA", "RRSP",
                                                     "Group RRSP", "Home", "Cashback Mastercard", "Rewards Visa", "Car loan", "Mortgage"],
               "Settings › Accounts: \(names(data.accountsInGroupOrder))")
        expect(names(data.accounts(in: .cash)) == names(data.accounts.filter(\.kind.isCash)), "Cash is the same both ways")
        expect(names(data.accounts(in: .assets)) == names(data.accounts.filter(\.kind.isAsset)), "Home & assets the same both ways")
        expect(names(data.accounts(in: .investments)) == names(data.accounts.filter { $0.kind == .investment }),
               "Investments the same both ways")
    }

    /// Undo puts the order back, and only while nothing else has changed since.
    func undoPutsItBack() {
        let before = demo()
        var after = before
        after.moveAccount(id("Cashback Mastercard", after), .up)
        let undo = DataUndo(before: before, after: after)
        expect(undo.isSafe(on: after), "Undo is offered right after the move")
        expect(undo.before.accounts.map(\.id) == before.accounts.map(\.id), "Undo puts the order back")
        var later = after
        later.moveAccount(id("RRSP", later), .up)
        expect(!undo.isSafe(on: later), "A second move since leaves the first one's Undo out")
    }

    /// Moving accounts within their groups, with the first chequing account still first, changes no forecast figure.
    func forecastUnchanged() {
        let before = demo()
        var after = before
        after.moveAccount(id("Cashback Mastercard", after), .up)
        after.moveAccount(id("High-Interest Savings", after), toIndexInGroup: 0)
        after.moveAccount(id("Group RRSP", after), toIndexInGroup: 0)
        after.moveAccount(id("Car loan", after), .up)
        expect(after.accounts.first { $0.kind == .chequing }?.name == "Everyday Chequing", "The first chequing account stays first")
        let p = ProjectionEngine.project(before, today: today, months: 60)
        let q = ProjectionEngine.project(after, today: today, months: 60)
        func rows(_ p: Projection) -> [String] {
            p.items.map { "\($0.date) \($0.accountID) \($0.toAccountID?.uuidString ?? "-") \($0.amount) \($0.name)" }.sorted()
        }
        expect(rows(p) == rows(q), "Forecast items: \(p.items.count) before, \(q.items.count) after")
        expect(p.daily == q.daily, "Every account's day-by-day balance is the same")
        expect(p.items.reduce(0) { $0 + $1.amount } == q.items.reduce(0) { $0 + $1.amount }, "Totals conserved")
    }
}

extension AccountOrderChecks: CheckList {
    static var checks: [Check] {
        [
            ("moveWithinGroup", { AccountOrderChecks().moveWithinGroup() }),
            ("upAndDown", { AccountOrderChecks().upAndDown() }),
            ("staysInItsGroup", { AccountOrderChecks().staysInItsGroup() }),
            ("saveAndReload", { try AccountOrderChecks().saveAndReload() }),
            ("oldFileReadsAsNow", { try AccountOrderChecks().oldFileReadsAsNow() }),
            ("everyListFollows", { AccountOrderChecks().everyListFollows() }),
            ("undoPutsItBack", { AccountOrderChecks().undoPutsItBack() }),
            ("forecastUnchanged", { AccountOrderChecks().forecastUnchanged() }),
        ]
    }
}
