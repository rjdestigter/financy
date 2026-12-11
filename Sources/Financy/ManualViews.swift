import SwiftUI
import FinanceCore

// MARK: - Drafts

/// A transaction being typed in, marked as paid, or edited, before it's saved.
struct EntryDraft: Identifiable {
    enum Mode {
        case new
        /// Standing in for a scheduled item; `due` is when it was expected.
        case markPaid(name: String, due: Day)
        /// Editing one you typed in, or the filing of an imported one.
        case edit(FinanceCore.Transaction)
    }
    let id = UUID()
    var mode: Mode
    var kind: Manual.Kind
    var accountID: UUID
    var toAccountID: UUID?
    var amount: Cents
    var date: Day
    var payee: String
    var categoryID: UUID?
    var memo: String = ""
    var fulfils: Manual.Fulfilment?
    /// Its parts, when it's split.
    var lines: [LineDraft] = []
    /// Where a transfer was going when it was opened, and its category: a loan payment has one.
    var openedTransfer: (to: UUID?, categoryID: UUID?)?

    /// The category to save. The sheet doesn't show one for a transfer, so a transfer keeps the one it was opened
    /// with while it still goes to the same account. One picked for spending that's now a transfer is left out.
    var filedCategoryID: UUID? {
        guard kind == .transfer, let to = toAccountID else { return categoryID }
        return openedTransfer?.to == to ? openedTransfer?.categoryID : nil
    }

    var editing: FinanceCore.Transaction? { if case .edit(let t) = mode { t } else { nil } }
    /// Imported transactions keep the bank's amount, date and account.
    var isImported: Bool { editing.map { !$0.isManual } ?? false }
}

/// A line being edited. The quantity stays as typed until it's saved.
struct LineDraft: Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var amount: Cents = 0
    var categoryID: UUID?
    var quantityText = ""
    /// The quantity it was opened with, kept to every decimal: the text shows three.
    private var openedQuantity: Double?
    private static let quantityDecimals = 0...3
    var unit = ""
    /// Kept so a bill's line stays tied to its template.
    var billLineID: UUID?
    /// The catalogue item; dropped if the name changes, then found again by name on save.
    var itemID: UUID?
    var itemName: String?

    init(id: UUID = UUID(), name: String = "", amount: Cents = 0, categoryID: UUID? = nil, quantityText: String = "", unit: String = "",
         billLineID: UUID? = nil) {
        self.id = id; self.name = name; self.amount = amount; self.categoryID = categoryID
        self.quantityText = quantityText; self.unit = unit; self.billLineID = billLineID
    }

    init(_ l: LineItem) {
        self.init(id: l.id, name: l.name, amount: l.amount, categoryID: l.categoryID,
                  quantityText: l.quantity.map { FieldNumber.text($0, decimals: Self.quantityDecimals) } ?? "",
                  unit: l.unit ?? "", billLineID: l.billLineID)
        itemID = l.itemID; itemName = l.name; openedQuantity = l.quantity
    }

    var isBlank: Bool { name.trimmingCharacters(in: .whitespaces).isEmpty && amount == 0 }

    var item: LineItem {
        let q = FieldNumber.read(quantityText, opened: openedQuantity, decimals: Self.quantityDecimals)
        let u = unit.trimmingCharacters(in: .whitespaces)
        return LineItem(id: id, name: name.trimmingCharacters(in: .whitespaces), amount: amount, categoryID: categoryID,
                        quantity: q, unit: u.isEmpty ? nil : u, billLineID: billLineID,
                        itemID: Catalog.key(name) == Catalog.key(itemName ?? "") ? itemID : nil)
    }
}

extension EntryDraft {
    /// The lines worth keeping.
    var lineItems: [LineItem] { kind == .transfer ? [] : lines.filter { !$0.isBlank }.map(\.item) }
    var linesTotal: Cents { lines.reduce(0) { $0 + $1.amount } }
}

/// Which account's balance is being corrected.
struct BalanceRequest: Identifiable { let id: UUID }

extension Store {
    func newEntry(account: UUID? = nil) {
        guard let a = account ?? cashFlowAccount ?? mainAccount?.id else { return }
        entry = EntryDraft(mode: .new, kind: .spending, accountID: a, amount: 0, date: today, payee: "")
    }

    /// Opens the sheet to record a scheduled item as paid, with room to change the amount or date.
    func markPaid(_ shown: ProjectedItem) {
        entry = draft(for: shown)
    }

    /// Records scheduled items exactly as scheduled, in one click, with Undo in the banner.
    func confirm(_ shown: [ProjectedItem]) {
        let drafts = shown.compactMap { draft(for: $0) }
        guard !drafts.isEmpty else { return }
        var ids: [UUID] = []
        for d in drafts { ids += save(d) }
        let text: String
        if drafts.count == 1, let d = drafts.first, let it = shown.first {
            let from = d.kind == .income ? "into \(accountName(d.accountID))" : "from \(accountName(d.accountID))"
            text = "Marked \(d.payee) as \(confirmVerb(it)): \(Money.format(d.kind == .income ? d.amount : -d.amount, sign: true)) \(from) \(relativeDayInline(d.date, today: today))."
        } else {
            text = "Marked \(drafts.count) items as happened."
        }
        notify(text) { [weak self] in
            guard let self else { return }
            var copy = self.data
            for id in ids { Manual.delete(id, in: &copy) }
            self.data = copy
            self.message = nil
        }
    }

    /// "paid", "received" or "done", for buttons and messages.
    func confirmVerb(_ it: ProjectedItem) -> String { Manual.verb(for: it, in: data) }

    /// Scheduled items that can be marked as having happened: everything but interest.
    func canConfirm(_ it: ProjectedItem) -> Bool { Manual.canConfirm(it) }

    /// What recording a scheduled item would write: its amount and accounts, dated today
    /// (or when it was expected, if it's overdue).
    func draft(for shown: ProjectedItem) -> EntryDraft? {
        let baseID = shown.id.hasSuffix("|in") ? String(shown.id.dropLast(3)) : shown.id
        guard let it = projection.items.first(where: { $0.id == baseID }),
              let e = Manual.entry(for: it, in: data, today: today) else { return nil }
        return EntryDraft(mode: .markPaid(name: it.name, due: it.isLate ? it.nominal : it.date), kind: e.kind,
                          accountID: e.accountID, toAccountID: e.toAccountID, amount: e.amount, date: e.date,
                          payee: e.payee, categoryID: e.categoryID, fulfils: e.fulfils,
                          lines: e.lines.map(LineDraft.init),
                          openedTransfer: e.kind == .transfer ? (e.toAccountID, e.categoryID) : nil)
    }

    func edit(_ id: UUID) {
        guard var t = data.transactions.first(where: { $0.id == id }) else { return }
        // A transfer you typed in is edited from the side the money left.
        if t.isManual, t.amount > 0, let p = Manual.partner(of: t, in: data), p.amount < 0 { t = p }
        let partner = Manual.partner(of: t, in: data)
        let kind: Manual.Kind = t.isTransfer ? .transfer : t.amount > 0 ? .income : .spending
        entry = EntryDraft(mode: .edit(t), kind: kind, accountID: t.accountID, toAccountID: partner?.accountID,
                           amount: abs(t.amount), date: t.date, payee: t.payee, categoryID: t.categoryID, memo: t.memo,
                           fulfils: t.ruleID.flatMap { r in t.fulfills.map { Manual.Fulfilment(key: r, nominal: $0) } },
                           lines: (t.lines ?? []).map(LineDraft.init),
                           openedTransfer: kind == .transfer ? (partner?.accountID, t.categoryID) : nil)
    }

    @discardableResult
    func save(_ d: EntryDraft) -> [UUID] {
        var copy = data
        if let t = d.editing, !t.isManual {
            // Only the filing of an imported transaction changes.
            if let i = copy.transactions.firstIndex(where: { $0.id == t.id }) {
                copy.transactions[i].payee = d.payee.isEmpty ? t.payee : d.payee
                copy.transactions[i].memo = d.memo
                copy.transactions[i].isTransfer = d.kind == .transfer
                copy.transactions[i].categoryID = d.categoryID
                let lines = d.lineItems
                copy.transactions[i].lines = lines.isEmpty ? nil : lines
                copy.transactions[i].needsReview = !copy.transactions[i].isFiled
            }
            copy.linkLines()
            data = copy
            return [t.id]
        }
        var recordedAt = Date()
        if let t = d.editing {
            recordedAt = t.recordedAt ?? recordedAt
            Manual.delete(t.id, in: &copy)
        }
        let ids = Manual.record(.init(kind: d.kind, accountID: d.accountID, toAccountID: d.kind == .transfer ? d.toAccountID : nil,
                            amount: d.amount, date: d.date, payee: d.payee,
                            categoryID: d.filedCategoryID,
                            memo: d.memo, fulfils: d.fulfils, lines: d.lineItems),
                      in: &copy, recordedAt: recordedAt)
        // Lines named like a catalogue item link to it, and a receipt waiting for this purchase can match.
        copy.linkLines()
        copy.matchWaitingReceipts()
        data = copy
        return ids
    }

    func deleteTransaction(_ id: UUID) {
        var copy = data
        Manual.delete(id, in: &copy)
        data = copy
    }

    func setBalance(_ account: UUID, to cents: Cents) {
        var copy = data
        Manual.setBalance(account, to: cents, today: today, in: &copy)
        data = copy
    }

    func skip(_ it: ProjectedItem, _ on: Bool) {
        guard case .rule(let id) = it.source else { return }
        var copy = data
        if on { Manual.skip(rule: id, nominal: it.nominal, in: &copy) } else { Manual.unskip(rule: id, nominal: it.nominal, in: &copy) }
        data = copy
    }
}

// MARK: - Transaction sheet

struct EntrySheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let draftState: State<EntryDraft>
    private var draft: EntryDraft { get { draftState.wrappedValue } nonmutating set { draftState.wrappedValue = newValue } }
    private let confirmDeleteState = State<Bool>(initialValue: false)
    private var confirmDelete: Bool { get { confirmDeleteState.wrappedValue } nonmutating set { confirmDeleteState.wrappedValue = newValue } }

    init(draft: EntryDraft) { draftState = State(initialValue: draft) }

    var body: some View {
        let d = draftState.projectedValue
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(Typo.section).foregroundStyle(Palette.ink)
                Text(subtitle).font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }

            Picker("Kind", selection: d.kind) {
                Text("Spending").tag(Manual.Kind.spending)
                Text("Money in").tag(Manual.Kind.income)
                Text("Transfer or payment").tag(Manual.Kind.transfer)
            }
            .pickerStyle(.segmented).labelsHidden()
            .disabled(draft.isImported)

            FieldGrid {
                Field(label: "Amount") {
                    CentsField(title: "Amount", cents: Binding(get: { draft.amount }, set: { draft.amount = abs($0) }))
                        .disabled(draft.isImported)
                }
                Field(label: "Date", hint: dateHint) {
                    DayPicker(title: "Date", day: d.date).disabled(draft.isImported)
                }
                Field(label: draft.kind == .transfer ? "From" : draft.kind == .income ? "Into" : "Paid from") {
                    accountPicker(d.accountID, title: "Account").disabled(draft.isImported)
                }
                if draft.kind == .transfer && !draft.isImported {
                    Field(label: "To") {
                        Picker("To", selection: d.toAccountID) {
                            Text("Choose…").tag(UUID?.none)
                            ForEach(store.data.accounts.filter { $0.id != draft.accountID }) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .menuField()
                    }
                } else {
                    Field(label: "Category") { categoryPicker(d.categoryID) }
                }
                Field(label: "Description") { Input(placeholder: placeholder, text: d.payee) }
                Field(label: "Note") { Input(placeholder: "Optional", text: d.memo) }
            }

            if draft.kind != .transfer { SplitEditor(draft: draftState.projectedValue) }

            if let f = draft.fulfils, let name = fulfilsName(f) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle").foregroundStyle(Palette.acc)
                    Text("Counts as \(name) on \(f.nominal.medium), so it comes off the forecast.")
                        .font(Typo.secondary).foregroundStyle(Palette.mute)
                    Spacer(minLength: 0)
                    if draft.editing == nil || draft.editing?.isManual == true {
                        LinkButton(title: "Unlink") { draft.fulfils = nil }
                    }
                }
            }

            HStack(spacing: 10) {
                if draft.editing != nil {
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(saveTitle) { store.save(draft); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!valid)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: draft.lines.isEmpty || draft.kind == .transfer ? 560 : 780)
        .background(Palette.bg)
        .controlSize(.large)
        .confirmationDialog("Delete this transaction?", isPresented: confirmDeleteState.projectedValue) {
            Button("Delete", role: .destructive) {
                if let t = draft.editing { store.deleteTransaction(t.id) }
                dismiss()
            }
        } message: {
            Text(draft.isImported
                 ? "It came from a statement, so importing that statement again brings it back."
                 : draft.kind == .transfer ? "Both sides of the transfer are removed." : "Balances go back to what they were without it.")
        }
    }

    var title: String {
        switch draft.mode {
        case .new: "Record a transaction"
        case .markPaid(let name, _): "Mark \(name) as paid"
        case .edit(let t): t.isManual ? "Edit transaction" : "File transaction"
        }
    }

    var subtitle: String {
        switch draft.mode {
        case .new: "For something that's already happened and isn't in a statement yet. It counts toward your balances right away; when the statement arrives, its copy replaces this one."
        case .markPaid(_, let due): "It was scheduled for \(due.medium). Record what actually went through; the scheduled item comes off the forecast."
        case .edit(let t): t.isManual
            ? "Typed in \(t.recordedAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "by hand")."
            : "From your \(store.accountName(t.accountID)) statement. The amount, date and account stay as the bank reported them."
        }
    }

    var saveTitle: String {
        switch draft.mode {
        case .new: "Record"
        case .markPaid: "Mark as paid"
        case .edit: "Save"
        }
    }

    var placeholder: String {
        switch draft.kind {
        case .spending: "e.g. Costco"
        case .income: "e.g. Refund"
        case .transfer: "e.g. Visa payment"
        }
    }

    var dateHint: String? {
        draft.date > store.today ? "That's in the future. For something coming up, add it in Scheduled." : nil
    }

    var valid: Bool {
        if draft.kind != .transfer && draft.linesTotal > draft.amount { return false }
        if draft.isImported { return true }
        return draft.amount > 0 && draft.date <= store.today
            && (draft.kind != .transfer || (draft.toAccountID != nil && draft.toAccountID != draft.accountID))
    }

    func fulfilsName(_ f: Manual.Fulfilment) -> String? {
        if let r = store.data.rule(f.key) { return r.name }
        if let m = store.data.mortgage {
            if m.paymentRuleID == f.key { return "the mortgage payment" }
            if m.extras.contains(where: { $0.id == f.key }) { return "the extra mortgage payment" }
        }
        return nil
    }

    func accountPicker(_ sel: Binding<UUID>, title: String) -> some View {
        Picker(title, selection: sel) {
            ForEach(store.data.accounts.filter { $0.kind != .mortgage }) { Text($0.name).tag($0.id) }
        }
        .menuField()
    }

    func categoryPicker(_ sel: Binding<UUID?>) -> some View {
        Picker("Category", selection: sel) {
            Text("None").tag(UUID?.none)
            ForEach(store.categorySections(keeping: sel.wrappedValue)) { s in
                Section(s.title) { ForEach(s.choices) { Text($0.label).tag(Optional($0.id)) } }
            }
        }
        .menuField()
    }
}

// MARK: - Balance sheet

struct BalanceSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var accountID: UUID
    private let valueState: State<Cents>
    private var value: Cents { get { valueState.wrappedValue } nonmutating set { valueState.wrappedValue = newValue } }

    init(accountID: UUID, current: Cents, isDebt: Bool) {
        self.accountID = accountID
        valueState = State(initialValue: isDebt ? -current : current)
    }

    var body: some View {
        let acct = store.data.account(accountID)
        let isDebt = acct?.kind.isDebt ?? false
        let current = acct.map { store.currentBalance($0) } ?? 0
        let entered = isDebt ? -value : value
        // In the terms shown: more owed, or more in the account.
        let diff = isDebt ? value + current : value - current
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Update \(acct?.name ?? "") balance").font(Typo.section).foregroundStyle(Palette.ink)
                Text("Enter what your \(isDebt ? "card or lender" : acct?.kind == .investment ? "investment account" : acct?.kind == .asset ? "latest appraisal or estimate" : "bank") shows right now. The forecast starts from this, and anything you've recorded up to now counts as included.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            Field(label: isDebt ? "Amount owed" : "Balance") {
                CentsField(title: isDebt ? "Amount owed" : "Balance", cents: valueState.projectedValue).frame(width: 200)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("The app has \(Money.format(isDebt ? -current : current))\(isDebt ? " owed" : "").")
                if diff != 0 {
                    Text("That's \(Money.format(abs(diff))) \(diff > 0 ? "more" : "less")\(isDebt ? " owed" : "") than the app expects.")
                }
            }
            .font(Typo.secondary).foregroundStyle(Palette.mute)
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Update balance") { store.setBalance(accountID, to: entered); dismiss() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
        .frame(width: 440)
        .background(Palette.bg)
        .controlSize(.large)
    }
}

// MARK: - Row actions

/// Menu items for something scheduled.
struct ScheduledActions: View {
    @Environment(Store.self) private var store
    var item: ProjectedItem
    var skipped = false

    var body: some View {
        if skipped {
            Button("Don't skip") { store.skip(item, false) }
        } else if !store.canConfirm(item) {
            // Interest arrives with the statement, and the budget's spending happens as you spend: nothing to mark.
        } else {
            let verb = store.confirmVerb(item)
            Button("Mark as \(verb)") { store.confirm([item]) }
            Button("Mark as \(verb) with changes…") { store.markPaid(item) }
            if case .rule = item.source, !item.isLate {
                Button("Skip this one") { store.skip(item, true) }
            }
        }
        Divider()
        switch item.source {
        case .rule(let id): Button("Open in Scheduled") { store.open(.recurring, rule: id) }
        case .cardPayment(let card): Button("Show \(store.accountName(card))") { store.open(.cashFlow, account: card) }
        case .mortgagePayment, .mortgageExtra: Button("Open Mortgage") { store.open(.mortgage) }
        case .interest(let a): Button("Change interest rate…") { store.openAccountSettings(a) }
        case .retirement: Button("Open Plan") { store.open(.retirement) }
        case .budget: Button("Open Budget") { store.open(.budget) }
        }
        if store.screen != .day {
            Button("Show \(relativeDay(item.date, today: store.today)) in Calendar") { store.openDay(item.date) }
        }
    }
}

/// Menu items for a transaction that's happened.
struct TransactionActions: View {
    @Environment(Store.self) private var store
    var id: UUID
    var isManual: Bool
    var onDelete: () -> Void

    var body: some View {
        Button(isManual ? "Edit…" : "Edit description and category…") { store.edit(id) }
        if store.screen != .day, let d = store.data.transactions.first(where: { $0.id == id })?.date {
            Button("Show \(relativeDay(d, today: store.today)) in Calendar") { store.openDay(d) }
        }
        Divider()
        Button("Delete…", role: .destructive, action: onDelete)
    }
}

/// A "…" button that appears on hover, for rows that also have a context menu.
struct RowMenuButton<Items: View>: View {
    var visible: Bool
    @ViewBuilder var items: Items
    var body: some View {
        Menu { items } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.mute)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(visible ? 1 : 0)
        .help("More")
    }
}

// MARK: - Split editor

/// Breaks a transaction into lines, each with its own category and an optional quantity.
struct SplitEditor: View {
    @Environment(Store.self) private var store
    @Binding var draft: EntryDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Lines").font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                Spacer()
                if draft.lines.isEmpty {
                    LinkButton(title: "Split into lines", systemImage: "plus") {
                        draft.lines = [LineDraft(categoryID: draft.categoryID), LineDraft(categoryID: draft.categoryID)]
                    }
                }
            }
            if draft.lines.isEmpty {
                Text("Break it into parts, like the items on a receipt or the charges on a bill, each with its own category.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    ColumnHeader(text: "Description")
                    ColumnHeader(text: "Category").frame(width: 190)
                    ColumnHeader(text: "Quantity").frame(width: 118)
                    ColumnHeader(text: "Amount", alignment: .trailing).frame(width: 104)
                    Color.clear.frame(width: 20, height: 1)
                }
                ForEach(draft.lines) { l in
                    let b = line(l.id)
                    HStack(spacing: 8) {
                        Input(placeholder: "e.g. Milk 2% 4L", text: b.name)
                        Picker("Category", selection: b.categoryID) {
                            Text("As above").tag(UUID?.none)
                            ForEach(store.categorySections(keeping: l.categoryID)) { s in
                                Section(s.title) { ForEach(s.choices) { Text($0.label).tag(Optional($0.id)) } }
                            }
                        }
                        .menuField(width: 190)
                        Input(placeholder: "Qty", text: b.quantityText).frame(width: 58)
                        Input(placeholder: "Unit", text: b.unit).frame(width: 52)
                        CentsField(title: "Amount", cents: Binding(get: { b.wrappedValue.amount }, set: { b.wrappedValue.amount = abs($0) }))
                            .frame(width: 104)
                        RemoveButton { draft.lines.removeAll { $0.id == l.id } }
                            .frame(width: 20)
                    }
                }
                HStack(spacing: 16) {
                    LinkButton(title: "Add a line", systemImage: "plus") { draft.lines.append(LineDraft()) }
                    let rest = draft.amount - draft.linesTotal
                    if rest > 0 {
                        LinkButton(title: "Add the rest as a line") {
                            if let i = draft.lines.firstIndex(where: { $0.amount == 0 }) { draft.lines[i].amount = rest }
                            else { draft.lines.append(LineDraft(amount: rest)) }
                        }
                    }
                    Spacer()
                }
                Text(summary).font(Typo.secondary)
                    .foregroundStyle(draft.linesTotal > draft.amount ? Palette.warn : Palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func line(_ id: UUID) -> Binding<LineDraft> {
        Binding(get: { draft.lines.first { $0.id == id } ?? LineDraft(id: id) },
                set: { v in if let i = draft.lines.firstIndex(where: { $0.id == id }) { draft.lines[i] = v } })
    }

    var summary: String {
        let total = draft.amount, sum = draft.linesTotal, rest = total - sum
        let home = store.data.category(draft.categoryID).map { "under \(store.data.path(of: $0.id))" } ?? "without a category"
        if rest < 0 {
            return "The lines add up to \(Money.format(sum)), \(Money.format(-rest)) more than the \(Money.format(total)) total."
        }
        if rest == 0 { return "The lines add up to the full \(Money.format(total)). Lines set to As above are filed \(home)." }
        return "The lines add up to \(Money.format(sum)) of \(Money.format(total)). The other \(Money.format(rest)) is filed \(home)."
    }
}
