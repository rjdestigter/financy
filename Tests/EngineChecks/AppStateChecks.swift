import Foundation
import FinanceCore

/// The documented states (`AppStates`, docs/app-states.md) are what other versions of the app get checked against,
/// so they must be what they say, survive being saved and opened, and stay in step with the app and the docs.
struct AppStateChecks {
    /// The repository's root, found from this file, to read the app's screens and the docs.
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The app's screens, as `FINANCES_SCREEN` names them, read from the `Screen` enum in the app.
    static func appScreens() throws -> Set<String> {
        let text = try String(contentsOf: root.appendingPathComponent("Sources/Financy/RootView.swift"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.contains("enum Screen:") }),
              let cases = lines[start...].first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("case ") }) else { return [] }
        let names = cases.trimmingCharacters(in: .whitespaces).dropFirst("case ".count)
        return Set(names.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }

    func namesAreKnown() {
        let ids = AppStates.all.map(\.id)
        expect(Set(ids).count == ids.count, "two states share a name: \(ids)")
        guard let screens = try? Self.appScreens(), !screens.isEmpty else { expect(false, "couldn't read the app's screens"); return }
        for s in AppStates.all {
            if let screen = s.screen { expect(screens.contains(screen), "\(s.id) opens on \(screen), which the app doesn't have") }
            for f in s.facts(today: AppStates.today) {
                expect(f.screen == "setup" || screens.contains(f.screen), "\(s.id): \(f.label) is on \(f.screen), which the app doesn't have")
            }
        }
    }

    /// Each state's facts are there, and come out the same after its file is saved and read back, and after the
    /// file is opened a second time (what the app shows on its next launch).
    func everyStateHolds() throws {
        let day = AppStates.today
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("financy-states-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        for s in AppStates.all {
            let made = s.make(day)
            expect(s.hasData == (made != nil), "\(s.id) says hasData \(s.hasData)")
            let facts = s.facts(today: day)
            expect(!facts.isEmpty, "\(s.id) has no facts")
            expect(facts.allSatisfy { !$0.value.isEmpty && !$0.label.isEmpty }, "\(s.id) has an empty fact")
            expect(Set(facts.map { "\($0.screen)|\($0.label)" }).count == facts.count, "\(s.id) says one thing twice")
            guard var data = made else { continue }
            let file = DataFile(url: dir.appendingPathComponent("\(s.id).json"))
            try file.save(data)
            expect(s.facts(of: try file.load(), today: day) == facts, "\(s.id) reads back differently")
            AppStates.open(&data, today: day)
            expect(s.facts(of: data, today: day) == facts, "\(s.id) changes when it's opened again")
        }
    }

    func eachIsWhatItSays() {
        let day = AppStates.today
        func fact(_ s: AppState, _ label: String) -> String? { s.facts(today: day).first { $0.label == label }?.value }
        expect(AppStates.firstRun.make(day) == nil, "firstRun has a data file")
        let demo = AppStates.demo.facts(today: day)
        expect(demo.contains { $0.label.contains("lowest balance") }, "demo shows no low point")
        expect(fact(AppStates.demo, "Paid off, at the current plan") != nil, "demo shows no mortgage payoff")
        expect(fact(AppStates.playToShort, "Question about coming up short, at age") != nil, "playToShort isn't at a question about coming up short")
        // And straight from the plan, as the app opens it: the next question is the one about coming up short.
        if var data = AppStates.playToShort.make(day) {
            AppStates.open(&data, today: day)
            let q = data.playProjection(today: day).flatMap { data.nextPlayQuestion(today: day, projection: $0) }
            expect(q?.kind == .short, "playToShort's next question is \(q.map { "\($0.kind)" } ?? "none")")
        }
        expect(fact(AppStates.quebec, "Province") == "Quebec")
        expect(AppStates.quebec.facts(today: day).filter { $0.label == "Notice" }.allSatisfy { $0.value != "none" }, "quebec shows no notices")
    }

    /// Every state is in docs/app-states.md, so the list there is the whole list.
    func documented() throws {
        let doc = try String(contentsOf: Self.root.appendingPathComponent("docs/app-states.md"), encoding: .utf8)
        for s in AppStates.all { expect(doc.contains("`\(s.id)`"), "\(s.id) isn't in docs/app-states.md") }
    }
}

/// `swift run EngineChecks states`: every state with how to open the app in it and what it must show, as JSON.
func statesReport() {
    let day = AppStates.today
    let list: [[String: Any]] = AppStates.all.map { s in
        var env = ["FINANCES_DATA": "/tmp/financy-\(s.id).json", "FINANCES_TODAY": "\(day)"]
        if let screen = s.screen { env["FINANCES_SCREEN"] = screen }
        return [
            "id": s.id, "summary": s.summary, "today": "\(day)", "hasData": s.hasData, "launch": env,
            "write": s.hasData ? "FINANCES_WRITE_STATE=\(s.id) FINANCES_WRITE_DEMO=/tmp/financy-\(s.id).json FINANCES_TODAY=\(day) swift run EngineChecks" : NSNull(),
            "facts": s.facts(today: day).map { ["screen": $0.screen, "label": $0.label, "value": $0.value] },
        ]
    }
    let json = (try? JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    print(String(decoding: json, as: UTF8.self))
}

extension AppStateChecks: CheckList {
    static var checks: [Check] {
        [
            ("namesAreKnown", { AppStateChecks().namesAreKnown() }),
            ("everyStateHolds", { try AppStateChecks().everyStateHolds() }),
            ("eachIsWhatItSays", { AppStateChecks().eachIsWhatItSays() }),
            ("documented", { try AppStateChecks().documented() }),
        ]
    }
}
