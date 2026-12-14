import Foundation
import FinanceCore

/// manage_category (`AssistantCategory.swift`): add, rename and move categories as Settings › Categories does, with the
/// screen's name checks on all three. Merging, archiving and deleting are refused. Made-up demo household, 10 Dec 2026.
struct ManageCategoryChecks {
    let today = Day(2026, 12, 10)

    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("manage_category", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try call(&copy, args); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }
    func id(_ d: AppData, _ path: String) -> UUID? { d.categoryID(fromText: path) }

    /// What holds after every change: the tree stays within its levels with every parent there, no group has two
    /// children of one name, nothing filed moves to another category, and the answer gives no amounts.
    func invariants(_ before: AppData, _ after: AppData, _ r: AssistantResult, added: Int = 0) {
        let ids = Set(after.categories.map(\.id))
        expect(after.categories.allSatisfy { c in c.parentID.map(ids.contains) ?? true }, "every parent is there")
        expect(after.categories.allSatisfy { after.depth(of: $0.id) <= AppData.maxCategoryDepth }, "within the levels")
        let parents: [UUID?] = [nil] + after.categories.map { Optional($0.id) }
        for parent in parents {
            let names = after.children(of: parent).map { $0.name.lowercased() }
            expect(Set(names).count == names.count, "two of one name under \(after.path(of: parent)): \(names)")
        }
        expect(after.categories.count == before.categories.count + added, "categories \(before.categories.count) → \(after.categories.count)")
        expect(after.transactions.map(\.categoryID) == before.transactions.map(\.categoryID), "filing unchanged")
        expect(after.transactions.map(\.amount) == before.transactions.map(\.amount), "amounts unchanged")
        expect(!r.text.contains("$") && r.banner != nil, r.text)
    }

    /// "Add Pets under Home": it's filed with Home's colour and group, plans nothing, and comes after Home's last one.
    /// At the top level, it's a group of its own.
    func adds() throws {
        var d = allowed()
        let before = d
        let r = try call(&d, ["action": "add", "category": "Pets", "under": "Home"])
        guard let pets = id(d, "Home › Pets"), let c = d.category(pets), let home = d.category(id(d, "Home")) else {
            return expect(false, "Home › Pets added: \(r.text)")
        }
        expect(c.group == "Home" && c.colorKey == home.colorKey && d.children(of: home.id).last?.id == pets, "\(c)")
        expect(r.text == "Added the category Home › Pets under Home. It has no plan yet; the Budget sets one.", r.text)
        invariants(before, d, r, added: 1)
        var t = allowed()
        _ = try call(&t, ["action": "add", "category": "  Pets ", "under": ""])
        expect(t.category(id(t, "Pets"))?.parentID == nil, "a top-level Pets")
    }

    /// Renaming keeps what's filed under it, and a top-level rename carries to its group's name inside it. Changing
    /// only the capitals is a rename too.
    func renames() throws {
        var d = allowed()
        let coffee = id(d, "Food › Coffee")
        let before = d
        let r = try call(&d, ["action": "rename", "category": "Food › Coffee", "name": "Cafés"])
        expect(id(d, "Food › Cafés") == coffee && r.text.hasPrefix("Renamed Food › Coffee to Food › Cafés."), r.text)
        invariants(before, d, r)
        var t = allowed()
        _ = try call(&t, ["action": "rename", "category": "Food", "name": "Eating"])
        expect(t.category(id(t, "Eating › Groceries"))?.group == "Eating", "the group carries")
        var u = allowed()
        let ucoffee = id(u, "Food › Coffee")
        _ = try call(&u, ["action": "rename", "category": "Food › Coffee", "name": "coffee"])
        expect(u.category(ucoffee)?.name == "coffee", "capitals only")
    }

    /// Moving takes everything inside it along, and the answer says how many. To the top level, it's its own group.
    func moves() throws {
        var d = allowed()
        let childcare = id(d, "Kids › Childcare")
        let before = d
        let r = try call(&d, ["action": "move", "category": "Kids", "under": "Home"])
        expect(id(d, "Home › Kids › Childcare") == childcare && d.category(childcare)?.group == "Home", "\(d.path(of: childcare))")
        expect(r.text.hasPrefix("Moved Kids to Home › Kids, with the 2 categories inside it."), r.text)
        invariants(before, d, r)
        var t = allowed()
        let r2 = try call(&t, ["action": "move", "category": "Food › Coffee"])
        expect(t.category(id(t, "Coffee"))?.parentID == nil && r2.text.hasPrefix("Moved Food › Coffee to Coffee."), r2.text)
    }

    /// Undo puts each change back as it was.
    func undoTakesItBack() throws {
        for args: [String: Any] in [["action": "add", "category": "Pets"], ["action": "rename", "category": "Fees", "name": "Charges"],
                                    ["action": "move", "category": "Fees › Bank fees", "under": "Utilities"]] {
            let before = allowed()
            var after = before
            _ = try call(&after, args)
            let undo = DataUndo(before: before, after: after)
            expect(after != before && undo.isSafe(on: after) && undo.before == before, "\(args)")
        }
    }

    /// Each refusal says why and changes nothing.
    func refusals() throws {
        var d = allowed()
        if let food = id(d, "Food") { d.addCategory(name: "Travel", under: food) }
        if let tea = d.addCategory(name: "Tea", under: id(d, "Food")) { d.setArchived(tea, true) }
        let cases: [([String: Any], String)] = [
            (["action": "merge", "category": "Food › Coffee", "into": "Food › Takeout"], AssistantTools.mergeStaysOnScreen),
            (["action": "delete", "category": "Food › Coffee"], AssistantTools.removeStaysOnScreen),
            (["action": "archive", "category": "Food › Coffee"], AssistantTools.removeStaysOnScreen),
            (["action": "split", "category": "Food"], "should be add, rename or move"),
            (["category": "Food"], "should be add, rename or move"),
            (["action": 3, "category": "Food"], "`action` should be text"),
            (["action": "add"], "needs the new category's name"),
            (["action": "add", "category": "Groceries", "under": "Food"], "Food already has Groceries"),
            (["action": "add", "category": "food"], "There's already a group called Food"),
            (["action": "add", "category": "Home › Pets"], "Give the name only"),
            (["action": "add", "category": "Tea", "under": "Food"], "It's archived"),
            (["action": "add", "category": "Usage", "under": "Food › Groceries › Nowhere"], "isn't a category the app has"),
            (["action": "rename", "category": "Food › Coffee"], "`name` needs the new name"),
            (["action": "rename", "category": "Food › Coffee", "name": "Takeout"], "Food already has Takeout"),
            (["action": "rename", "category": "Food › Coffee", "name": "Coffee"], "already called that"),
            (["action": "rename", "category": "Nowhere", "name": "Somewhere"], "isn't a category the app has"),
            (["action": "rename", "category": "Food › Tea", "name": "Chai"], "isn't a category the app has"),
            (["action": "rename", "name": "Somewhere"], "`category` needs the category to change"),
            (["action": "move", "category": "Food", "under": "Food › Groceries"], "Food can't go inside itself"),
            (["action": "move", "category": "Food", "under": "Food"], "Food can't go inside itself"),
            (["action": "move", "category": "Kids", "under": "Food › Groceries"], "more than 3 levels"),
            (["action": "move", "category": "Irregular › Travel", "under": "Food"], "Food already has Travel"),
            (["action": "move", "category": "Food › Coffee", "under": "Food"], "already under Food"),
            (["action": "move", "category": "Food", "under": ""], "already at the top level"),
            (["action": "move", "category": "Food › Coffee", "under": "Nowhere"], "isn't a category the app has")
        ]
        for (args, says) in cases {
            let m = refusal(d, args) ?? "went through"
            expect(m.contains(says) && m.contains("Nothing was changed"), "\(args): \(m)")
        }
        expect(refusal(d, ["action": "merge", "category": "Food › Coffee"]) == AssistantTools.mergeStaysOnScreen, "merge's words exactly")
    }
}

extension ManageCategoryChecks: CheckList {
    static var checks: [Check] {
        [
            ("adds", { try ManageCategoryChecks().adds() }),
            ("renames", { try ManageCategoryChecks().renames() }),
            ("moves", { try ManageCategoryChecks().moves() }),
            ("undoTakesItBack", { try ManageCategoryChecks().undoTakesItBack() }),
            ("refusals", { try ManageCategoryChecks().refusals() }),
        ]
    }
}
