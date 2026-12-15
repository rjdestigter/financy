import SwiftUI
import FinanceCore

/// Import's To review queue: what an import couldn't file, then what your rules filed, a batch at a time, cleared by
/// keyboard or mouse. ↑↓ move (with Shift to pick more), C or Return chooses a category, R leaves it as is (keeping a
/// rule's category), ⌘A picks all, ⌘Z undoes.
struct ReviewQueueView: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScroll) private var scroll
    private let cursorState = State<ReviewCursor>(initialValue: ReviewCursor())
    private var cursor: ReviewCursor { get { cursorState.wrappedValue } nonmutating set { cursorState.wrappedValue = newValue } }
    private let pickingState = State<Bool>(initialValue: false)
    private var picking: Bool { get { pickingState.wrappedValue } nonmutating set { pickingState.wrappedValue = newValue } }
    private let filterState = State<String>(initialValue: "")
    private var filter: String { get { filterState.wrappedValue } nonmutating set { filterState.wrappedValue = newValue } }
    private let highlightState = State<Int>(initialValue: 0)
    private var highlight: Int { get { highlightState.wrappedValue } nonmutating set { highlightState.wrappedValue = newValue } }
    @FocusState private var focus: Field?
    enum Field: Hashable { case queue, filter }

    /// How many matching categories the picker lists at once.
    static let pickerRows = 8
    static let pickerID = "review-picker"

    var body: some View {
        let count = store.data.toReviewCount
        let batch = store.data.reviewBatch
        PageSection(title: "To review", subtitle: subtitle(store.data.toReviewSummary, count: count, shown: batch.count)) {
            if count > 0 { Tag(text: "\(count) left", tone: .warn) }
        } content: {
            // One host for the keys, empty or not, so ⌘Z still takes back the choice that cleared the last row.
            VStack(alignment: .leading, spacing: 0) {
                if batch.isEmpty { caughtUp } else { queue(batch) }
            }
            .focusable()
            .focused($focus, equals: .queue)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { handle($0) }
            .background { if focus == .queue { commandKeys } }
        }
        .onChange(of: cursor.current) { _, id in if let id { scroll?.scrollTo(id) } }
        .onChange(of: picking) { _, open in if open { scroll?.scrollTo(Self.pickerID) } }
        .onAppear { takeFocus(batch.map(\.id)) }
        .onChange(of: store.focusReview) { _, _ in takeFocus(batch.map(\.id)) }
        .onChange(of: batch.map(\.id)) { old, new in
            var c = cursor
            c.settle(from: old, to: new)
            cursor = c
            if new.isEmpty { closePicker() }
        }
    }

    func subtitle(_ what: String?, count: Int, shown: Int) -> String? {
        guard let what else { return nil }
        return count > shown ? what + " Showing \(shown) of \(count): the next ones come up as you clear these." : what
    }

    var caughtUp: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.acc)
            Text("All caught up. What your next import brings in shows up here.").font(Typo.body).foregroundStyle(Palette.mute)
        }
        .padding(.vertical, 6)
    }

    func queue(_ batch: [FinanceCore.Transaction]) -> some View {
        let receipts = store.data.receiptsToSplit(batch)
        let firstByRule = batch.firstIndex(where: \.isFiledByRuleToReview)
        return VStack(alignment: .leading, spacing: 10) {
            keyHints(receipts)
            VStack(spacing: 0) {
                ForEach(Array(batch.enumerated()), id: \.element.id) { i, t in
                    if i == firstByRule { filedByRulesHeader.padding(.top, i > 0 ? 18 : 0) }
                    row(t, receipt: receipts[t.id]).separated(i > 0 && i != firstByRule).id(t.id)
                    if picking, cursor.current == t.id { picker.padding(.vertical, 8).id(Self.pickerID) }
                }
            }
        }
    }

    func keyHints(_ receipts: [UUID: StoredReceipt]) -> some View {
        HStack(spacing: 14) {
            hint("↑ ↓", "move")
            hint("C", "choose a category")
            // Only while a row it would act on has a receipt that fits.
            if cursor.targets.contains(where: { receipts[$0] != nil }) { hint("S", "split with receipt") }
            hint("R", rowsFiledByRules ? "looks right" : "leave as is")
            hint("⌘A", "select all")
            hint("⌘Z", "undo")
        }
        .accessibilityElement(children: .combine)
    }

    /// Every row a choice would act on was filed by a rule, so R keeps the rule's category.
    var rowsFiledByRules: Bool {
        let picked = store.data.reviewBatch.filter { cursor.targets.contains($0.id) }
        return !picked.isEmpty && picked.allSatisfy(\.isFiledByRuleToReview)
    }

    /// Above what your rules filed: how many, and a button that keeps them all as filed.
    var filedByRulesHeader: some View {
        let n = store.data.filedByRulesToReview
        return HStack(spacing: 10) {
            Text("Filed by your rules (\(n))").font(Typo.secondaryMedium).foregroundStyle(Palette.ink)
            Spacer()
            Button(n == 1 ? "Looks right" : "All look right") { store.keepFiledByRules() }
                .help("Keeps \(n == 1 ? "it" : "all \(n)") under the category your rules gave, and takes "
                      + "\(n == 1 ? "it" : "them") off this list.")
        }
        .padding(.bottom, 6)
    }

    func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: 5) {
            Text(key).font(Typo.label.monospaced()).foregroundStyle(Palette.ink)
                .padding(.horizontal, 5).padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.field))
            Text(what).font(Typo.label).foregroundStyle(Palette.mute)
        }
    }

    func row(_ t: FinanceCore.Transaction, receipt: StoredReceipt?) -> some View {
        let picked = cursor.selected.contains(t.id)
        let byRule = t.isFiledByRuleToReview
        return HStack(spacing: 14) {
            Text(t.date.short).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                .frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.payee).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                Text(store.accountName(t.accountID) + (byRule ? " · filed by your rule" : ""))
                    .font(Typo.secondary).foregroundStyle(Palette.faint)
            }
            Spacer(minLength: 12)
            MoneyText(cents: t.amount, sign: true).frame(width: 96, alignment: .trailing)
            if let r = receipt {
                Button { review([t.id], as: .splitWithReceipt) } label: { Label("Split with receipt", systemImage: "receipt") }
                    .help("You have a receipt for this purchase (\(r.receipt.store), \(monthDay(r.receipt.date))). Files each item on it "
                          + "under its own category, instead of the whole amount under one. Press S.")
            }
            if byRule, t.isSplit {
                // Its lines carry the categories (a receipt matched it), so they're changed in the sheet.
                Tag(text: "Split, \(t.lines?.count ?? 0) lines", tone: .accent)
                Button("Change…") { store.edit(t.id) }.buttonStyle(.borderless).tint(Palette.acc).font(Typo.secondaryMedium)
            } else if byRule {
                Tag(text: t.isTransfer ? "Transfer" : store.categoryName(t.categoryID), tone: .accent)
                CategoryMenu(transactionID: t.id, label: "Change…") { cat, transfer in
                    review([t.id], as: Self.choice(cat, transfer: transfer))
                }
            } else {
                CategoryMenu(transactionID: t.id, label: "File as…") { cat, transfer in
                    review([t.id], as: Self.choice(cat, transfer: transfer))
                }
                CategoryMenu(transactionID: t.id, label: "File all like this…") { cat, transfer in
                    fileAll(like: t, category: cat, transfer: transfer)
                }
            }
        }
        .rowChrome(selected: picked, minHeight: 46)
        .overlay(alignment: .leading) {
            if cursor.current == t.id {
                RoundedRectangle(cornerRadius: 1.5).fill(Palette.acc).frame(width: 3).padding(.vertical, 8).offset(x: -Metrics.rowBleed)
            }
        }
        .onTapGesture {
            cursor = ReviewCursor(current: t.id, selected: [t.id])
            closePicker()
            focus = .queue
        }
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    // MARK: - Keyboard

    /// The batch's rows as they are when a key lands, not as they were drawn.
    var rows: [UUID] { store.data.reviewBatch.map(\.id) }

    func handle(_ press: KeyPress) -> KeyPress.Result {
        let rows = rows
        guard focus == .queue, !picking, !rows.isEmpty else { return .ignored }
        let shift = press.modifiers.contains(.shift), command = press.modifiers.contains(.command)
        var c = cursor
        if c.current.map({ !rows.contains($0) }) ?? true { c = ReviewCursor(current: rows[0], selected: [rows[0]]) }
        switch press.key {
        case .downArrow: c.apply(shift ? .extendDown : .down, in: rows)
        case .upArrow: c.apply(shift ? .extendUp : .up, in: rows)
        case .return: choose(targets(c, rows))
        default:
            guard !command else { return .ignored }
            switch press.characters.lowercased() {
            case "c": choose(targets(c, rows))
            case "r": review(targets(c, rows), as: .leaveAsIs)
            case "s": review(targets(c, rows), as: .splitWithReceipt)
            default: return .ignored
            }
        }
        cursor = c
        return .handled
    }

    /// ⌘A and ⌘Z as the window's own shortcuts, which it tries before the Edit menu's, only while the queue has the
    /// keyboard: a field elsewhere on the page keeps its own.
    var commandKeys: some View {
        ZStack {
            Button("Select all") { selectAll() }.keyboardShortcut("a", modifiers: .command)
            Button("Undo") { store.undoAction?() }.keyboardShortcut("z", modifiers: .command).disabled(store.undoAction == nil)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    func selectAll() {
        guard !picking else { return }
        var c = cursor
        c.apply(.selectAll, in: rows)
        cursor = c
    }

    func targets(_ c: ReviewCursor, _ rows: [UUID]) -> Set<UUID> { c.targets.intersection(rows) }

    func takeFocus(_ rows: [UUID]) {
        store.focusReview = false
        guard let first = rows.first else { return }
        if cursor.current.map({ !rows.contains($0) }) ?? true { cursor = ReviewCursor(current: first, selected: [first]) }
        focus = .queue
    }

    // MARK: - Category picker

    struct Option: Identifiable {
        var id: String
        var section: String?
        var label: String
        var choice: ReviewChoice
    }

    var options: [Option] {
        let transfer = Option(id: "transfer", section: nil, label: "Transfer between my accounts", choice: .transfer)
        return [transfer] + store.categorySections().flatMap { s in
            s.choices.map { Option(id: $0.id.uuidString, section: s.title, label: $0.label, choice: .category($0.id)) }
        }
    }

    /// Every word typed is somewhere in the category's name or its group's, ignoring case and accents.
    var matches: [Option] {
        let words = filter.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return options }
        return options.filter { o in
            let text = "\(o.section ?? "") \(o.label)"
            return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    var picker: some View {
        let found = matches
        // A window of `pickerRows` that follows the highlight, so ↓ reaches every match.
        let start = max(0, min(highlight - Self.pickerRows + 1, found.count - Self.pickerRows))
        let shown = Array(found.enumerated().dropFirst(start).prefix(Self.pickerRows))
        let count = targets(cursor, rows).count
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(count == 1 ? "File it as" : "File these \(count) as").font(Typo.secondaryMedium).foregroundStyle(Palette.ink)
                Spacer()
                Text("Return files it · Esc closes").font(Typo.label).foregroundStyle(Palette.faint)
            }
            TextField("Type to find a category", text: filterState.projectedValue)
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .filter)
                .onChange(of: filter) { _, _ in highlight = 0 }
                .onKeyPress(.downArrow) { highlight = min(highlight + 1, max(found.count - 1, 0)); return .handled }
                .onKeyPress(.upArrow) { highlight = max(highlight - 1, 0); return .handled }
                .onKeyPress(.escape) { closePicker(); return .handled }
                .onSubmit { if found.indices.contains(highlight) { pick(found[highlight]) } }
            if shown.isEmpty {
                Text("No category has “\(filter)” in its name.").font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            VStack(spacing: 0) {
                ForEach(shown, id: \.element.id) { i, o in
                    HStack(spacing: 8) {
                        Text(o.label).font(Typo.body).foregroundStyle(Palette.ink)
                        if let s = o.section, s != o.label { Text(s).font(Typo.secondary).foregroundStyle(Palette.faint) }
                        Spacer()
                    }
                    .padding(.horizontal, 8).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 5).fill(i == highlight ? Palette.accSoft : .clear))
                    .contentShape(Rectangle())
                    .onTapGesture { pick(o) }
                }
            }
            if found.count > shown.count {
                Text("\(start + 1)–\(start + shown.count) of \(found.count): ↓ shows more, or keep typing to narrow it down.")
                    .font(Typo.label).foregroundStyle(Palette.faint)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.side))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
    }

    /// C or Return: the category picker, or the sheet for a rule-filed split on its own, whose lines carry its categories.
    func choose(_ ids: Set<UUID>) {
        if ids.count == 1, let t = store.data.transactions.first(where: { ids.contains($0.id) }), t.isFiledByRuleToReview, t.isSplit {
            store.edit(t.id)
        } else {
            openPicker()
        }
    }

    func openPicker() {
        filter = ""
        highlight = 0
        picking = true
        DispatchQueue.main.async { focus = .filter }
    }

    func closePicker() {
        guard picking else { return }
        picking = false
        // Once the picker's field has gone, or the keyboard goes with it.
        DispatchQueue.main.async { focus = .queue }
    }

    func pick(_ o: Option) {
        let ids = targets(cursor, rows)
        closePicker()
        review(ids, as: o.choice)
    }

    func review(_ ids: Set<UUID>, as choice: ReviewChoice) { store.review(ids, as: choice) }

    static func choice(_ category: UUID?, transfer: Bool) -> ReviewChoice {
        if transfer { return .transfer }
        return category.map { .category($0) } ?? .leaveAsIs
    }

    /// Makes a rule from the payee's first two words, then files every match waiting, with Undo.
    func fileAll(like t: FinanceCore.Transaction, category: UUID?, transfer: Bool) {
        let rule = PayeeRule(like: t.payee, categoryID: category, isTransfer: transfer)
        let before = store.data
        var n = 0
        store.change { n = $0.addPayeeRule(rule) }
        let filed = "Filed \(n) transaction\(n == 1 ? "" : "s") containing “\(rule.contains[0])”."
        store.notify(filed + " Future imports follow the same rule; you can change it under Rules.", undoingTo: before)
    }
}
