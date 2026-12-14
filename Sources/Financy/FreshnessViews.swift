import SwiftUI
import FinanceCore

/// Each account that gets statements, with the last day they cover, oldest first. Late ones are amber, with a dot.
struct StatementsList: View {
    @Environment(Store.self) private var store
    var title: String
    var subtitle: String? = nil

    var body: some View {
        let list = store.freshness
        if !list.isEmpty {
            PageSection(title: title, subtitle: subtitle) {
                if list.contains(where: \.isLate) { LinkButton(title: "Import") { store.showImporter = true } }
            } content: {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, f in
                        row(f).separated(i > 0)
                    }
                }
            }
        }
    }

    func row(_ f: AccountFreshness) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(store.accountName(f.accountID)).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 8)
            if f.isLate { LateDot() }
            Text(f.phrase(today: store.today))
                .font(Typo.secondary).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(f.isLate ? Palette.warn : f.through == nil ? Palette.faint : Palette.mute)
        }
        .padding(.vertical, 8)
        .help(f.isLate ? lateHelp(f) : "")
        .accessibilityElement(children: .combine)
    }

    func lateHelp(_ f: AccountFreshness) -> String {
        "Its statements usually come every \(f.cycleDays) days. Download the latest one from your bank and import it."
    }
}

/// An amber dot beside a sidebar account whose statements are out of date.
struct LateDot: View {
    var body: some View {
        Circle().fill(Palette.warn).frame(width: 6, height: 6).accessibilityLabel("Out of date")
    }

    /// "Statements through Dec 4", "Statements through Oct 28, out of date", "Updated Dec 7", "No statements yet".
    static func help(_ f: AccountFreshness, today: Day) -> String {
        guard let day = f.day(today: today) else { return "No statements yet" }
        if f.state == .downloaded { return "Updated \(day)" }
        return "Statements through \(day)" + (f.isLate ? ", out of date" : "")
    }
}

/// Under the Overview headline: the figure rests on statements that are out of date.
struct LateHeadlineNote: View {
    @Environment(Store.self) private var store
    var account: Account

    var body: some View {
        let late = store.data.lateBehind(account.id, in: store.freshness)
        if !late.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "clock.badge.exclamationmark").font(.system(size: 11)).foregroundStyle(Palette.warn)
                Text(sentence(late)).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                LinkButton(title: "Import statements") { store.showImporter = true }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.warnSoft))
        }
    }

    /// "This may be off: Rewards Visa only has statements up to Oct 28."
    func sentence(_ late: [AccountFreshness]) -> String {
        let names = late.map { store.accountName($0.accountID) }
        if late.count == 1, let day = late[0].day(today: store.today) {
            return "This may be off: \(names[0]) only has statements up to \(day)."
        }
        return "This may be off: \(names.formatted(.list(type: .and))) are missing recent statements."
    }
}
