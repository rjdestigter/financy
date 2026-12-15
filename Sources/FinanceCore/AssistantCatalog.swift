import Foundation

// The item catalogue for an assistant: list_items to see it, and rename_item, merge_items, delete_item, add_written_as
// and remove_written_as to keep it tidy. Each change is one the app's Items screen makes, with Undo in the banner, and
// needs the acting switch. list_items shows names and how many lines use each, no amounts, as get_finance_context does.

extension AssistantTools {
    nonisolated(unsafe) static let itemField: [String: Any] = ["type": "string", "description": "The item's name, or a way it's written, as list_items gives it."]

    nonisolated(unsafe) static let catalogTools: [[String: Any]] = [
        ["name": "list_items",
         "description": "The item catalogue: each item's name, category, unit, how it's written on receipts (writtenAs), and how many transaction lines use it (uses). No amounts. `query` narrows it to items whose name or writtenAs contains the text.",
         "inputSchema": ["type": "object", "properties": ["query": ["type": "string"]]],
         "annotations": ["readOnlyHint": true]],
        ["name": "rename_item",
         "description": "Renames a catalogue item. With renameLines, past transaction lines linked to it take the new name too; without, they keep their own names. A name another item has is refused: use merge_items. \(undoAndSwitch)",
         "inputSchema": ["type": "object", "required": ["item", "newName"],
                         "properties": ["item": itemField, "newName": ["type": "string"],
                                        "renameLines": ["type": "boolean", "description": "Also rename the lines linked to it. Default false."]]]],
        ["name": "merge_items",
         "description": "Merges one catalogue item into another: its lines link to the one kept, and its name and writtenAs become ways the kept one is written. With renameLines, those lines take the kept item's name. \(undoAndSwitch)",
         "inputSchema": ["type": "object", "required": ["item", "into"],
                         "properties": ["item": ["type": "string", "description": "The item that goes."], "into": ["type": "string", "description": "The item kept."],
                                        "renameLines": ["type": "boolean", "description": "Give the moved lines the kept item's name. Default false."]]]],
        ["name": "delete_item",
         "description": "Deletes a catalogue item. Only one no line uses, unless reassignTo names another item for its lines first; otherwise it's refused, saying how many lines use it. \(undoAndSwitch)",
         "inputSchema": ["type": "object", "required": ["item"],
                         "properties": ["item": itemField,
                                        "reassignTo": ["type": "string", "description": "Another item its lines link to before it goes."]]]],
        ["name": "add_written_as",
         "description": "Adds a way an item is written on receipts, e.g. \"KS MLK 2% 4L\", so receipt lines printed that way link to it; lines already written that way and not linked link now. If another item has that writing, it moves, and the answer says so. \(undoAndSwitch)",
         "inputSchema": ["type": "object", "required": ["item", "text"],
                         "properties": ["item": itemField, "text": ["type": "string", "description": "As printed."]]]],
        ["name": "remove_written_as",
         "description": "Takes a way of writing off an item, so receipt lines printed that way no longer link to it. Lines already linked stay linked. The item's own name can't be taken off (rename_item). \(undoAndSwitch)",
         "inputSchema": ["type": "object", "required": ["item", "text"],
                         "properties": ["item": itemField, "text": ["type": "string"]]]]
    ]
}

extension AppData {
    func assistantItems(_ args: [String: Any]) -> String {
        let q = (args["query"] as? String).map(Catalog.key) ?? ""
        let list = catalog.filter { c in q.isEmpty || ([c.name] + c.aliases).contains { Catalog.key($0).contains(q) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        var uses: [UUID: Int] = [:]
        for t in transactions { for l in t.lines ?? [] { if let id = l.itemID { uses[id, default: 0] += 1 } } }
        return AppData.json(["items": list.map { c -> [String: Any] in
            var o: [String: Any] = ["name": c.name, "writtenAs": c.aliases, "uses": uses[c.id] ?? 0]
            if let cat = c.categoryID { o["category"] = path(of: cat) }
            if let u = c.unit { o["unit"] = u }
            return o
        }] as [String: Any])
    }

    func assistantItem(_ value: Any?, _ field: String) throws -> CatalogItem {
        guard let text = try AppData.assistantText(value, field) else { throw AssistantError("It needs `\(field)`, an item's name.") }
        guard let c = item(matching: text) else { throw AssistantError("No catalogue item is called or written “\(text)”. list_items lists them.") }
        return c
    }

    mutating func assistantCatalogChange(_ tool: String, _ args: [String: Any]) throws -> AssistantResult {
        do { return try catalogChange(tool, args) } catch let e as AssistantError { throw e.nothingChanged }
    }

    /// Gives every line linked to an item the item's name, or only the lines in `only`. Returns how many changed.
    mutating func renameLines(of id: UUID, only: Set<UUID>? = nil) -> Int {
        guard let name = item(id)?.name else { return 0 }
        func takes(_ l: LineItem) -> Bool { l.itemID == id && l.name != name && (only?.contains(l.id) ?? true) }
        var n = 0
        for i in transactions.indices {
            guard var ls = transactions[i].lines, ls.contains(where: takes) else { continue }
            for k in ls.indices where takes(ls[k]) { ls[k].name = name; n += 1 }
            transactions[i].lines = ls
        }
        return n
    }

    /// The ids of the lines linked to an item.
    func lineIDs(of id: UUID) -> Set<UUID> {
        Set(transactions.flatMap { ($0.lines ?? []).filter { $0.itemID == id }.map(\.id) })
    }

    private mutating func catalogChange(_ tool: String, _ args: [String: Any]) throws -> AssistantResult {
        let c = try assistantItem(args["item"], "item")
        let lines = try AppData.assistantFlag(args["renameLines"], "renameLines") ?? false
        func plural(_ n: Int, _ w: String) -> String { "\(n) \(w)\(n == 1 ? "" : "s")" }
        switch tool {
        case "rename_item":
            guard let n = try AppData.assistantText(args["newName"], "newName") else { throw AssistantError("It needs `newName`.") }
            if let other = item(matching: n), other.id != c.id {
                throw AssistantError("“\(other.name)” is another item already. To make them one, use merge_items.")
            }
            // Already called that, it can still bring its lines' names in line with it.
            if n != c.name { updateItem(c.id) { $0.name = n } }
            let renamed = lines ? renameLines(of: c.id) : 0
            if n == c.name {
                guard renamed > 0 else {
                    return AssistantResult(text: "It's already called “\(n)”" + (lines ? " and its lines have that name" : "") + ". Nothing changed.")
                }
                return AssistantResult(text: "“\(n)” already had that name; \(plural(renamed, "past line")) took it.", banner: "renamed lines to “\(n)”.")
            }
            let uses = itemUses(c.id)
            let text = "Renamed the catalogue item “\(c.name)” to “\(n)”. " + (lines ? "\(plural(renamed, "past line")) took the new name." : "Its \(plural(uses, "line")) keep their own names (renameLines renames them).")
            return AssistantResult(text: text, banner: "renamed the item “\(c.name)” to “\(n)”.")
        case "merge_items":
            let into = try assistantItem(args["into"], "into")
            guard into.id != c.id else { throw AssistantError("`item` and `into` are the same item.") }
            let moving = lineIDs(of: c.id), moved = itemUses(c.id)
            mergeItem(c.id, into: into.id)
            // Only the lines that moved: the kept item's own lines keep the names they have.
            let renamed = lines ? renameLines(of: into.id, only: moving) : 0
            var text = "Merged “\(c.name)” into “\(into.name)”: \(plural(moved, "line")) now link to it, and “\(c.name)”\(c.aliases.isEmpty ? "" : " and its writtenAs") are ways it's written."
            if lines { text += " \(plural(renamed, "line")) took the name “\(into.name)”." }
            return AssistantResult(text: text, banner: "merged the item “\(c.name)” into “\(into.name)”.")
        case "delete_item":
            let uses = itemUses(c.id)
            var text = "Deleted the catalogue item “\(c.name)”."
            if args["reassignTo"] != nil, !(args["reassignTo"] is NSNull) {
                let to = try assistantItem(args["reassignTo"], "reassignTo")
                guard to.id != c.id else { throw AssistantError("`reassignTo` is the item being deleted.") }
                relinkLines { $0 == c.id ? to.id : $0 }
                text += " Its \(plural(uses, "line")) now link to “\(to.name)”."
            } else if uses > 0 {
                throw AssistantError("\(plural(uses, "line")) use “\(c.name)”. Give `reassignTo`, another item for them, or merge it with merge_items.")
            }
            deleteItem(c.id)
            return AssistantResult(text: text, banner: "deleted the item “\(c.name)”.")
        case "add_written_as":
            guard let t = try AppData.assistantText(args["text"], "text") else { throw AssistantError("It needs `text`, as printed.") }
            if Catalog.key(t) == Catalog.key(c.name) || c.aliases.contains(where: { Catalog.key($0) == Catalog.key(t) }) {
                return AssistantResult(text: "“\(c.name)” already matches “\(t)”. Nothing changed.")
            }
            var text = "“\(t)” now links to “\(c.name)”."
            if let other = item(matching: t) {
                guard Catalog.key(other.name) != Catalog.key(t) else {
                    throw AssistantError("“\(t)” is the name of the item “\(other.name)”. To make them one, use merge_items.")
                }
                removeAlias(t, from: other.id)
                text += " It was a way “\(other.name)” is written; it isn't any more. Lines already linked to “\(other.name)” stay so."
            }
            addAlias(t, to: c.id)
            return AssistantResult(text: text, banner: "added “\(t)” to how “\(c.name)” is written.")
        default: // remove_written_as
            guard let t = try AppData.assistantText(args["text"], "text") else { throw AssistantError("It needs `text`.") }
            guard Catalog.key(t) != Catalog.key(c.name) else { throw AssistantError("“\(t)” is the item's name; rename it with rename_item.") }
            guard c.aliases.contains(where: { Catalog.key($0) == Catalog.key(t) }) else {
                throw AssistantError("“\(c.name)” isn't written “\(t)”. Its writtenAs: \(c.aliases.isEmpty ? "none" : c.aliases.joined(separator: ", ")).")
            }
            removeAlias(t, from: c.id)
            return AssistantResult(text: "“\(t)” no longer links to “\(c.name)”. Lines already linked stay so.", banner: "took “\(t)” off how “\(c.name)” is written.")
        }
    }
}
