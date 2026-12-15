import SwiftUI
import FinanceCore

/// What assistants looked at and changed, newest first and by day, with Clear. The privacy page shows the latest few
/// with "Show all"; Settings shows fewer, with a link to the privacy page.
struct AssistantActivityList: View {
    @Environment(Store.self) private var store
    /// How many entries show before "Show all", or the link to the privacy page.
    var limit: Int
    /// Settings links to the privacy page for the rest instead of showing them here.
    var linksToPrivacy = false
    private let showAllState = State<Bool>(initialValue: false)
    private var showAll: Bool { get { showAllState.wrappedValue } nonmutating set { showAllState.wrappedValue = newValue } }

    static let caption = "Shows what each assistant looked at or changed, never amounts or names. Financy keeps the latest " +
        "\(AssistantActivity.kept)."

    var body: some View {
        let all = Array(store.assistantActivity.reversed())
        let shown = showAll ? all : Array(all.prefix(limit))
        VStack(alignment: .leading, spacing: 6) {
            if all.isEmpty {
                Text("No assistant has used Financy yet.").font(Typo.secondary).foregroundStyle(Palette.ink)
            } else {
                ForEach(Self.days(shown), id: \.day) { day in
                    Text(day.title).font(Typo.label).foregroundStyle(Palette.faint).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(day.entries.enumerated()), id: \.element.id) { i, e in
                            ActivityRow(entry: e).separated(i > 0)
                        }
                    }
                }
            }
            Text(Self.caption).font(Typo.label).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                if all.count > limit {
                    if linksToPrivacy {
                        LinkButton(title: "See all on the Privacy page") { store.open(.privacy) }
                    } else {
                        LinkButton(title: showAll ? "Show fewer" : "Show all \(all.count)") { showAll.toggle() }
                    }
                }
                if !all.isEmpty { Button("Clear history") { store.clearAssistantActivity() } }
            }
            .padding(.top, 2)
        }
    }

    /// Entries, newest first, under "Today", "Yesterday" or the date, with the year when it isn't this year.
    static func days(_ entries: [AssistantActivity], calendar: Calendar = .current, now: Date = Date())
        -> [(day: Date, title: String, entries: [AssistantActivity])] {
        var out: [(day: Date, title: String, entries: [AssistantActivity])] = []
        for e in entries {
            let day = calendar.startOfDay(for: e.at)
            if out.last?.day == day { out[out.count - 1].entries.append(e); continue }
            let thisYear = calendar.isDate(e.at, equalTo: now, toGranularity: .year)
            let title = calendar.isDateInToday(e.at) ? "Today" : calendar.isDateInYesterday(e.at) ? "Yesterday"
                : e.at.formatted(thisYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
            out.append((day, title, [e]))
        }
        return out
    }
}

/// The list's heading, the same in Settings and on the privacy page.
struct AssistantActivityHeading: View {
    var body: some View {
        Text("What assistants have done").font(Typo.bodyMedium).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
    }
}

/// One entry: an eye for a look, a pencil for a change, what it did, and when.
private struct ActivityRow: View {
    let entry: AssistantActivity

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: entry.changed ? "pencil" : "eye")
                .font(.system(size: 11)).foregroundStyle(entry.changed ? Palette.acc : Palette.faint)
                .frame(width: 16).accessibilityLabel(entry.changed ? "Changed" : "Looked")
            Text(entry.sentence).font(Typo.secondary).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Text(when).font(Typo.secondary).foregroundStyle(Palette.mute).monospacedDigit()
        }
        .padding(.vertical, 6)
    }

    var when: String {
        let at = entry.at.formatted(date: .omitted, time: .shortened)
        let since = entry.since?.formatted(date: .omitted, time: .shortened) ?? at
        return since == at ? at : "\(since) – \(at)"
    }
}
