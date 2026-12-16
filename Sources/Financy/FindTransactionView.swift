import SwiftUI
import FinanceCore

/// ⌘F: finds a recorded transaction in every account by payee, note, line name or amount, and opens it. Drawn over the
/// window rather than in a sheet, so a test copy's snapshot shows it.
struct FindTransactionPanel: View {
    @Environment(Store.self) private var store
    @FocusState private var focused: Bool
    private let highlightState = State<Int>(initialValue: 0)
    private var highlight: Int { get { highlightState.wrappedValue } nonmutating set { highlightState.wrappedValue = newValue } }
    /// The most results listed; the count above them says how many there are in all.
    static let shownAtMost = 200
    static let rowHeight: CGFloat = 44, listHeight: CGFloat = 480

    var query: Binding<String> { Binding(get: { store.findQuery ?? "" }, set: { store.findQuery = $0 }) }

    var body: some View {
        let hits = TransactionSearch.find(query.wrappedValue, in: store.data.transactions)
        let shown = Array(hits.prefix(Self.shownAtMost))
        ZStack(alignment: .top) {
            Color.black.opacity(0.15).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { close() }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(Palette.mute)
                    TextField("", text: query, prompt: Text("Find a transaction: payee, note or amount").foregroundColor(Palette.faint))
                        .textFieldStyle(.plain).font(.system(size: 17))
                        .focused($focused)
                        .onSubmit { if shown.indices.contains(highlight) { open(shown[highlight].id) } }
                        .onKeyPress(.downArrow) { highlight = min(highlight + 1, max(shown.count - 1, 0)); return .handled }
                        .onKeyPress(.upArrow) { highlight = max(highlight - 1, 0); return .handled }
                    Text("Esc closes").font(Typo.label).foregroundStyle(Palette.faint)
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                Hairline()
                results(shown, total: hits.count)
            }
            .frame(width: 680)
            .background(RoundedRectangle(cornerRadius: 12).fill(Palette.bg))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            .padding(.top, 56)
        }
        .onAppear { focused = true }
        .onExitCommand { close() }
        .onChange(of: query.wrappedValue) { _, _ in highlight = 0 }
    }

    @ViewBuilder func results(_ shown: [TransactionSearch.Hit], total: Int) -> some View {
        let typed = !query.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty
        if !typed || shown.isEmpty {
            Text(typed ? "Nothing matches “\(query.wrappedValue)” in any account."
                       : "Every account's transactions, newest first. Type a payee, a note, or an amount like 42.17, or 42 for any amount from $42.00 to $42.99.")
                .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
                .padding(16)
        } else {
            Text(total > shown.count ? "The newest \(shown.count) of \(total) transactions. Type more to narrow it down."
                                     : "\(total) transaction\(total == 1 ? "" : "s"), newest first")
                .font(Typo.label).foregroundStyle(Palette.faint)
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, hit in
                            row(hit, highlighted: i == highlight).id(hit.id).separated(i > 0)
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 8)
                }
                // As tall as its rows, up to `listHeight`: a scroll view would otherwise take all of it.
                .frame(height: min(CGFloat(shown.count) * Self.rowHeight + 8, Self.listHeight))
                .onChange(of: highlight) { _, i in if shown.indices.contains(i) { proxy.scrollTo(shown[i].id) } }
                // Back to the top when the search changes, so the first result Return opens is in view.
                .onChange(of: query.wrappedValue) { _, _ in if let first = shown.first { proxy.scrollTo(first.id, anchor: .top) } }
            }
        }
    }

    func row(_ hit: TransactionSearch.Hit, highlighted: Bool) -> some View {
        let t = hit.transaction
        // A matched line shows where it's filed; a split otherwise shows its categories, as the ledger does.
        let category = t.isTransfer ? "Transfer"
            : hit.line == nil && t.isSplit ? store.data.splitSummary(t)
            : store.data.category(hit.line?.categoryID ?? t.categoryID).map { store.data.path(of: $0.id) } ?? "No category"
        let line = hit.line.map { "\($0.name) \(Money.format($0.amount))" }
        return Button { open(t.id) } label: {
            HStack(spacing: 12) {
                Text(t.date.medium).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
                    .frame(width: 96, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.payee.isEmpty ? "No payee" : t.payee).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                    Text([line, store.accountName(t.accountID), category, t.memo.isEmpty ? nil : t.memo].compactMap { $0 }
                        .joined(separator: " · "))
                        .font(Typo.secondary).foregroundStyle(Palette.faint).lineLimit(1)
                }
                Spacer(minLength: 8)
                MoneyText(cents: t.amount, sign: true, weight: .regular)
            }
            .padding(.horizontal, 8)
            .frame(height: Self.rowHeight)
            .background(RoundedRectangle(cornerRadius: 6).fill(highlighted ? Palette.accSoft : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open this transaction")
    }

    func close() { store.findQuery = nil }

    /// Closes the search first: the transaction opens in its sheet.
    func open(_ id: UUID) {
        close()
        DispatchQueue.main.async { store.edit(id) }
    }
}
