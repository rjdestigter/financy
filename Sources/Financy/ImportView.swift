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
                ReceiptsSection()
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

/// The payee rules, folded away: the queue above is where most filing happens now.
struct PayeeRulesList: View {
    @Environment(Store.self) private var store
    private let openState = State<Bool>(initialValue: false)
    private var open: Bool { get { openState.wrappedValue } nonmutating set { openState.wrappedValue = newValue } }

    var body: some View {
        let n = store.data.payeeRules.count
        PageSection(title: "Rules (advanced)",
                    subtitle: "Rules file a payee for you on every import, so it doesn't come up to review. "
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

    func reapply() {
        var copy = store.data
        let n = copy.fileWaiting()
        if n > 0 { store.data = copy } // nothing filed, nothing to save
        store.message = n == 0 ? "No uncategorized transactions match your rules." : "Filed \(n) transaction\(n == 1 ? "" : "s") with your rules."
    }
}
