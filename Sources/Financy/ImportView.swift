import SwiftUI
import UniformTypeIdentifiers
import FinanceCore

struct ImportView: View {
    @Environment(Store.self) private var store
    private let targetedState = State<Bool>(initialValue: false)
    private var targeted: Bool { get { targetedState.wrappedValue } nonmutating set { targetedState.wrappedValue = newValue } }
    private let showAllQueueState = State<Bool>(initialValue: false)
    private var showAllQueue: Bool { get { showAllQueueState.wrappedValue } nonmutating set { showAllQueueState.wrappedValue = newValue } }

    var body: some View {
        HStack(spacing: 0) {
            Page(maxWidth: 940) {
                dropZone
                ReceiptsSection()
                reviewQueue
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
                Text("OFX or QFX from any bank (often called a Money, Quicken or Quickbooks download), Servus CSV, CIBC “Download Transactions” CSV, and receipt and bill files (docs/receipt-format.md, docs/bill-format.md). Anything already imported is skipped, so importing a file twice is safe.")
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

    @ViewBuilder var reviewQueue: some View {
        let queue = store.data.transactions.filter(\.needsReview).sorted { $0.date > $1.date }
        let shown = showAllQueue ? queue : Array(queue.prefix(25))
        PageSection(title: "Needs a category",
                    subtitle: queue.isEmpty ? nil : "\(queue.count) transaction\(queue.count == 1 ? "" : "s") from payees without a rule. Choose “File all like this” to make a rule as you go.") {
            if !queue.isEmpty { Tag(text: "\(queue.count) left", tone: .warn) }
        } content: {
            if queue.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.acc)
                    Text("All caught up. New payees show up here after an import.").font(Typo.body).foregroundStyle(Palette.mute)
                }
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                        HStack(spacing: 14) {
                            Text(t.date.short).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                                .frame(width: 84, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.payee).font(Typo.bodyMedium).foregroundStyle(Palette.ink).lineLimit(1)
                                Text(store.accountName(t.accountID)).font(Typo.secondary).foregroundStyle(Palette.faint)
                            }
                            Spacer(minLength: 12)
                            MoneyText(cents: t.amount, sign: true).frame(width: 96, alignment: .trailing)
                            CategoryMenu(transactionID: t.id, label: "File as…")
                            CategoryMenu(transactionID: t.id, label: "File all like this…") { cat, transfer in
                                fileAll(like: t, category: cat, transfer: transfer)
                            }
                        }
                        .rowChrome(minHeight: 46)
                        .separated(i > 0)
                    }
                    if queue.count > shown.count || showAllQueue {
                        HStack {
                            LinkButton(title: showAllQueue ? "Show fewer" : "Show all \(queue.count)") { showAllQueue.toggle() }
                            Spacer()
                        }
                        .padding(.top, 12)
                    }
                }
            }
        }
    }

    /// Makes a rule from the payee's first two words, then files every uncategorized match.
    func fileAll(like t: FinanceCore.Transaction, category: UUID?, transfer: Bool) {
        let words = t.payee.split(separator: " ").prefix(2).joined(separator: " ").lowercased()
        let rule = PayeeRule(contains: [words], categoryID: category, isTransfer: transfer)
        store.data.payeeRules.insert(rule, at: 0)
        var n = 0
        for i in store.data.transactions.indices where store.data.transactions[i].needsReview {
            let x = store.data.transactions[i]
            if rule.matches(x.payee, accountID: x.accountID) {
                store.data.transactions[i].categoryID = category
                store.data.transactions[i].isTransfer = transfer
                store.data.transactions[i].needsReview = false
                n += 1
            }
        }
        store.message = "Filed \(n) transaction\(n == 1 ? "" : "s") containing “\(words)”. Future imports follow the same rule; you can edit it under Rules."
    }

    @ViewBuilder var history: some View {
        VStack(alignment: .leading, spacing: 16) {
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

struct PayeeRulesList: View {
    @Environment(Store.self) private var store

    var body: some View {
        PageSection(title: "Rules", subtitle: "Checked top to bottom on every import. The first one that matches wins.") {
            LinkButton(title: "Re-apply to uncategorized") { reapply() }
        } content: {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    ColumnHeader(text: "When the description contains")
                    ColumnHeader(text: "File it as").frame(width: 260)
                    Color.clear.frame(width: 22, height: 1)
                }
                .padding(.bottom, 8)
                ForEach(store.data.payeeRules) { r in
                    let b = store.binding(\.data.payeeRules, id: r.id, fallback: r)
                    HStack(spacing: 12) {
                        Input(placeholder: "e.g. superstore, no frills", text: Binding(
                            get: { b.wrappedValue.contains.joined(separator: ", ") },
                            set: { b.wrappedValue.contains = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }),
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
    }

    func reapply() {
        var n = 0
        for i in store.data.transactions.indices where store.data.transactions[i].needsReview {
            let t = store.data.transactions[i]
            if let r = store.data.payeeRules.first(where: { $0.matches(t.payee, accountID: t.accountID) && ($0.categoryID != nil || $0.isTransfer) }) {
                store.data.transactions[i].categoryID = r.categoryID
                store.data.transactions[i].isTransfer = r.isTransfer
                store.data.transactions[i].needsReview = false
                n += 1
            }
        }
        store.message = n == 0 ? "No uncategorized transactions match your rules." : "Filed \(n) transaction\(n == 1 ? "" : "s") with your rules."
    }
}
