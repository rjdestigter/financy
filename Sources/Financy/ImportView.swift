import SwiftUI
import UniformTypeIdentifiers
import FinanceCore

struct ImportView: View {
    @Environment(Store.self) private var store
    private let targetedState = State<Bool>(initialValue: false)
    private var targeted: Bool { get { targetedState.wrappedValue } nonmutating set { targetedState.wrappedValue = newValue } }

    var body: some View {
        HStack(spacing: 0) {
            Page(maxWidth: 940) {
                // What's waiting comes first, and stays put once it's cleared, so the keyboard isn't lost.
                ReviewQueueView()
                dropZone
                downloadsToggle
                ReceiptsSection()
                SuggestedRulesSection()
                PayeeRulesList()
            }
            Hairline(vertical: true)
            ScrollView { history.padding(24) }
                .frame(width: 300)
                .background(Palette.side)
        }
        .background(Palette.bg)
        .navigationTitle("Import")
        .navigationSubtitle("Statements and rules")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { store.showImporter = true } label: { Label("Choose files", systemImage: "tray.and.arrow.down") }
            }
        }
    }

    var dropZone: some View {
        HStack(spacing: 16) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 18, weight: .medium)).foregroundStyle(Palette.acc)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Palette.accSoft))
            VStack(alignment: .leading, spacing: 3) {
                Text("Drop statements, receipts or bills here").font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                Text("OFX or QFX from any bank (often called a Money, Quicken or Quickbooks download), CSV downloads, and receipt and bill files (docs/receipt-format.md, docs/bill-format.md). Anything already imported is skipped, so importing a file twice is safe.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            Button("Choose files…") { store.showImporter = true }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 12).fill(targeted ? Palette.accSoft : Palette.side))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(targeted ? Palette.acc : Palette.field, style: StrokeStyle(lineWidth: 1.25, dash: [5, 4])))
        .animation(.easeOut(duration: 0.12), value: targeted)
        .onDrop(of: [.fileURL], isTargeted: targetedState.projectedValue) { providers in
            loadURLs(providers) { store.importFiles($0) }
            return true
        }
    }

    /// Imports bank files saved to Downloads that match an account (`Store.importDownloads`).
    var downloadsToggle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Import bank files from Downloads when they match an account",
                   isOn: Binding(get: { store.data.settings.importFromDownloads == true },
                                 set: { store.data.settings.importFromDownloads = $0 ? true : nil }))
                .toggleStyle(.checkbox).font(Typo.body)
            Text("When a bank file you download belongs to one of your accounts, Financy adds its transactions for you. "
                 + "The file stays in Downloads; Financy never moves or deletes it. "
                 + "Your Mac may ask you to let Financy read the Downloads folder.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20)
        }
    }

    @ViewBuilder var history: some View {
        VStack(alignment: .leading, spacing: 16) {
            StatementsList(title: "Your accounts", subtitle: "How far each account's statements go").padding(.bottom, 8)
            Text("Recent imports").font(Typo.section)
            if store.data.imports.isEmpty {
                Text("Nothing imported yet.").font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(store.data.imports.prefix(20).enumerated()), id: \.element.id) { i, r in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: r.problem == nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 12)).foregroundStyle(r.problem == nil ? Palette.acc : Palette.warn)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.fileName).font(Typo.secondaryMedium).foregroundStyle(Palette.ink).lineLimit(2)
                            Text(r.date.formatted(date: .abbreviated, time: .shortened)
                                 + (r.accountNames.isEmpty ? "" : " · " + r.accountNames.joined(separator: ", ")))
                                .font(Typo.label).foregroundStyle(Palette.faint)
                            if let p = r.problem {
                                Text(p).font(Typo.label).foregroundStyle(Palette.warn)
                            } else {
                                Text("\(r.added) new · \(r.duplicates) already here · \(r.matched) matched · \(r.needsReview) to file")
                                    .font(Typo.label).foregroundStyle(Palette.mute)
                                if let f = r.firstDay, let l = r.lastDay {
                                    Text("\(f.medium) – \(l.medium)").font(Typo.label).foregroundStyle(Palette.faint)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 10)
                    .separated(i > 0)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("From an AI assistant").font(Typo.secondaryMedium).foregroundStyle(Palette.ink)
                Text("An AI assistant you've connected (Claude, or any other that supports MCP) can add receipts and bills, and set up new billers, straight into the app with the Financy MCP server. Each change shows here with Undo.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
        }
    }
}

/// Rules offered after a payee was renamed: each lists what it would rename now, ticked, to untick before making it.
struct SuggestedRulesSection: View {
    @Environment(Store.self) private var store
    /// Per suggestion, the transactions unticked so they keep the name they have.
    private let leftState = State<[String: Set<UUID>]>(initialValue: [:])
    private var left: [String: Set<UUID>] { get { leftState.wrappedValue } nonmutating set { leftState.wrappedValue = newValue } }

    /// How tall the list of transactions gets before it scrolls.
    static let listHeight: CGFloat = 220

    var body: some View {
        let shown = store.renameSuggestions.filter { store.data.stillFits($0) }
        if !shown.isEmpty {
            PageSection(title: "Suggested rules",
                        subtitle: "You renamed these payees. A rule gives them that name on every import from now on.") {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(shown) { card($0) }
                }
            }
        }
    }

    func card(_ s: RenameSuggestion) -> some View {
        let others = store.data.renames(for: s)
        let unticked = left[s.id] ?? []
        let naming = store.data.ruleToName(s) != nil
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Call “\(s.bankWords)” \(s.name)").font(Typo.bodySemibold).foregroundStyle(Palette.ink)
                Text(others.isEmpty ? "Nothing else has these words yet, so only imports to come get the name."
                     : "\(others.count) more transaction\(others.count == 1 ? " has" : "s have") these words. "
                        + "Untick any that should keep the name they have.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            if !others.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(others.enumerated()), id: \.element.id) { i, t in
                            row(t, ticked: !unticked.contains(t.id), suggestion: s).separated(i > 0)
                        }
                    }
                }
                .frame(maxHeight: Self.listHeight)
                .fixedSize(horizontal: false, vertical: others.count < 6)
            }
            HStack(spacing: 12) {
                Button(naming ? "Add this name to the rule" : "Make this rule") {
                    store.apply(s, renaming: Set(others.map(\.id)).subtracting(unticked))
                    left[s.id] = nil
                }
                .buttonStyle(.borderedProminent)
                Button("Not now") {
                    store.renameSuggestions.removeAll { $0.id == s.id }
                    left[s.id] = nil
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
    }

    func row(_ t: FinanceCore.Transaction, ticked: Bool, suggestion s: RenameSuggestion) -> some View {
        HStack(spacing: 14) {
            Toggle(isOn: Binding(get: { ticked }, set: { on in
                var u = left[s.id] ?? []
                if on { u.remove(t.id) } else { u.insert(t.id) }
                left[s.id] = u
            })) { EmptyView() }
                .toggleStyle(.checkbox).labelsHidden()
                .accessibilityLabel("Rename \(t.payee) on \(t.date.medium)")
            Text(t.date.medium).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                .frame(width: 96, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.payee).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                Text(store.accountName(t.accountID)).font(Typo.secondary).foregroundStyle(Palette.faint)
            }
            Spacer(minLength: 12)
            MoneyText(cents: t.amount, sign: true).frame(width: 96, alignment: .trailing)
        }
        .padding(.vertical, 6)
    }
}

/// The payee rules, folded away: the queue above is where most filing happens now.
struct PayeeRulesList: View {
    @Environment(Store.self) private var store
    /// Open from the start in a test copy given FINANCES_RULES=open, for a picture of the rules.
    private let openState = State<Bool>(
        initialValue: Store.testFile != nil && ProcessInfo.processInfo.environment["FINANCES_RULES"] == "open")
    private var open: Bool { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }

    var body: some View {
        let n = store.data.payeeRules.count
        PageSection(title: "Rules (advanced)",
                    subtitle: "Rules file a payee for you on every import, so you only check it's right. "
                        + (open ? "Checked top to bottom; the first one that matches wins." : "You have \(n) rule\(n == 1 ? "" : "s").")) {
            HStack(spacing: 16) {
                if open { LinkButton(title: "Re-apply to uncategorized") { reapply() } }
                LinkButton(title: open ? "Hide rules" : "Show rules") { open.toggle() }
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Make a rule when I pick a category for a payee",
                       isOn: Binding(get: { store.learnsRules }, set: { store.learnsRules = $0 }))
                    .toggleStyle(.checkbox).font(Typo.body)
                if open { table }
            }
        }
    }

    var table: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ColumnHeader(text: "When the description")
                ColumnHeader(text: "File it as").frame(width: 260)
                Color.clear.frame(width: 22, height: 1)
            }
            .padding(.bottom, 8)
            ForEach(store.data.payeeRules) { r in
                let b = store.binding(\.data.payeeRules, id: r.id, fallback: r)
                HStack(spacing: 12) {
                    Picker("Matches", selection: Binding(get: { b.wrappedValue.isWhole }, set: { b.wrappedValue.isWhole = $0 })) {
                        Text("contains").tag(false)
                        Text("is exactly").tag(true)
                    }
                    .menuField(width: 110)
                    Input(placeholder: "e.g. superstore, no frills", text: Binding(
                        get: { b.wrappedValue.contains.joined(separator: ", ") },
                        set: { b.wrappedValue.contains = Self.texts($0, whole: b.wrappedValue.isWhole
                                                                        && b.wrappedValue.contains.count <= 1) }),
                          monospaced: true)
                    Picker("File as", selection: Binding<String>(
                        get: { r.isTransfer && r.categoryID == nil ? "transfer" : r.categoryID?.uuidString ?? "" },
                        set: { v in
                            if v == "transfer" { b.wrappedValue.isTransfer = true; b.wrappedValue.categoryID = nil }
                            else { b.wrappedValue.categoryID = UUID(uuidString: v); b.wrappedValue.isTransfer = false }
                        })) {
                        Text("Choose…").tag("")
                        Text("Transfer between my accounts").tag("transfer")
                        ForEach(store.categorySections(keeping: r.categoryID)) { s in
                            Section(s.title) { ForEach(s.choices) { Text($0.label).tag($0.id.uuidString) } }
                        }
                    }
                    .menuField(width: 260)
                    RemoveButton { store.data.payeeRules.removeAll { $0.id == r.id } }
                }
                .padding(.vertical, 4)
            }
            HStack {
                LinkButton(title: "Add a rule", systemImage: "plus") { store.data.payeeRules.append(PayeeRule(contains: [])) }
                Spacer()
            }
            .padding(.top, 10)
        }
    }

    /// The rule's texts as typed: split at commas, unless it's one whole description, which may have a comma in it.
    static func texts(_ typed: String, whole: Bool) -> [String] {
        let parts = whole ? [Substring(typed)] : typed.split(separator: ",")
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    func reapply() {
        var copy = store.data
        let n = copy.fileWaiting()
        if n > 0 { store.data = copy } // nothing filed, nothing to save
        store.message = n == 0 ? "No uncategorized transactions match your rules." : "Filed \(n) transaction\(n == 1 ? "" : "s") with your rules."
    }
}
