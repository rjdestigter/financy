import Foundation

/// Categories form a tree up to three levels deep: a top-level category (what the Budget calls a group),
/// the categories inside it, and optionally ones inside those, e.g. Utilities › Electricity › Usage.
/// The order of `categories` is the order they're shown in, among siblings.
extension AppData {
    public static let maxCategoryDepth = 3

    // MARK: Reading the tree

    public func children(of id: UUID?) -> [Category] { categories.filter { $0.parentID == id } }
    public var topCategories: [Category] { children(of: nil) }

    /// 1 at the top level.
    public func depth(of id: UUID) -> Int {
        var d = 1, cur = category(id)?.parentID
        var seen = Set<UUID>()
        while let p = cur, seen.insert(p).inserted, let c = category(p) { d += 1; cur = c.parentID }
        return d
    }

    /// Levels in this category's branch, counting itself: 1 when nothing is inside it.
    public func height(of id: UUID) -> Int {
        1 + (children(of: id).map { height(of: $0.id) }.max() ?? 0)
    }

    public func descendants(of id: UUID) -> [Category] {
        children(of: id).flatMap { [$0] + descendants(of: $0.id) }
    }

    public func root(of id: UUID) -> Category? {
        var c = category(id)
        var seen = Set<UUID>()
        while let p = c?.parentID, seen.insert(p).inserted, let parent = category(p) { c = parent }
        return c
    }

    /// e.g. "Utilities › Electricity › Usage".
    public func path(of id: UUID?) -> String {
        guard let id, let c = category(id) else { return "" }
        var names = [c.name], cur = c.parentID
        var seen = Set<UUID>()
        while let p = cur, seen.insert(p).inserted, let parent = category(p) { names.insert(parent.name, at: 0); cur = parent.parentID }
        return names.joined(separator: " › ")
    }

    /// Depth-first, in display order.
    public func categoriesInTreeOrder(includeArchived: Bool = true) -> [(category: Category, depth: Int)] {
        func walk(_ parent: UUID?, _ d: Int) -> [(Category, Int)] {
            children(of: parent).flatMap { c -> [(Category, Int)] in
                guard includeArchived || !c.isArchived else { return [] }
                return [(c, d)] + walk(c.id, d + 1)
            }
        }
        return walk(nil, 1).map { (category: $0.0, depth: $0.1) }
    }

    /// The categories a list can usefully be narrowed to, in tree order, from how many things are filed under each: those
    /// holding something, less one that only holds another with the same things. `keeping` is always listed.
    func categoriesHolding(_ filed: [UUID: Int], keeping: ItemList.CategoryFilter) -> [Category] {
        func count(_ id: UUID) -> Int { (filed[id] ?? 0) + children(of: id).reduce(0) { $0 + count($1.id) } }
        return categoriesInTreeOrder().map(\.category).filter { c in
            if keeping == .only(c.id) { return true }
            let all = count(c.id)
            return all > 0 && !children(of: c.id).contains { count($0.id) == all }
        }
    }

    /// What's filed under a category. A transaction or scheduled item counts once, whether it's filed there itself or
    /// only some of its lines are (a receipt's items, a bill's charges).
    public struct CategoryUsage: Sendable {
        public var transactions = 0, rules = 0, payeeRules = 0, items = 0
        public var total: Int { transactions + rules + payeeRules + items }
    }

    public func usage(of id: UUID) -> CategoryUsage {
        func files(_ lines: [LineItem]?) -> Bool { lines?.contains { $0.categoryID == id } ?? false }
        return CategoryUsage(
            transactions: transactions.filter { $0.categoryID == id || files($0.lines) }.count,
            rules: rules.filter { r in
                r.categoryID == id || (r.bill?.lines.contains { $0.categoryID == id } ?? false)
                    || (r.bills?.contains { files($0.lines) } ?? false)
            }.count,
            payeeRules: payeeRules.filter { $0.categoryID == id }.count,
            items: catalog.filter { $0.categoryID == id }.count)
    }

    /// Whether `id` (with everything inside it) can go inside `parent` (nil for the top level).
    public func canMove(_ id: UUID, under parent: UUID?) -> Bool {
        guard let parent else { return true }
        if parent == id || descendants(of: id).contains(where: { $0.id == parent }) { return false }
        return depth(of: parent) + height(of: id) <= AppData.maxCategoryDepth
    }

    // MARK: Changing the tree

    /// Copies what's set on each top-level category (its name, colour and kind) to everything inside it.
    public mutating func normalizeCategories() {
        // Anything pointing at a missing parent moves to the top level.
        let ids = Set(categories.map(\.id))
        for i in categories.indices where categories[i].parentID.map({ !ids.contains($0) }) ?? false {
            categories[i].parentID = nil
        }
        for i in categories.indices {
            guard let r = root(of: categories[i].id) else { continue }
            categories[i].group = r.name
            categories[i].colorKey = r.colorKey
            categories[i].isIrregular = r.isIrregular
            categories[i].isIncome = r.isIncome
        }
    }

    @discardableResult
    public mutating func addCategory(name: String, under parent: UUID?) -> UUID? {
        if let parent, depth(of: parent) >= AppData.maxCategoryDepth { return nil }
        let r = parent.flatMap { root(of: $0) }
        let c = Category(name: name, group: r?.name ?? name, isIrregular: r?.isIrregular ?? false,
                         isIncome: r?.isIncome ?? false, colorKey: r?.colorKey ?? CategoryColors.next(after: categories),
                         parentID: parent)
        // Straight after its last sibling (or its parent), so it shows up where you added it.
        let anchor = parent.map { p in ([p] + descendants(of: p).map(\.id)) }
        if let anchor, let last = categories.lastIndex(where: { anchor.contains($0.id) }) {
            categories.insert(c, at: last + 1)
        } else {
            categories.append(c)
        }
        normalizeCategories()
        return c.id
    }

    /// Why a new category can't be called `name` inside the group `parent` (nil for a group of its own): nothing
    /// typed, or a category in that group already has the name. Nil when it can.
    public func newCategoryProblem(_ name: String, under parent: UUID?) -> String? {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return "Give it a name." }
        func same(_ c: Category) -> Bool { c.name.caseInsensitiveCompare(typed) == .orderedSame }
        func archived(_ c: Category) -> String { c.isArchived ? " It's archived: bring it back in Settings › Categories." : "" }
        guard let parent else {
            return topCategories.first(where: same).map { "There's already a group called \($0.name).\(archived($0))" }
        }
        guard let group = category(parent) else { return "That group isn't there any more." }
        if depth(of: parent) >= AppData.maxCategoryDepth { return "\(group.name) can't hold any more levels." }
        if same(group) { return "That's the name of the group itself." }
        return descendants(of: parent).first(where: same).map { "\(group.name) already has \($0.name).\(archived($0))" }
    }

    /// Why `id` can't be called `name` where it is: as for a new one there, leaving itself out. Nil when it can.
    public func renameCategoryProblem(_ id: UUID, to name: String) -> String? {
        guard let c = category(id) else { return "That category isn't there any more." }
        return withoutName(id).newCategoryProblem(name, under: c.parentID)
    }

    /// Why `id` (with everything inside it) can't go inside `parent` (nil for the top level): inside itself, more
    /// levels than allowed, or its name already used there. Nil when it can.
    public func moveCategoryProblem(_ id: UUID, under parent: UUID?) -> String? {
        guard let c = category(id) else { return "That category isn't there any more." }
        if let parent, parent == id || descendants(of: id).contains(where: { $0.id == parent }) {
            return "\(c.name) can't go inside itself."
        }
        guard canMove(id, under: parent) else {
            return "That would make more than \(AppData.maxCategoryDepth) levels, like Utilities › Electricity › Usage."
        }
        return withoutName(id).newCategoryProblem(c.name, under: parent)
    }

    /// The data with `id`'s name blanked, so a check of names in its group doesn't find the category itself.
    private func withoutName(_ id: UUID) -> AppData {
        var copy = self
        if let i = copy.categories.firstIndex(where: { $0.id == id }) { copy.categories[i].name = "" }
        return copy
    }

    /// Adds a category, from the Budget screen, with its plan from `month` on when `plan` is more than nothing, as one
    /// change. The plan goes through `setBasePlan`, so months before it plan nothing and a day-to-day category stays
    /// day to day. Nil, changing nothing, when `newCategoryProblem` refuses the name or the plan is less than nothing.
    @discardableResult
    public mutating func addCategory(_ name: String, under parent: UUID?, plan: Cents, from month: Day) -> UUID? {
        guard plan >= 0, newCategoryProblem(name, under: parent) == nil,
              let id = addCategory(name: name.trimmingCharacters(in: .whitespacesAndNewlines), under: parent) else { return nil }
        if plan > 0 { setBasePlan(id, to: plan, month: month, onlyThisMonth: false) }
        return id
    }

    public mutating func moveCategory(_ id: UUID, under parent: UUID?) {
        guard canMove(id, under: parent), let i = categories.firstIndex(where: { $0.id == id }) else { return }
        var c = categories.remove(at: i)
        c.parentID = parent
        let siblings = Set(children(of: parent).map(\.id))
        if let last = categories.lastIndex(where: { siblings.contains($0.id) }) { categories.insert(c, at: last + 1) }
        else { categories.append(c) }
        normalizeCategories()
    }

    /// Swaps with the sibling before (-1) or after (+1).
    public mutating func reorderCategory(_ id: UUID, by step: Int) {
        guard let c = category(id) else { return }
        let sibs = children(of: c.parentID)
        guard let k = sibs.firstIndex(where: { $0.id == id }), sibs.indices.contains(k + step),
              let a = categories.firstIndex(where: { $0.id == id }),
              let b = categories.firstIndex(where: { $0.id == sibs[k + step].id }) else { return }
        categories.swapAt(a, b)
    }

    /// Moves everything filed under `from` to `into`, adds its budget there, and removes it.
    /// Categories inside `from` move into `into` where they fit, otherwise next to it.
    public mutating func mergeCategory(_ from: UUID, into: UUID) {
        guard from != into, let src = category(from), category(into) != nil,
              !descendants(of: from).contains(where: { $0.id == into }) else { return }
        refile(from: from, into: into)
        if let j = categories.firstIndex(where: { $0.id == into }) {
            categories[j] = addingPlans(of: src, to: categories[j])
            if categories[j].role == nil { categories[j].role = src.role }
        }
        moveBudgetBook(from: from, into: into)
        for child in children(of: from) {
            let target = canMove(child.id, under: into) ? into : category(into)?.parentID
            if let k = categories.firstIndex(where: { $0.id == child.id }) { categories[k].parentID = target }
        }
        categories.removeAll { $0.id == from }
        normalizeCategories()
    }

    /// `dst` with `src`'s plans added, month by month: every month, past ones included, plans what the two planned
    /// then, so a closed month's figures stay as they were.
    private func addingPlans(of src: Category, to dst: Category) -> Category {
        var c = dst
        // Months planned on their own add up too, each on top of the other's plan for that month.
        let keys = Set((src.monthPlans ?? [:]).keys).union((dst.monthPlans ?? [:]).keys)
        var plans: [String: Cents] = [:]
        for k in keys {
            let parts = k.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2 else { continue }
            let m = Day(parts[0], parts[1], 1)
            plans[k] = basePlan(src, in: m) + basePlan(dst, in: m)
        }
        c.monthPlans = plans.isEmpty ? nil : plans
        // The plan in place changes in every month either one's did; each month gets the two plans it had added up.
        let starts = Set([src, dst].flatMap { ($0.planSince.map { [$0] } ?? []) + ($0.planHistory ?? [:]).keys })
        var steps: [(key: String, plan: Cents)] = []
        for k in starts.union([Category.fromTheStart]).sorted() {
            let plan = standingPlan(src, key: k) + standingPlan(dst, key: k)
            if steps.last?.plan != plan { steps.append((k, plan)) }
        }
        c.monthlyBudget = src.monthlyBudget + dst.monthlyBudget
        let history = Dictionary(uniqueKeysWithValues: steps.dropLast())
        c.planHistory = history.isEmpty ? nil : history
        c.planSince = history.isEmpty ? nil : steps.last?.key
        return c
    }

    /// Files everything that's under `from` (what `usage(of:)` counts) under `into`.
    private mutating func refile(from: UUID, into: UUID) {
        func move(_ lines: inout [LineItem]) {
            for k in lines.indices where lines[k].categoryID == from { lines[k].categoryID = into }
        }
        for i in transactions.indices {
            if transactions[i].categoryID == from { transactions[i].categoryID = into }
            if var lines = transactions[i].lines { move(&lines); transactions[i].lines = lines }
        }
        for i in rules.indices {
            if rules[i].categoryID == from { rules[i].categoryID = into }
            if var bill = rules[i].bill {
                for k in bill.lines.indices where bill.lines[k].categoryID == from { bill.lines[k].categoryID = into }
                rules[i].bill = bill
            }
            if var bills = rules[i].bills {
                for k in bills.indices { move(&bills[k].lines) }
                rules[i].bills = bills
            }
        }
        for i in payeeRules.indices where payeeRules[i].categoryID == from { payeeRules[i].categoryID = into }
        if var list = items {
            for i in list.indices where list[i].categoryID == from { list[i].categoryID = into }
            items = list
        }
    }

    /// Only for a category nothing is filed under and with nothing inside it.
    public func canDeleteCategory(_ id: UUID) -> Bool {
        usage(of: id).total == 0 && children(of: id).isEmpty && category(id)?.role == nil && !budgetMentions(id)
    }

    public mutating func deleteCategory(_ id: UUID) {
        guard canDeleteCategory(id) else { return }
        categories.removeAll { $0.id == id }
    }

    /// Archiving a category archives everything inside it; restoring one restores the categories above it too.
    public mutating func setArchived(_ id: UUID, _ on: Bool) {
        let ids: Set<UUID>
        if on {
            ids = Set([id] + descendants(of: id).map(\.id))
        } else {
            var up = [id], cur = category(id)?.parentID
            while let p = cur { up.append(p); cur = category(p)?.parentID }
            ids = Set(up)
        }
        for i in categories.indices where ids.contains(categories[i].id) { categories[i].archived = on ? true : nil }
    }

    public mutating func setKind(_ id: UUID, _ kind: CategoryKind) {
        guard let i = categories.firstIndex(where: { $0.id == id }) else { return }
        categories[i].isIrregular = kind == .irregular
        categories[i].isIncome = kind == .income
        normalizeCategories()
    }

    // MARK: Migration

    /// Brings data saved by older versions up to date.
    public mutating func migrate() {
        if version < 2 { buildCategoryTree() }
        if version < 3 { addMortgageParts() }
        if version < 4 { makeFoundEstimatesBills() }
        version = AppData.currentVersion
        // Files from before provinces were a setting were all worked out for Alberta.
        if settings.province == nil { settings.province = .alberta }
        splitMortgagePayments()
        migrateRetirementPlan()
        applyPayStatements()
    }

    /// Adds Interest, Principal and Property tax inside Mortgage, which the regular payment is split into. The
    /// payment's part of Mortgage's own budget comes off it: those are planned from the schedule now.
    mutating func addMortgageParts() {
        guard let parent = categoryID(role: .mortgage) else { return }
        var added = false
        for role in [CategoryRole.mortgageInterest, .mortgagePrincipal, .propertyTax] where categoryID(role: role) == nil {
            guard let id = addCategory(name: role.defaultName, under: parent),
                  let i = categories.firstIndex(where: { $0.id == id }) else { continue }
            categories[i].role = role
            added = true
        }
        if added, let m = mortgage, let pay = m.currentPayment?.amount,
           let i = categories.firstIndex(where: { $0.id == parent }) {
            categories[i].monthlyBudget = max(0, categories[i].monthlyBudget - pay)
        }
    }

    /// Version 1 kept a group name on each category. Each group becomes a top-level category: one of its
    /// categories when it has the group's name (Utilities in Utilities), otherwise a new one named after the group.
    mutating func buildCategoryTree() {
        var groups: [String] = []
        for c in categories where !groups.contains(c.group) { groups.append(c.group) }
        for g in groups {
            let members = categories.filter { $0.group == g && $0.parentID == nil }
            guard !members.isEmpty else { continue }
            let rootID: UUID
            if let same = members.first(where: { $0.name.caseInsensitiveCompare(g) == .orderedSame }) {
                rootID = same.id
            } else {
                let first = members[0]
                let root = Category(name: g, group: g, isIrregular: members.allSatisfy(\.isIrregular),
                                    isIncome: members.allSatisfy(\.isIncome), colorKey: first.colorKey)
                let at = categories.firstIndex(where: { $0.id == first.id }) ?? categories.count
                categories.insert(root, at: at)
                rootID = root.id
            }
            for i in categories.indices where categories[i].group == g && categories[i].id != rootID && categories[i].parentID == nil {
                categories[i].parentID = rootID
            }
        }
        for role in CategoryRole.allCases where role.matchesByName {
            if !categories.contains(where: { $0.role == role }),
               let i = categories.firstIndex(where: { $0.name == role.defaultName }) {
                categories[i].role = role
            }
        }
        normalizeCategories()
    }
}

/// Colours a top-level category can have; the keys are the ones `Palette.group` knows.
public enum CategoryColors {
    public static let keys = ["Income", "Mortgage", "Loans", "Home", "Irregular", "Utilities", "Food",
                              "Gifts & donations", "Health", "Subscriptions", "Fees"]

    /// The first colour no top-level category uses yet.
    static func next(after categories: [Category]) -> String {
        let used = Set(categories.filter { $0.parentID == nil }.map(\.colorKey))
        return keys.first { !used.contains($0) } ?? "Fees"
    }
}
