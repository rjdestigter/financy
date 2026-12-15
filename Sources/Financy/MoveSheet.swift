import FinanceCore
import SwiftUI

extension Store {
    /// Where one scheduled payment or card payment can be moved to, or nil when it can't be moved (`AppData.moveRange`,
    /// `AppData.cardMoveRange`).
    func moveRange(_ it: ProjectedItem) -> MoveRange? {
        if case .cardPayment = it.source { return data.cardMoveRange(it) }
        guard case .rule(let id) = it.source, !it.comesWithPay, case .success(let r) = data.moveRange(rule: id, nominal: it.nominal)
        else { return nil }
        return r
    }

    /// Moves one scheduled payment or card payment to `day`, or back to its planned day, and says so with Undo. Gives
    /// why, if refused.
    @discardableResult
    func move(_ it: ProjectedItem, to day: Day) -> MoveRefusal? {
        let before = data
        var copy = data
        let result: Result<PaymentMoved, MoveRefusal>
        switch it.source {
        case .rule(let id): result = copy.movePayment(rule: id, nominal: it.nominal, to: day, today: today)
        case .cardPayment(let card):
            guard let key = it.cardSlot?.key else { return .notMovable }
            result = copy.moveCardPayment(card: card, key: key, to: day, today: today)
        default: return .notMovable
        }
        switch result {
        case .failure(let why): return why
        case .success(let moved):
            data = copy
            notify(moved.text, undoingTo: before)
            return nil
        }
    }
}

/// "Move this one…": a day for one payment of a scheduled item, or one card payment, just that once.
struct MoveSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var item: ProjectedItem
    var range: MoveRange
    private let dayState: State<Day>
    private var day: Day { get { dayState.wrappedValue } nonmutating set { dayState.wrappedValue = newValue } }
    private let refusedState = State<MoveRefusal?>(initialValue: nil)
    private var refused: MoveRefusal? { get { refusedState.wrappedValue } nonmutating set { refusedState.wrappedValue = newValue } }

    init(item: ProjectedItem, range: MoveRange) {
        self.item = item
        self.range = range
        dayState = State(initialValue: range.current)
    }

    var body: some View {
        let earliest = range.earliest(today: store.today)
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Move \(item.name)").font(Typo.section).foregroundStyle(Palette.ink)
                Text("Just this payment: the rest stay on their days. Planned for \(range.planned.short).")
                    .font(Typo.secondary).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            }
            DatePicker("Day", selection: Binding(get: { day.date }, set: { day = Day.today($0); refused = nil }),
                       in: earliest.date...max(earliest, range.latest).date, displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
            if let refused {
                Text(refused.text).font(Typo.secondary).foregroundStyle(Palette.warn).fixedSize(horizontal: false, vertical: true)
            } else if range.countsInBudget && day.firstOfMonth != range.current.firstOfMonth {
                Text("This moves it into \(day.monthName)'s budget.")
                    .font(Typo.secondary).foregroundStyle(Palette.mute)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Move") {
                    refused = store.move(item, to: day)
                    if refused == nil { dismiss() }
                }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(day == range.current || !range.hasRoom(today: store.today))
            }
        }
        .padding(28)
        .frame(width: 400)
        .background(Palette.bg)
        .controlSize(.large)
    }
}
