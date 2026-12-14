import Foundation

// manage_category: "add Pets under Home", "rename Coffee to Cafés", "move Gym into Health". It changes the category
// tree as Settings › Categories and the Budget's add do (`addCategory`, `moveCategory`, a rename), with the checks the
// screen makes on a new name applied to a rename and a move too. Merging, archiving and deleting stay on the screen.

extension AssistantTools {
    /// What a merge request is told: it removes a category, so it stays with a person at the screen.
    public static let mergeStaysOnScreen = "Merging stays in Settings › Categories. Nothing was changed."
    /// What an archive or delete request is told.
    public static let removeStaysOnScreen = "Archiving and deleting stay in Settings › Categories. Nothing was changed."

    nonisolated(unsafe) static let categoryTool: [String: Any] = [
        "name": "manage_category",
        "description": "Adds a category, renames one, or moves one (with everything inside it) into another or to the top level, as Settings › Categories does. What's filed under a category, its plans and its rules stay with it. Up to \(AppData.maxCategoryDepth) levels, like Utilities › Electricity › Usage, and no two categories in a group share a name. Merging, archiving and deleting stay in Settings › Categories. \(undoAndSwitch)",
        "inputSchema": ["type": "object", "required": ["action", "category"],
                        "properties": [
                            "action": ["type": "string", "enum": ["add", "rename", "move"]],
                            "category": ["type": "string", "description": "The category acted on, as a path from get_finance_context, e.g. \"Food › Coffee\". For add, the new one's name only."],
                            "name": ["type": "string", "description": "For rename: the new name."],
                            "under": ["type": "string", "description": "For add and move: the category it goes inside, by path. Left out or empty: the top level, a group of its own."]]]
    ]
}

extension AppData {
    mutating func assistantManageCategory(_ args: [String: Any], today: Day) throws -> AssistantResult {
        do { return try manageCategory(args, today: today) } catch let e as AssistantError { throw e.nothingChanged }
    }

    private mutating func manageCategory(_ args: [String: Any], today: Day) throws -> AssistantResult {
        let action = try AppData.assistantText(args["action"], "action")?.lowercased() ?? ""
        switch action {
        case "add": return try assistantAddCategory(args, today: today)
        case "rename": return try assistantRenameCategory(args)
        case "move": return try assistantMoveCategory(args)
        case "merge": throw AssistantError(AssistantTools.mergeStaysOnScreen)
        case "archive", "delete", "remove": throw AssistantError(AssistantTools.removeStaysOnScreen)
        default: throw AssistantError("`action` should be add, rename or move.")
        }
    }

    /// A category's new name: text, without the › that separates a path's parts.
    private static func assistantCategoryName(_ value: Any?, _ field: String, _ missing: String) throws -> String {
        guard let name = try assistantText(value, field) else { throw AssistantError(missing) }
        guard !name.contains("›"), !name.contains(">") else {
            throw AssistantError("`\(field)` “\(name)” has › in it. Give the name only; the group it goes in is `under`.")
        }
        return name
    }

    /// Where it goes: `under`'s category, or nil for the top level when it's left out or empty.
    private func assistantUnder(_ args: [String: Any]) throws -> UUID? {
        try assistantCategory(args["under"], "under")
    }

    private func assistantNamed(_ args: [String: Any]) throws -> UUID {
        guard let id = try assistantCategory(args["category"], "category") else {
            throw AssistantError("`category` needs the category to change, as a path from get_finance_context.")
        }
        return id
    }

    /// "under Home", or "at the top level".
    private func whereText(_ parent: UUID?) -> String { parent.map { "under \(path(of: $0))" } ?? "at the top level" }

    private mutating func assistantAddCategory(_ args: [String: Any], today: Day) throws -> AssistantResult {
        let name = try AppData.assistantCategoryName(args["category"], "category", "`category` needs the new category's name.")
        let parent = try assistantUnder(args)
        if let problem = newCategoryProblem(name, under: parent) { throw AssistantError(problem) }
        guard let id = addCategory(name, under: parent, plan: 0, from: today.firstOfMonth) else {
            throw AssistantError("\(name) couldn't be added \(whereText(parent)).")
        }
        let p = path(of: id)
        return AssistantResult(text: "Added the category \(p) \(whereText(parent)). It has no plan yet; the Budget sets one.",
                               banner: "added the category \(p).")
    }

    private mutating func assistantRenameCategory(_ args: [String: Any]) throws -> AssistantResult {
        let id = try assistantNamed(args)
        let name = try AppData.assistantCategoryName(args["name"], "name", "`name` needs the new name.")
        let was = path(of: id)
        guard category(id)?.name != name else { throw AssistantError("\(was) is already called that.") }
        if let problem = renameCategoryProblem(id, to: name) { throw AssistantError(problem) }
        guard let i = categories.firstIndex(where: { $0.id == id }) else { throw AssistantError("That category isn't there any more.") }
        categories[i].name = name
        normalizeCategories()
        let now = path(of: id)
        return AssistantResult(text: "Renamed \(was) to \(now). What's filed under it stays with it.",
                               banner: "renamed \(was) to \(now).")
    }

    private mutating func assistantMoveCategory(_ args: [String: Any]) throws -> AssistantResult {
        let id = try assistantNamed(args)
        let parent = try assistantUnder(args)
        let was = path(of: id)
        guard category(id)?.parentID != parent else { throw AssistantError("\(was) is already \(whereText(parent)).") }
        if let problem = moveCategoryProblem(id, under: parent) { throw AssistantError(problem) }
        let inside = descendants(of: id).count
        moveCategory(id, under: parent)
        guard category(id)?.parentID == parent else { throw AssistantError("\(was) couldn't be moved \(whereText(parent)).") }
        let now = path(of: id)
        let with = inside == 0 ? "" : ", with the \(inside) categor\(inside == 1 ? "y" : "ies") inside it"
        return AssistantResult(text: "Moved \(was) to \(now)\(with). What's filed under it stays with it.",
                               banner: "moved \(was) to \(now).")
    }
}
