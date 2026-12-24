import Foundation
#if canImport(Android)
// Foundation brings in the C library on the Mac and Linux, not on Android.
import Android
#endif
import FinanceCore

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var current = ""
/// How many checks ran, here or in this run's workers, for the last line.
nonisolated(unsafe) var ran = 0
func expect(_ ok: Bool, _ msg: @autoclosure () -> String = "", file: StaticString = #file, line: UInt = #line) {
    if !ok { failures += 1; print("  ✘ \(current) line \(line) \(msg())") }
}
/// CHECKS=<text>[,<text>…] runs only the checks with one of those in their name, while working on one part.
let filter = CheckFilter(ProcessInfo.processInfo.environment["CHECKS"])
func run(_ name: String, _ body: () throws -> Void) {
    guard filter.includes(name) else { return }
    // Several copies of this program share the checks out (Workers.swift); this says whether this one runs it.
    guard Workers.take(name) else { return }
    ran += 1
    current = name
    let before = failures
    do { try body() } catch { failures += 1; print("  ✘ \(name) threw \(error)") }
    print(failures == before ? "✔ \(name)" : "✘ \(name)")
    Workers.finished(failed: failures - before)
}
// For a test copy of the app: FINANCES_WRITE_DEMO=<path> writes the made-up demo household there and stops.
// FINANCES_WRITE_STATE=<state> writes one of the documented states instead (docs/app-states.md).
if let path = ProcessInfo.processInfo.environment["FINANCES_WRITE_DEMO"] {
    let env = ProcessInfo.processInfo.environment
    // A named state is written for its own day, the one its facts are for; the demo on its own is for today.
    let day = env["FINANCES_TODAY"].flatMap { Day(iso: $0) } ?? (env["FINANCES_WRITE_STATE"] != nil ? AppStates.today : Day.today())
    // FINANCES_PLAY_TO_SHORT is the older name for the playToShort state.
    let id = env["FINANCES_WRITE_STATE"] ?? (env["FINANCES_PLAY_TO_SHORT"] != nil ? "playToShort" : "demo")
    guard let state = AppStates.state(id) else {
        print("No state called \(id). There's \(AppStates.all.map(\.id).joined(separator: ", ")).")
        exit(1)
    }
    guard var data = state.make(day) else {
        // Nothing is deleted here: the path might be someone's real file.
        let there = FileManager.default.fileExists(atPath: path)
        print(there ? "The \(id) state has no data file, and there's one at \(path). Open the app on a path with no file."
                    : "The \(id) state has no data file: open the app with FINANCES_DATA=\(path) as it is, with nothing there")
        exit(there ? 1 : 0)
    }
    // FINANCES_PROVINCE: living somewhere else, by its two-letter code (ON, QC), to see that province's screens.
    if let p = env["FINANCES_PROVINCE"].flatMap(Province.init(rawValue:)) { data.settings.home = p }
    try DataFile(url: URL(fileURLWithPath: path)).save(data)
    print("Wrote the \(id) state to \(path)")
    exit(0)
}
// `swift run EngineChecks states` prints the documented states, with their launch settings and facts, as JSON.
if CommandLine.arguments.contains("states") { statesReport(); exit(0) }
// Every checks type, each listing its own checks (CheckList.swift). `checkLists` is written at build time from the
// files' `extension X: CheckList {` lines (Tests/CheckListGen), so a new checks file needs no line here.
var checks: [Check] = checkLists.flatMap { list in list.checks.map { ("\(list.typeName).\($0.name)", $0.run) } }
checks.append(("CheckListChecks.everyCheckIsListed", { CheckListChecks().everyCheckIsListed(checkLists) }))
checks += ForecastSnapshotChecks.households.map { h in
    ("ForecastSnapshotChecks.unchanged.\(h)", { ForecastSnapshotChecks().unchanged(h) })
}
// Before any check runs: a name that matches nothing must not end in "passed".
let unmatched = filter.unmatched(in: checks.map(\.name))
guard unmatched.isEmpty else {
    for text in unmatched { print("✘ No check has “\(text)” in its name") }
    print("No checks were run")
    exit(1)
}
for c in checks { run(c.name, c.run) }
if CommandLine.arguments.contains("report") { report() }
if CommandLine.arguments.contains("budget") { budgetReport() }
if CommandLine.arguments.contains("retirement") { retirementReport() }
if CommandLine.arguments.contains("demo") { demoReport() }
if CommandLine.arguments.contains("demo-bills") { demoBillReport() }
if let i = CommandLine.arguments.firstIndex(of: "audit") { auditReport(CommandLine.arguments[i + 1]) }
if let i = CommandLine.arguments.firstIndex(of: "snapshot") { snapshotReport(CommandLine.arguments[i + 1]) }
if let i = CommandLine.arguments.firstIndex(of: "import") { importReport(Array(CommandLine.arguments[(i + 1)...])) }
print(filter.lastLine(ran: ran, failures: failures))
exit(failures == 0 ? 0 : 1)
