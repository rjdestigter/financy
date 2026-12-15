import Foundation
#if canImport(Android)
// Foundation brings in the C library on the Mac and Linux, not on Android.
import Android
#endif
import FinanceCore

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var current = ""
func expect(_ ok: Bool, _ msg: @autoclosure () -> String = "", file: StaticString = #file, line: UInt = #line) {
    if !ok { failures += 1; print("  ✘ \(current) line \(line) \(msg())") }
}
/// CHECKS=<text> runs only the checks with that in their name, while working on one part.
let only = ProcessInfo.processInfo.environment["CHECKS"].flatMap { $0.isEmpty ? nil : $0 }
func run(_ name: String, _ body: () throws -> Void) {
    if let only, !name.contains(only) { return }
    // Several copies of this program share the checks out (Workers.swift); this says whether this one runs it.
    guard Workers.take(name) else { return }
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
// Every checks type, in the order they run: each lists its own checks (CheckList.swift).
let checkLists: [any CheckList.Type] = [
    MobileChecks.self,
    StatColumnsChecks.self,
    MovedPaymentChecks.self,
    CardPaymentMoveChecks.self,
    BillAxisChecks.self,
    AccountFreshnessChecks.self,
    SafeToSpendChecks.self,
    PaydayCheckInChecks.self,
    ReceiptSplitChecks.self,
    RetirementKindChecks.self,
    ForecastStepChecks.self,
    AppStateChecks.self,
    ReviewQueueChecks.self,
    LearnedRuleChecks.self,
    BankDescriptionChecks.self,
    WholeRuleChecks.self,
    ReviewedStateChecks.self,
    DownloadPageChecks.self,
    DownloadsImportChecks.self,
    SuggestedRuleChecks.self,
    WhereItWentChecks.self,
    DayTests.self,
    DayClampedChecks.self,
    HolidayTests.self,
    ProvinceChecks.self,
    ScheduleTests.self,
    MortgageTests.self,
    ImportTests.self,
    PayeeRuleChecks.self,
    PayeeRuleImportChecks.self,
    StatementChecks.self,
    CSVChecks.self,
    CSVReaderChoiceChecks.self,
    StatementAccountChecks.self,
    RefusedFileChecks.self,
    SharedFileChecks.self,
    ImportAfterSetupChecks.self,
    BankFileDateChecks.self,
    DemoCardChecks.self,
    UnnamedFileChecks.self,
    StatementPlacementChecks.self,
    SetupChecks.self,
    RegularItemChecks.self,
    ProjectionTests.self,
    ManualTests.self,
    ManualEditChecks.self,
    InterestTests.self,
    InvestmentTests.self,
    LongRangeTests.self,
    AssetTests.self,
    AutoRecordTests.self,
    LateRecordingChecks.self,
    CategoryTests.self,
    SplitTests.self,
    BillTests.self,
    CatalogTests.self,
    BillFileTests.self,
    TypedInBalanceTests.self,
    BillPaymentTests.self,
    BillChecks.self,
    BudgetFromBillsTests.self,
    JobChecks.self,
    PayWorkingChecks.self,
    PayStoryChecks.self,
    ContributionChecks.self,
    RaiseChecks.self,
    PayProvinceChecks.self,
    QuebecPayChecks.self,
    ProvincialTaxChecks.self,
    SnapshotChecks.self,
    LedgerChecks.self,
    RelayChecks.self,
    SetupStatusChecks.self,
    SetupChecklistChecks.self,
    MortgageSetUpChecks.self,
    AssistantRegularChecks.self,
    ConnectChecks.self,
    ReadStatementChecks.self,
    AddAccountChecks.self,
    ReadChecks.self,
    ActChecks.self,
    AskChecks.self,
    AssistantReachChecks.self,
    AssistantActivityChecks.self,
    TransactionsCSVChecks.self,
    AssistantToolChecks.self,
    MortgageSplitTests.self,
    MortgageChecks.self,
    MortgageExtrasPlanChecks.self,
    ReceiptChecks.self,
    ReceiptCardChecks.self,
    AssistantTransactionChecks.self,
    PayrollTests.self,
    OneTimePayChecks.self,
    WealthsimpleTests.self,
    WealthsimpleHostChecks.self,
    InvestmentActivityChecks.self,
    InvestmentReportTests.self,
    InvestmentChecks.self,
    WealthsimpleSyncChecks.self,
    CardForecastChecks.self,
    ProfileTests.self,
    RateScenarioTests.self,
    RetirementTests.self,
    AutoPlanChecks.self,
    CoupleChecks.self,
    SeniorsChecks.self,
    MoneyOutChecks.self,
    WithdrawalChecks.self,
    RetirementLimitsChecks.self,
    OneForecastChecks.self,
    TakeHomePayChecks.self,
    PlanStartChecks.self,
    ScheduledMovesChecks.self,
    PlanEndChecks.self,
    TodaysDollarsChecks.self,
    BudgetPlanChecks.self,
    PotChecks.self,
    AddCategoryChecks.self,
    BudgetCountsChecks.self,
    BudgetPaymentChecks.self,
    BudgetForecastChecks.self,
    BudgetAccountChecks.self,
    ClearBudgetChecks.self,
    NotInBudgetChecks.self,
    BudgetPlacesChecks.self,
    BudgetSectionsChecks.self,
    SettingsPlanChecks.self,
    TypingRunChecks.self,
    VaryingBillChecks.self,
    DayToDayChecks.self,
    SameDayPaymentsChecks.self,
    SkippedBillChecks.self,
    SettlementChecks.self,
    NearestRowChecks.self,
    DeleteItemChecks.self,
    ScheduleChangeChecks.self,
    DaysOffChangeChecks.self,
    NoCategoryScheduledChecks.self,
    NotPlannedYetChecks.self,
    CountedOnTopChecks.self,
    DataUndoChecks.self,
    FieldNumberChecks.self,
    BudgetForecastAgreeChecks.self,
    ClosedMonthChecks.self,
    StatementAccountAgreeChecks.self,
    MonthCloseChecks.self,
    ClosedRunChecks.self,
    PlanPlayChecks.self,
    PayDayRuleChecks.self,
    ReadOnceChecks.self,
    BillRuleChecks.self,
    TermBillChecks.self,
    ScheduledItemChecks.self,
    RecordTransactionChecks.self,
    EditTransactionChecks.self,
    AssistantPayeeRuleChecks.self,
    AssistantCloseChecks.self,
    MortgageUpdateChecks.self,
    BalanceInterestChecks.self,
    IsoDayChecks.self,
    ManageCategoryChecks.self,
    RaiseToolChecks.self,
    PlanOverCoveringChecks.self,
    MostlyDepositsChecks.self,
    CoverItChecks.self,
    BudgetPlanToolChecks.self,
    CoverToolChecks.self,
    EditScheduledItemChecks.self,
    ScheduleTransferChecks.self,
]
for list in checkLists { for c in list.checks { run("\(list.typeName).\(c.name)", c.run) } }
run("CheckListChecks.everyCheckIsListed") { CheckListChecks().everyCheckIsListed(checkLists) }
for h in ForecastSnapshotChecks.households { run("ForecastSnapshotChecks.unchanged.\(h)") { ForecastSnapshotChecks().unchanged(h) } }
if CommandLine.arguments.contains("report") { report() }
if CommandLine.arguments.contains("budget") { budgetReport() }
if CommandLine.arguments.contains("retirement") { retirementReport() }
if CommandLine.arguments.contains("demo") { demoReport() }
if CommandLine.arguments.contains("demo-bills") { demoBillReport() }
if let i = CommandLine.arguments.firstIndex(of: "audit") { auditReport(CommandLine.arguments[i + 1]) }
if let i = CommandLine.arguments.firstIndex(of: "snapshot") { snapshotReport(CommandLine.arguments[i + 1]) }
if let i = CommandLine.arguments.firstIndex(of: "import") { importReport(Array(CommandLine.arguments[(i + 1)...])) }
print(failures == 0 ? (only.map { "Checks with “\($0)” in their name passed; the rest weren't run" } ?? "All checks passed") : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
