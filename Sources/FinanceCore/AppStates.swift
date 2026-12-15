import Foundation

/// Named states the app can be opened in, each from a made-up data file, with what the screens must show in it.
///
/// They're for checking that a version of the app (this one after a change, or another one built on the same
/// engine) behaves the same: write a state's data file, open the app on it with the state's launch settings, and
/// compare what's on screen with the state's facts. The facts come from the engine, worked out the way the app
/// works them out, so they hold for any version that shows the same numbers. `docs/app-states.md` says how to use
/// them; `swift run EngineChecks states` prints them all.
public struct AppState: Sendable, Identifiable {
    /// Short and stable: what agents, scripts and the docs call it.
    public var id: String
    public var summary: String
    /// The screen the app opens on (`FINANCES_SCREEN`), or nil for the first-run setup.
    public var screen: String?
    /// False for a state that starts without a data file.
    public var hasData: Bool
    /// The data file, as of `today`; nil when the state starts without one.
    public var make: @Sendable (Day) -> AppData?

    /// One thing a screen must show in this state.
    public struct Fact: Sendable, Equatable, Codable {
        /// The screen it's on, as `FINANCES_SCREEN` names it, or "setup".
        public var screen: String
        public var label: String
        public var value: String
    }

    /// What the screens must show, as of `today`. Worked out from the data file after it's brought up to date and
    /// anything due is recorded, as the app does when it opens it.
    public func facts(today: Day) -> [Fact] { facts(of: make(today), today: today) }

    /// The facts for this state's data file as it was read back, to check that saving and opening it changes nothing.
    public func facts(of file: AppData?, today: Day) -> [Fact] {
        guard var data = file else {
            return [Fact(screen: "setup", label: "Opens on", value: "the first step of the setup, with no accounts")]
        }
        AppStates.open(&data, today: today)
        return AppStates.facts(data, today: today) + extraFacts(data, today)
    }

    var extraFacts: @Sendable (AppData, Day) -> [Fact] = { _, _ in [] }
}

public enum AppStates {
    /// The day every state is written for and checked on (`FINANCES_TODAY`). Fixed, so the facts don't move.
    public static let today = Day(2026, 12, 7)

    public static let all: [AppState] = [firstRun, demo, playToShort, quebec, toReview]

    public static func state(_ id: String) -> AppState? { all.first { $0.id == id } }

    /// A new household's first launch: no data file yet.
    public static let firstRun = AppState(
        id: "firstRun", summary: "First launch: no data file, so the app opens on the setup.",
        screen: nil, hasData: false, make: { _ in nil })

    /// The made-up demo household, in Alberta.
    public static let demo = AppState(
        id: "demo", summary: "The demo household: about two years of activity, a mortgage, pay, bills and investments.",
        screen: "overview", hasData: true, make: { Demo.make(today: $0) })

    /// The demo's plan played over, answered up to its first question about coming up short.
    public static let playToShort = AppState(
        id: "playToShort", summary: "The demo's plan played over up to its first question about coming up short.",
        screen: "retirement", hasData: true, make: { day in
            var data = Demo.make(today: day)
            data.startPlayOver()
            for _ in 0..<20 {
                guard let p = data.playProjection(today: day), let q = data.nextPlayQuestion(today: day, projection: p),
                      q.kind != .short, let a = q.accounts.first.flatMap({ data.account($0) }) else { break }
                _ = data.answerPlay(q, with: a, today: day)
            }
            return data
        },
        extraFacts: { data, day in
            // The question's card: "At 71 you start coming up short. You need about $1,234 a month."
            guard let plan = data.resolvedRetirement, let p = data.playProjection(today: day),
                  let q = data.nextPlayQuestion(today: day, projection: p), q.kind == .short else {
                return [AppState.Fact(screen: "retirement", label: "Question about coming up short", value: "none")]
            }
            return [
                AppState.Fact(screen: "retirement", label: "Question about coming up short, at age", value: "\(plan.age(on: q.date))"),
                AppState.Fact(screen: "retirement", label: "Question about coming up short, you need about", value: "\(Money.format(q.monthly, decimals: false)) a month"),
            ]
        })

    /// The demo household living in Quebec, whose own tax rules aren't built.
    public static let quebec = AppState(
        id: "quebec", summary: "The demo household in Quebec, where the screens say which rules aren't built.",
        screen: "pay", hasData: true, make: { day in
            var data = Demo.make(today: day)
            data.settings.home = .quebec
            return data
        },
        extraFacts: { data, _ in
            let home = data.settings.home
            return [
                AppState.Fact(screen: "settings", label: "Province", value: home.name),
                AppState.Fact(screen: "pay", label: "Notice", value: home.rulesNotice ?? "none"),
                AppState.Fact(screen: "retirement", label: "Notice", value: home.planNotice ?? "none"),
            ]
        })

    /// The demo just after an import: the last two weeks' card and everyday purchases wait on Overview's card and
    /// Import's queue, for a category, or for a look at how a payee rule filed them.
    public static let toReview = AppState(
        id: "toReview", summary: "The demo after an import, with two weeks of purchases to review, some filed by a rule.",
        screen: "importRules", hasData: true, make: { day in
            var data = Demo.make(today: day)
            let since = day.adding(days: -toReviewDays)
            for i in data.transactions.indices {
                let t = data.transactions[i]
                guard t.date >= since, t.amount < 0, !t.isManual, !t.isTransfer, !t.isSplit, t.ruleID == nil else { continue }
                if data.payeeRules.contains(where: { $0.files && $0.matches(data.bankWords(of: t) ?? t.payee, accountID: t.accountID) }) {
                    data.transactions[i].awaitReview()
                } else {
                    data.transactions[i].categoryID = nil
                    data.transactions[i].needsReview = true
                }
            }
            return data
        },
        extraFacts: { data, _ in
            let count = "\(data.toReviewCount)"
            return [
                AppState.Fact(screen: "overview", label: "To review", value: count),
                AppState.Fact(screen: "importRules", label: "To review", value: count),
                AppState.Fact(screen: "importRules", label: "Filed by your rules", value: "\(data.filedByRulesToReview)"),
            ]
        })

    /// How far back `toReview`'s import reaches.
    static let toReviewDays = 14

    /// What the app does to a data file when it opens it, before anything is shown.
    public static func open(_ data: inout AppData, today: Day) {
        _ = data.bringUpToDate(today: today)
        Manual.recordDue(in: &data, today: today)
    }

    /// The facts every state with data shares, written as the screens write them: each cash account's and card's
    /// balance today (Cash flow, with that account picked), the main chequing account's low point ahead (Overview),
    /// and when the mortgage is paid off. Money and month names follow the Mac's language, as on screen.
    static func facts(_ data: AppData, today: Day) -> [AppState.Fact] {
        let p = ProjectionEngine.project(data, today: today)
        var out: [AppState.Fact] = []
        // Every cash account and card, whether or not it counts toward cash on hand: Cash flow lists them all.
        for a in data.accounts where a.kind.isCash || a.kind == .creditCard {
            out.append(.init(screen: "cashFlow", label: "\(a.name), Today", value: Money.format(data.balanceToday(a, p, today: today))))
        }
        // Overview follows the first chequing account.
        let days = data.settings.lookAheadDays
        if let main = data.accounts.first(where: { $0.kind == .chequing }),
           let low = p.lowPoint(main.id, within: days, alert: main.lowBalanceAlert) {
            out.append(.init(screen: "overview", label: "\(main.name), lowest balance in the next \(days) days",
                             value: "\(Money.format(low.balance, decimals: false)) \(low.day == today ? "today" : "on \(low.day.short)")"))
        }
        if let payoff = p.mortgage?.payoffDate {
            out.append(.init(screen: "mortgage", label: "Paid off, at the current plan", value: payoff.monthNameYear))
        }
        return out
    }
}
