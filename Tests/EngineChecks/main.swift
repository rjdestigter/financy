import Foundation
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
run("RetirementKindChecks.kindsNameWhatTheyAre") { RetirementKindChecks().kindsNameWhatTheyAre() }
run("ForecastStepChecks.cardPaymentsOnTheirOwn") { ForecastStepChecks().cardPaymentsOnTheirOwn() }
run("ForecastStepChecks.planIncomesOnTheirOwn") { ForecastStepChecks().planIncomesOnTheirOwn() }
for h in ForecastSnapshotChecks.households { run("ForecastSnapshotChecks.unchanged.\(h)") { ForecastSnapshotChecks().unchanged(h) } }
run("AppStateChecks.namesAreKnown") { AppStateChecks().namesAreKnown() }
run("AppStateChecks.everyStateHolds") { try AppStateChecks().everyStateHolds() }
run("AppStateChecks.eachIsWhatItSays") { AppStateChecks().eachIsWhatItSays() }
run("AppStateChecks.documented") { try AppStateChecks().documented() }
run("DayTests.weekdays") { DayTests().weekdays() }
run("DayTests.roundTrip") { DayTests().roundTrip() }
run("DayTests.addMonthsClamps") { DayTests().addMonthsClamps() }
run("DayClampedChecks.everyMonth") { DayClampedChecks().everyMonth() }
run("DayClampedChecks.agreesAtReplacedSites") { DayClampedChecks().agreesAtReplacedSites() }
run("HolidayTests.alberta2027") { HolidayTests().alberta2027() }
run("HolidayTests.victoriaDayIsMondayBeforeMay25") { HolidayTests().victoriaDayIsMondayBeforeMay25() }
run("ProvinceChecks.olderFilesAreAlberta") { try ProvinceChecks().olderFilesAreAlberta() }
run("ProvinceChecks.thirteenWithNames") { ProvinceChecks().thirteenWithNames() }
run("ProvinceChecks.albertaIsAsItWas") { ProvinceChecks().albertaIsAsItWas() }
run("ProvinceChecks.statutoryDays2027") { ProvinceChecks().statutoryDays2027() }
run("ProvinceChecks.dates2027") { ProvinceChecks().dates2027() }
run("ProvinceChecks.banksCloseOnFederalDays") { ProvinceChecks().banksCloseOnFederalDays() }
run("ProvinceChecks.calendarFollowsTheProvince") { ProvinceChecks().calendarFollowsTheProvince() }
run("ProvinceChecks.novaScotiaRemembranceDayStaysOnItsDate") { ProvinceChecks().novaScotiaRemembranceDayStaysOnItsDate() }
run("ScheduleTests.salaryFollowsThePayrollCalendar") { ScheduleTests().salaryFollowsThePayrollCalendar() }
run("ScheduleTests.monthEndMovesToFriday") { ScheduleTests().monthEndMovesToFriday() }
run("ScheduleTests.familyDayMovesMidMonthPayment") { ScheduleTests().familyDayMovesMidMonthPayment() }
run("ScheduleTests.seventhMovesToMonday") { ScheduleTests().seventhMovesToMonday() }
run("ScheduleTests.seasonalAmountsWrapAroundYearEnd") { ScheduleTests().seasonalAmountsWrapAroundYearEnd() }
run("ScheduleTests.weeklyFromAnchor") { ScheduleTests().weeklyFromAnchor() }
run("MortgageTests.balancesAfterExtraPayments") { MortgageTests().balancesAfterExtraPayments() }
run("MortgageTests.dailyRate") { MortgageTests().dailyRate() }
run("MortgageTests.extrasPayOffEarlier") { MortgageTests().extrasPayOffEarlier() }
run("ImportTests.parsesAccountColumnCSV") { try ImportTests().parsesAccountColumnCSV() }
run("ImportTests.importMatchesAndDedupes") { try ImportTests().importMatchesAndDedupes() }
run("ImportTests.csvQuotes") { ImportTests().csvQuotes() }
run("PayeeRuleChecks.ruleFromAPayee") { PayeeRuleChecks().ruleFromAPayee() }
run("PayeeRuleChecks.newRuleFilesItsMatches") { PayeeRuleChecks().newRuleFilesItsMatches() }
run("PayeeRuleChecks.newRuleWithNoMatches") { PayeeRuleChecks().newRuleWithNoMatches() }
run("PayeeRuleChecks.newRuleForATransfer") { PayeeRuleChecks().newRuleForATransfer() }
run("PayeeRuleChecks.reapplyInOrder") { PayeeRuleChecks().reapplyInOrder() }
run("PayeeRuleChecks.reapplyToOneAccount") { PayeeRuleChecks().reapplyToOneAccount() }
run("PayeeRuleChecks.reapplyWithNoMatches") { try PayeeRuleChecks().reapplyWithNoMatches() }
run("PayeeRuleChecks.filingChangesNothingElse") { PayeeRuleChecks().filingChangesNothingElse() }
run("PayeeRuleImportChecks.importFilesByRule") { PayeeRuleImportChecks().importFilesByRule() }
run("PayeeRuleImportChecks.importFirstMatchWins") { PayeeRuleImportChecks().importFirstMatchWins() }
run("PayeeRuleImportChecks.importRuleKeptToOneAccount") { PayeeRuleImportChecks().importRuleKeptToOneAccount() }
run("PayeeRuleImportChecks.importMatchesAnyPartOfTheDescription") { PayeeRuleImportChecks().importMatchesAnyPartOfTheDescription() }
run("PayeeRuleImportChecks.importTransferHasNoCategory") { PayeeRuleImportChecks().importTransferHasNoCategory() }
run("PayeeRuleImportChecks.importTypedInEntryKeepsItsFiling") { PayeeRuleImportChecks().importTypedInEntryKeepsItsFiling() }
run("PayeeRuleImportChecks.reapplyFilesWhatImportLeft") { PayeeRuleImportChecks().reapplyFilesWhatImportLeft() }
run("PayeeRuleImportChecks.importPassesOverARuleWithNothingChosen") { PayeeRuleImportChecks().importPassesOverARuleWithNothingChosen() }
run("PayeeRuleImportChecks.importTypedInTransferKeepsItsFiling") { PayeeRuleImportChecks().importTypedInTransferKeepsItsFiling() }
run("StatementChecks.readsTheTaggedForm") { try StatementChecks().readsTheTaggedForm() }
run("StatementChecks.readsTheXMLForm") { try StatementChecks().readsTheXMLForm() }
run("StatementChecks.importsAndSetsBalances") { try StatementChecks().importsAndSetsBalances() }
run("StatementChecks.overlappingDownloadAddsOnlyWhatIsNew") { try StatementChecks().overlappingDownloadAddsOnlyWhatIsNew() }
run("StatementChecks.characterReferences") { try StatementChecks().characterReferences() }
run("StatementChecks.balanceKeepsItsOwnDay") { try StatementChecks().balanceKeepsItsOwnDay() }
run("StatementChecks.sameIdsInTwoAccounts") { try StatementChecks().sameIdsInTwoAccounts() }
run("StatementChecks.unknownAndEmpty") { try StatementChecks().unknownAndEmpty() }
run("StatementChecks.olderEncodings") { try StatementChecks().olderEncodings() }
run("CSVChecks.dates") { CSVChecks().dates() }
run("CSVChecks.amounts") { CSVChecks().amounts() }
run("CSVChecks.separators") { CSVChecks().separators() }
run("CSVChecks.columnsWithoutAHeader") { CSVChecks().columnsWithoutAHeader() }
run("CSVChecks.columnsByName") { CSVChecks().columnsByName() }
run("CSVChecks.doubts") { CSVChecks().doubts() }
run("CSVChecks.oneSideEmpty") { CSVChecks().oneSideEmpty() }
run("CSVChecks.whatDoesNotFit") { CSVChecks().whatDoesNotFit() }
run("CSVChecks.savedLayoutReadsTheNextFile") { try CSVChecks().savedLayoutReadsTheNextFile() }
run("CSVChecks.sameLayoutOnTwoAccounts") { try CSVChecks().sameLayoutOnTwoAccounts() }
run("CSVChecks.fileThatNamesItsAccounts") { try CSVChecks().fileThatNamesItsAccounts() }
run("CSVChecks.eachAccountInItsOwnOrder") { try CSVChecks().eachAccountInItsOwnOrder() }
run("CSVChecks.besideTheReadyMadeReaders") { try CSVChecks().besideTheReadyMadeReaders() }
run("CSVReaderChoiceChecks.accountColumnFileGoesToItsReader") { try CSVReaderChoiceChecks().accountColumnFileGoesToItsReader() }
run("CSVReaderChoiceChecks.headerlessCardFileGoesToItsReader") { try CSVReaderChoiceChecks().headerlessCardFileGoesToItsReader() }
run("CSVReaderChoiceChecks.headerlessChequingFileGoesToItsReader") { try CSVReaderChoiceChecks().headerlessChequingFileGoesToItsReader() }
run("CSVReaderChoiceChecks.fileWithHeadingsGoesToTheGuess") { try CSVReaderChoiceChecks().fileWithHeadingsGoesToTheGuess() }
run("CSVReaderChoiceChecks.filesTheHeaderlessReaderLeavesToTheGuess") { try CSVReaderChoiceChecks().filesTheHeaderlessReaderLeavesToTheGuess() }
run("CSVReaderChoiceChecks.dateOrderFromOneDate") { try CSVReaderChoiceChecks().dateOrderFromOneDate() }
run("CSVReaderChoiceChecks.keptLayoutComesBeforeTheHeaderlessReader") { try CSVReaderChoiceChecks().keptLayoutComesBeforeTheHeaderlessReader() }
run("CSVReaderChoiceChecks.headerlessWithBalanceGoesToTheGuess") { try CSVReaderChoiceChecks().headerlessWithBalanceGoesToTheGuess() }
run("CSVReaderChoiceChecks.headerlessSignedAmountGoesToTheGuess") { try CSVReaderChoiceChecks().headerlessSignedAmountGoesToTheGuess() }
run("CSVReaderChoiceChecks.amountInTheSecondColumnGoesToTheGuess") { try CSVReaderChoiceChecks().amountInTheSecondColumnGoesToTheGuess() }
run("CSVReaderChoiceChecks.headerlessReaderKeepsItsOwnFiles") { try CSVReaderChoiceChecks().headerlessReaderKeepsItsOwnFiles() }
run("CSVReaderChoiceChecks.headerlessReaderLeavesFilesItWouldMisread") { try CSVReaderChoiceChecks().headerlessReaderLeavesFilesItWouldMisread() }
run("CSVReaderChoiceChecks.debitCreditColumnIsSigned") { try CSVReaderChoiceChecks().debitCreditColumnIsSigned() }
run("StatementAccountChecks.fromAStatementThatSaysWhatItIs") { try StatementAccountChecks().fromAStatementThatSaysWhatItIs() }
run("StatementAccountChecks.starredOutCards") { StatementAccountChecks().starredOutCards() }
run("StatementAccountChecks.balanceDatedAhead") { try StatementAccountChecks().balanceDatedAhead() }
run("StatementAccountChecks.kinds") { StatementAccountChecks().kinds() }
run("StatementAccountChecks.accountsThatShareANumber") { StatementAccountChecks().accountsThatShareANumber() }
run("StatementAccountChecks.keyThatFitsTwo") { StatementAccountChecks().keyThatFitsTwo() }
run("StatementAccountChecks.fromACSVThatNamesNoAccount") { try StatementAccountChecks().fromACSVThatNamesNoAccount() }
run("StatementAccountChecks.fromACSVThatNamesItsAccounts") { try StatementAccountChecks().fromACSVThatNamesItsAccounts() }
run("StatementAccountChecks.tiedToAnAccountThatIsThere") { try StatementAccountChecks().tiedToAnAccountThatIsThere() }
run("StatementAccountChecks.whatIsLeftAlone") { try StatementAccountChecks().whatIsLeftAlone() }
run("RefusedFileChecks.damagedIsNeverWritten") { try RefusedFileChecks().damagedIsNeverWritten() }
run("RefusedFileChecks.backupsAreKeptToo") { try RefusedFileChecks().backupsAreKeptToo() }
run("RefusedFileChecks.newerIsRefusedByName") { try RefusedFileChecks().newerIsRefusedByName() }
run("RefusedFileChecks.readableStillSaves") { try RefusedFileChecks().readableStillSaves() }
run("RefusedFileChecks.missingIsMade") { try RefusedFileChecks().missingIsMade() }
run("ImportAfterSetupChecks.unknownHeadingsAfterSetup") { try ImportAfterSetupChecks().unknownHeadingsAfterSetup() }
run("ImportAfterSetupChecks.unsureLayoutIsRefused") { try ImportAfterSetupChecks().unsureLayoutIsRefused() }
run("ImportAfterSetupChecks.fileNameSaysTheKind") { try ImportAfterSetupChecks().fileNameSaysTheKind() }
run("ImportAfterSetupChecks.secondAccountWithTheSameHeadings") { try ImportAfterSetupChecks().secondAccountWithTheSameHeadings() }
run("ImportAfterSetupChecks.secondAccountFillsAnEmptyOne") { try ImportAfterSetupChecks().secondAccountFillsAnEmptyOne() }
run("ImportAfterSetupChecks.moreOfTheSameAccount") { try ImportAfterSetupChecks().moreOfTheSameAccount() }
run("ImportAfterSetupChecks.laidOutLikeTwoAccounts") { try ImportAfterSetupChecks().laidOutLikeTwoAccounts() }
run("ImportAfterSetupChecks.laterFileWithAnotherBalance") { try ImportAfterSetupChecks().laterFileWithAnotherBalance() }
run("ImportAfterSetupChecks.laterFileRowsLandOnce") { try ImportAfterSetupChecks().laterFileRowsLandOnce() }
run("ImportAfterSetupChecks.laterFileAfterAGapIsStillMoreOfIt") { try ImportAfterSetupChecks().laterFileAfterAGapIsStillMoreOfIt() }
run("ImportAfterSetupChecks.laterFileWithAnotherBalanceAtSetup") { ImportAfterSetupChecks().laterFileWithAnotherBalanceAtSetup() }
run("IsoDayChecks.impossibleDatesAreRefused") { IsoDayChecks().impossibleDatesAreRefused() }
run("IsoDayChecks.dataFileStillOpens") { try IsoDayChecks().dataFileStillOpens() }
run("BankFileDateChecks.impossibleDatesAreRefused") { BankFileDateChecks().impossibleDatesAreRefused() }
run("BankFileDateChecks.ofxOtherDates") { BankFileDateChecks().ofxOtherDates() }
run("BankFileDateChecks.realDatesStillRead") { try BankFileDateChecks().realDatesStillRead() }
run("BankFileDateChecks.refusedFileChangesNothing") { BankFileDateChecks().refusedFileChangesNothing() }
run("BankFileDateChecks.keptLayoutEdges") { try BankFileDateChecks().keptLayoutEdges() }
run("BankFileDateChecks.refusalWording") { BankFileDateChecks().refusalWording() }
run("DemoCardChecks.visaOwesItsStatementAndSince") { DemoCardChecks().visaOwesItsStatementAndSince() }
run("DemoCardChecks.cardsOweTheirEntries") { DemoCardChecks().cardsOweTheirEntries() }
run("ImportAfterSetupChecks.tiedAccountsAreRefused") { try ImportAfterSetupChecks().tiedAccountsAreRefused() }
run("UnnamedFileChecks.newerDownloadAfterSetup") { try UnnamedFileChecks().newerDownloadAfterSetup() }
run("UnnamedFileChecks.twoAccountsStayApart") { try UnnamedFileChecks().twoAccountsStayApart() }
run("UnnamedFileChecks.noDaysInCommon") { try UnnamedFileChecks().noDaysInCommon() }
run("UnnamedFileChecks.besideANamedAccount") { try UnnamedFileChecks().besideANamedAccount() }
run("UnnamedFileChecks.standInAsAnImportKey") { try UnnamedFileChecks().standInAsAnImportKey() }
run("UnnamedFileChecks.emptyAccountColumn") { try UnnamedFileChecks().emptyAccountColumn() }
run("UnnamedFileChecks.partlyNamed") { try UnnamedFileChecks().partlyNamed() }
run("StatementPlacementChecks.firstFile") { try StatementPlacementChecks().firstFile() }
run("StatementPlacementChecks.moreOfAnAccount") { try StatementPlacementChecks().moreOfAnAccount() }
run("StatementPlacementChecks.doubtsKeepTheAnswer") { try StatementPlacementChecks().doubtsKeepTheAnswer() }
run("StatementPlacementChecks.noHeadingsAndNoAccount") { try StatementPlacementChecks().noHeadingsAndNoAccount() }
run("StatementPlacementChecks.nothingToPlace") { StatementPlacementChecks().nothingToPlace() }
run("SetupChecks.province") { SetupChecks().province() }
run("SetupChecks.statementsBecomeAccounts") { SetupChecks().statementsBecomeAccounts() }
run("SetupChecks.filesThatAreNotRead") { SetupChecks().filesThatAreNotRead() }
run("SetupChecks.filesThatNameNoAccount") { SetupChecks().filesThatNameNoAccount() }
run("SetupChecks.accountsByHand") { SetupChecks().accountsByHand() }
run("SetupChecks.balanceTypedIn") { SetupChecks().balanceTypedIn() }
run("SetupChecks.throughToTheForecast") { SetupChecks().throughToTheForecast() }
run("SetupChecks.cardsAsked") { SetupChecks().cardsAsked() }
run("SetupChecks.nextSteps") { SetupChecks().nextSteps() }
run("SetupChecks.headerlessWithoutAnAccount") { SetupChecks().headerlessWithoutAnAccount() }
run("SetupChecks.eitherFileFirst") { SetupChecks().eitherFileFirst() }
run("SetupChecks.ownLayoutOrNone") { SetupChecks().ownLayoutOrNone() }
run("SetupChecks.carriesOnFromTheBalance") { SetupChecks().carriesOnFromTheBalance() }
run("SetupChecks.whichOfTwoAccounts") { SetupChecks().whichOfTwoAccounts() }
run("SetupChecks.layoutOfItsOwn") { SetupChecks().layoutOfItsOwn() }
run("SetupChecks.namedByItsFile") { SetupChecks().namedByItsFile() }
run("SetupChecks.headingsAndNothingElse") { SetupChecks().headingsAndNothingElse() }
run("SetupChecks.headerlessAmongTheirOwn") { SetupChecks().headerlessAmongTheirOwn() }
run("SetupChecks.namedAccountsKeepTheirChanges") { SetupChecks().namedAccountsKeepTheirChanges() }
run("SetupChecks.balanceFromAnyFile") { SetupChecks().balanceFromAnyFile() }
run("SetupChecks.foundThenWorkedOutAgain") { SetupChecks().foundThenWorkedOutAgain() }
run("SetupChecks.ticksFollowTheirItems") { SetupChecks().ticksFollowTheirItems() }
run("SetupChecks.newFindingsWaitToBeSeen") { SetupChecks().newFindingsWaitToBeSeen() }
run("SetupChecks.changedInPlace") { SetupChecks().changedInPlace() }
run("SetupChecks.starterInUse") { SetupChecks().starterInUse() }
run("SetupChecks.forecastAsTheAccountSeesIt") { SetupChecks().forecastAsTheAccountSeesIt() }
run("RegularItemChecks.findsTheDemoSchedule") { RegularItemChecks().findsTheDemoSchedule() }
run("RegularItemChecks.schedules") { RegularItemChecks().schedules() }
run("RegularItemChecks.firstOneMoved") { RegularItemChecks().firstOneMoved() }
run("RegularItemChecks.textThatFindsTheNextOne") { RegularItemChecks().textThatFindsTheNextOne() }
run("RegularItemChecks.whatIsNotRegular") { RegularItemChecks().whatIsNotRegular() }
run("RegularItemChecks.amounts") { RegularItemChecks().amounts() }
run("RegularItemChecks.twoOfTheSame") { RegularItemChecks().twoOfTheSame() }
run("RegularItemChecks.oneScheduledOfTwo") { RegularItemChecks().oneScheduledOfTwo() }
run("RegularItemChecks.transfers") { RegularItemChecks().transfers() }
run("RegularItemChecks.transfersToTwoAccounts") { RegularItemChecks().transfersToTwoAccounts() }
run("RegularItemChecks.schedulingOne") { RegularItemChecks().schedulingOne() }
run("RegularItemChecks.importingAScheduledTransfer") { RegularItemChecks().importingAScheduledTransfer() }
run("RegularItemChecks.transferOutOfAnInvestmentOrLoan") { RegularItemChecks().transferOutOfAnInvestmentOrLoan() }
run("RegularItemChecks.transferOutOfAnInvestmentAddsUp") { RegularItemChecks().transferOutOfAnInvestmentAddsUp() }
run("RegularItemChecks.codeJoinedToTheMerchant") { RegularItemChecks().codeJoinedToTheMerchant() }
run("ProjectionTests.projectsAndFindsLowPoint") { ProjectionTests().projectsAndFindsLowPoint() }
run("ManualTests.cardPaymentClearsCard") { ManualTests().cardPaymentClearsCard() }
run("ManualTests.markAsPaidTakesItOffTheForecast") { ManualTests().markAsPaidTakesItOffTheForecast() }
run("ManualTests.skipAndRestore") { ManualTests().skipAndRestore() }
run("ManualTests.statementReplacesTypedEntry") { try ManualTests().statementReplacesTypedEntry() }
run("ManualEditChecks.loanPaymentKeepsItsCategory") { ManualEditChecks().loanPaymentKeepsItsCategory() }
run("ManualEditChecks.otherTransfersHaveNone") { ManualEditChecks().otherTransfersHaveNone() }
run("ManualEditChecks.importedChangesOnlyItsFiling") { ManualEditChecks().importedChangesOnlyItsFiling() }
run("ManualEditChecks.editingKeepsItsTime") { ManualEditChecks().editingKeepsItsTime() }
run("ManualEditChecks.transferOpensFromWhereItLeft") { ManualEditChecks().transferOpensFromWhereItLeft() }
run("ManualEditChecks.withoutADescription") { ManualEditChecks().withoutADescription() }
run("ManualEditChecks.linksLinesAndFindsReceipts") { ManualEditChecks().linksLinesAndFindsReceipts() }
run("InterestTests.paidMonthlyOnDailyBalance") { InterestTests().paidMonthlyOnDailyBalance() }
run("InvestmentTests.growsWithContributions") { InvestmentTests().growsWithContributions() }
run("LongRangeTests.paymentsStopAtPayoff") { LongRangeTests().paymentsStopAtPayoff() }
run("AssetTests.changesByYearlyRate") { AssetTests().changesByYearlyRate() }
run("AutoRecordTests.recordsDueOccurrencesOnce") { AutoRecordTests().recordsDueOccurrencesOnce() }
run("LateRecordingChecks.recordedHoweverLate") { LateRecordingChecks().recordedHoweverLate() }
run("LateRecordingChecks.sameAsOpenedEveryDay") { LateRecordingChecks().sameAsOpenedEveryDay() }
run("LateRecordingChecks.onlySinceLastOpened") { LateRecordingChecks().onlySinceLastOpened() }
run("LateRecordingChecks.withStatementsAndBalances") { LateRecordingChecks().withStatementsAndBalances() }
run("LateRecordingChecks.workedOutOnTheDay") { LateRecordingChecks().workedOutOnTheDay() }
run("LateRecordingChecks.clockSetBack") { LateRecordingChecks().clockSetBack() }
run("CategoryTests.migratesGroupsToTree") { CategoryTests().migratesGroupsToTree() }
run("CategoryTests.editsTheTree") { CategoryTests().editsTheTree() }
run("CategoryTests.linesKeepTheirCategory") { CategoryTests().linesKeepTheirCategory() }
run("SplitTests.linesCountUnderTheirCategories") { SplitTests().linesCountUnderTheirCategories() }
run("SplitTests.statementKeepsLines") { try SplitTests().statementKeepsLines() }
run("BillTests.estimatesEachLine") { BillTests().estimatesEachLine() }
run("BillTests.forecastUsesBillsThenTheEstimate") { BillTests().forecastUsesBillsThenTheEstimate() }
run("BillTests.fitsTheTemplateToBills") { BillTests().fitsTheTemplateToBills() }
run("BillTests.paymentTakesTheBillsLines") { BillTests().paymentTakesTheBillsLines() }
run("BillTests.untaxedLinesStayOutOfTax") { BillTests().untaxedLinesStayOutOfTax() }
run("CatalogTests.readsAndChecksReceipts") { try CatalogTests().readsAndChecksReceipts() }
run("CatalogTests.matchesAndSplits") { try CatalogTests().matchesAndSplits() }
run("CatalogTests.waitsForTheStatement") { try CatalogTests().waitsForTheStatement() }
run("CatalogTests.linksMergesAndRecordsCash") { try CatalogTests().linksMergesAndRecordsCash() }
run("CatalogTests.returnsAreNotPurchases") { CatalogTests().returnsAreNotPurchases() }
run("BillFileTests.readsAndFiles") { try BillFileTests().readsAndFiles() }
run("BillFileTests.setsUpABillerAndFilesBills") { try BillFileTests().setsUpABillerAndFilesBills() }
run("BillFileTests.keepsTheBillsDocument") { try BillFileTests().keepsTheBillsDocument() }
run("TypedInBalanceTests.oldEntriesDontMoveTheBalance") { TypedInBalanceTests().oldEntriesDontMoveTheBalance() }
run("BillPaymentTests.billUpdatesARecordedPayment") { try BillPaymentTests().billUpdatesARecordedPayment() }
run("BillPaymentTests.statementReplacesAnEstimatedPayment") { BillPaymentTests().statementReplacesAnEstimatedPayment() }
run("BillChecks.templateLinesFiled") { try BillChecks().templateLinesFiled() }
run("BillChecks.lineNotOnTheTemplate") { try BillChecks().lineNotOnTheTemplate() }
run("BillChecks.ratesAndNextEstimateFromReadings") { try BillChecks().ratesAndNextEstimateFromReadings() }
run("BillChecks.forecastTakesTheBillsAmount") { try BillChecks().forecastTakesTheBillsAmount() }
run("BillChecks.correctedCopySameDate") { try BillChecks().correctedCopySameDate() }
run("BillChecks.billOnThePaymentDayAndMonthEnd") { try BillChecks().billOnThePaymentDayAndMonthEnd() }
run("BillChecks.paymentAfterTheBillLinksAndSplits") { try BillChecks().paymentAfterTheBillLinksAndSplits() }
run("BillChecks.paymentBeforeTheBillCloseToTheEstimate") { try BillChecks().paymentBeforeTheBillCloseToTheEstimate() }
run("BillChecks.oneOffFeeLeavesTheGSTRate") { try BillChecks().oneOffFeeLeavesTheGSTRate() }
run("BillChecks.useOnlyOnTheUsageLine") { try BillChecks().useOnlyOnTheUsageLine() }
run("BillChecks.useFromUsageLinesThatDiffer") { try BillChecks().useFromUsageLinesThatDiffer() }
run("BillChecks.paymentBeforeTheBillSplitByItsLines") { try BillChecks().paymentBeforeTheBillSplitByItsLines() }
run("BillChecks.paymentBeforeTheBillFarFromTheEstimate") { try BillChecks().paymentBeforeTheBillFarFromTheEstimate() }
run("BudgetFromBillsTests.plansFromBills") { BudgetFromBillsTests().plansFromBills() }
run("JobChecks.risingAmounts") { JobChecks().risingAmounts() }
run("JobChecks.secondJobPays") { JobChecks().secondJobPays() }
run("JobChecks.secondJobInRetirement") { JobChecks().secondJobInRetirement() }
run("JobChecks.statementsFileToTheirJob") { try JobChecks().statementsFileToTheirJob() }
run("PayWorkingChecks.matchesTheRows") { PayWorkingChecks().matchesTheRows() }
run("PayWorkingChecks.taxAddsUp") { PayWorkingChecks().taxAddsUp() }
run("PayWorkingChecks.stopsAtTheMaximum") { PayWorkingChecks().stopsAtTheMaximum() }
run("PayWorkingChecks.fromTheGrossSet") { PayWorkingChecks().fromTheGrossSet() }
run("PayWorkingChecks.quebecEmployer") { PayWorkingChecks().quebecEmployer() }
run("PayWorkingChecks.smallPay") { PayWorkingChecks().smallPay() }
run("PayWorkingChecks.exactRates") { PayWorkingChecks().exactRates() }
run("PayWorkingChecks.ontarioSurtax") { PayWorkingChecks().ontarioSurtax() }
run("PayStoryChecks.addsUp") { PayStoryChecks().addsUp() }
run("PayStoryChecks.firstPayOfTheYear") { PayStoryChecks().firstPayOfTheYear() }
run("PayStoryChecks.finishingPays") { PayStoryChecks().finishingPays() }
run("PayStoryChecks.quebecHasNoSteps") { PayStoryChecks().quebecHasNoSteps() }
run("PayStoryChecks.bonusInTheYear") { try PayStoryChecks().bonusInTheYear() }
run("PayStoryChecks.raiseOnlyWhenItsAllTheRaise") { try PayStoryChecks().raiseOnlyWhenItsAllTheRaise() }
run("PayStoryChecks.januaryWithoutAReset") { PayStoryChecks().januaryWithoutAReset() }
run("PayStoryChecks.aPauseIsntDone") { PayStoryChecks().aPauseIsntDone() }
run("PayStoryChecks.raiseForALaterStart") { PayStoryChecks().raiseForALaterStart() }
run("PayStoryChecks.secondAmountGoesOn") { PayStoryChecks().secondAmountGoesOn() }
run("PayStoryChecks.whatIf") { PayStoryChecks().whatIf() }
run("PayStoryChecks.rrspRoom") { PayStoryChecks().rrspRoom() }
run("ContributionChecks.firstPayOfTheYear") { ContributionChecks().firstPayOfTheYear() }
run("ContributionChecks.reachingTheMaximum") { ContributionChecks().reachingTheMaximum() }
run("ContributionChecks.statementsAndForecasts") { ContributionChecks().statementsAndForecasts() }
run("ContributionChecks.underTheExemption") { ContributionChecks().underTheExemption() }
run("ContributionChecks.statementsYearToDate") { try ContributionChecks().statementsYearToDate() }
run("ContributionChecks.statementWithoutYearToDate") { try ContributionChecks().statementWithoutYearToDate() }
run("ContributionChecks.cpp2LineBeforeItStarts") { ContributionChecks().cpp2LineBeforeItStarts() }
run("RaiseChecks.recordsOnlyAfterTheStatements") { RaiseChecks().recordsOnlyAfterTheStatements() }
run("RaiseChecks.forecastFromTheRaise") { RaiseChecks().forecastFromTheRaise() }
run("RaiseChecks.statementsTakeOver") { try RaiseChecks().statementsTakeOver() }
run("RaiseChecks.grossSetKeepsRaises") { RaiseChecks().grossSetKeepsRaises() }
run("RaiseChecks.sameGrossTakesOver") { try RaiseChecks().sameGrossTakesOver() }
run("RaiseChecks.statementStepsDontHoldRaises") { try RaiseChecks().statementStepsDontHoldRaises() }
run("RaiseChecks.needsASalary") { RaiseChecks().needsASalary() }
run("RaiseChecks.firstStatementReplacesTheGrossSet") { try RaiseChecks().firstStatementReplacesTheGrossSet() }
run("RaiseChecks.notWhereABonusWas") { try RaiseChecks().notWhereABonusWas() }
run("RaiseChecks.bonusAfterARaise") { try RaiseChecks().bonusAfterARaise() }
run("RaiseChecks.statementStepUnderARaise") { try RaiseChecks().statementStepUnderARaise() }
run("RaiseChecks.replacedRaiseIsSaid") { try RaiseChecks().replacedRaiseIsSaid() }
run("RaiseChecks.onlyRecordedRaisesAreSaid") { try RaiseChecks().onlyRecordedRaisesAreSaid() }
run("PayProvinceChecks.quebecLinesFit") { try PayProvinceChecks().quebecLinesFit() }
run("PayProvinceChecks.qpipStopsAtItsMaximum") { try PayProvinceChecks().qpipStopsAtItsMaximum() }
run("PayProvinceChecks.employerMatchInFrench") { try PayProvinceChecks().employerMatchInFrench() }
run("PayProvinceChecks.otherProvinces") { try PayProvinceChecks().otherProvinces() }
run("PayProvinceChecks.worksInQuebec") { try PayProvinceChecks().worksInQuebec() }
run("PayProvinceChecks.quebecComparedWithQPP") { try PayProvinceChecks().quebecComparedWithQPP() }
run("PayProvinceChecks.provinceInContext") { try PayProvinceChecks().provinceInContext() }
run("PayProvinceChecks.taxEstimateByProvince") { try PayProvinceChecks().taxEstimateByProvince() }
run("PayProvinceChecks.calculatorCheckCountsTheYearSoFar") { try PayProvinceChecks().calculatorCheckCountsTheYearSoFar() }
run("QuebecPayChecks.takesQPPAndQuebecEI") { QuebecPayChecks().takesQPPAndQuebecEI() }
run("QuebecPayChecks.takesThe2026Figures") { QuebecPayChecks().takesThe2026Figures() }
run("QuebecPayChecks.stopsAtQuebecsMaximums") { QuebecPayChecks().stopsAtQuebecsMaximums() }
run("QuebecPayChecks.estimateHoldsToQuebecsMaximums") { QuebecPayChecks().estimateHoldsToQuebecsMaximums() }
run("QuebecPayChecks.elsewhereKeepsCPP") { QuebecPayChecks().elsewhereKeepsCPP() }
run("QuebecPayChecks.quebecHomeSaysQPP") { QuebecPayChecks().quebecHomeSaysQPP() }
run("ProvincialTaxChecks.tablesHoldTogether") { ProvincialTaxChecks().tablesHoldTogether() }
run("ProvincialTaxChecks.ontario") { ProvincialTaxChecks().ontario() }
run("ProvincialTaxChecks.britishColumbia") { ProvincialTaxChecks().britishColumbia() }
run("ProvincialTaxChecks.basicAmounts") { ProvincialTaxChecks().basicAmounts() }
run("ProvincialTaxChecks.withheldMidYear") { ProvincialTaxChecks().withheldMidYear() }
run("ProvincialTaxChecks.quebecGetsAlbertas") { ProvincialTaxChecks().quebecGetsAlbertas() }
run("ProvincialTaxChecks.payFollowsTheProvince") { ProvincialTaxChecks().payFollowsTheProvince() }
run("ProvincialTaxChecks.matchesTheCRACalculator") { ProvincialTaxChecks().matchesTheCRACalculator() }
run("ProvincialTaxChecks.seniorsCredits") { ProvincialTaxChecks().seniorsCredits() }
run("JobChecks.everydayAccountsCount") { JobChecks().everydayAccountsCount() }
run("JobChecks.futureJobStartsAtItsGross") { JobChecks().futureJobStartsAtItsGross() }
run("JobChecks.scheduledPayShowsItsNetPay") { JobChecks().scheduledPayShowsItsNetPay() }
run("SnapshotChecks.balancesAddUp") { SnapshotChecks().balancesAddUp() }
run("SnapshotChecks.pastBalances") { SnapshotChecks().pastBalances() }
run("SnapshotChecks.totals") { SnapshotChecks().totals() }
run("SnapshotChecks.weekStarts") { SnapshotChecks().weekStarts() }
run("SnapshotChecks.months") { SnapshotChecks().months() }
run("LedgerChecks.pastRows") { LedgerChecks().pastRows() }
run("LedgerChecks.aheadRows") { LedgerChecks().aheadRows() }
run("LedgerChecks.skippedRows") { LedgerChecks().skippedRows() }
run("LedgerChecks.billNotes") { LedgerChecks().billNotes() }
run("LedgerChecks.monthTotals") { LedgerChecks().monthTotals() }
run("LedgerChecks.aheadTotals") { LedgerChecks().aheadTotals() }
run("RelayChecks.toolList") { RelayChecks().toolList() }
run("RelayChecks.prompts") { RelayChecks().prompts() }
run("RelayChecks.versions") { try RelayChecks().versions() }
run("RelayChecks.socketRoundTrip") { try RelayChecks().socketRoundTrip() }
run("RelayChecks.inbox") { try RelayChecks().inbox() }
run("RelayChecks.client") { try RelayChecks().client() }
run("RelayChecks.presence") { RelayChecks().presence() }
run("SetupStatusChecks.newProfile") { SetupStatusChecks().newProfile() }
run("SetupStatusChecks.typedInByHand") { SetupStatusChecks().typedInByHand() }
run("SetupStatusChecks.emptyAccountsOfTheirOwn") { try SetupStatusChecks().emptyAccountsOfTheirOwn() }
run("SetupStatusChecks.onlyWhatStillRepeats") { try SetupStatusChecks().onlyWhatStillRepeats() }
run("SetupStatusChecks.wholeHousehold") { SetupStatusChecks().wholeHousehold() }
run("SetupStatusChecks.statementsBehind") { SetupStatusChecks().statementsBehind() }
run("SetupStatusChecks.noAmounts") { try SetupStatusChecks().noAmounts() }
run("SetupStatusChecks.listed") { SetupStatusChecks().listed() }
run("SetupStatusChecks.budgetPlanned") { SetupStatusChecks().budgetPlanned() }
run("SetupChecklistChecks.nothingYet") { SetupChecklistChecks().nothingYet() }
run("SetupChecklistChecks.fillsInAsItGoes") { try SetupChecklistChecks().fillsInAsItGoes() }
run("SetupChecklistChecks.everythingThere") { SetupChecklistChecks().everythingThere() }
run("MortgageSetUpChecks.fromItsStatement") { try MortgageSetUpChecks().fromItsStatement() }
run("MortgageSetUpChecks.replacesItsScheduledPayment") { try MortgageSetUpChecks().replacesItsScheduledPayment() }
run("MortgageSetUpChecks.otherShapes") { try MortgageSetUpChecks().otherShapes() }
run("MortgageSetUpChecks.keepsANewerBalance") { try MortgageSetUpChecks().keepsANewerBalance() }
run("MortgageSetUpChecks.refusals") { try MortgageSetUpChecks().refusals() }
run("AssistantRegularChecks.findsWithoutAmounts") { try AssistantRegularChecks().findsWithoutAmounts() }
run("AssistantRegularChecks.schedulesWhatIsKept") { try AssistantRegularChecks().schedulesWhatIsKept() }
run("AssistantRegularChecks.everySureOne") { try AssistantRegularChecks().everySureOne() }
run("AssistantRegularChecks.refusalsAndStatus") { try AssistantRegularChecks().refusalsAndStatus() }
run("AssistantRegularChecks.idsSayNothing") { try AssistantRegularChecks().idsSayNothing() }
run("AssistantRegularChecks.oneOfTwoAlike") { try AssistantRegularChecks().oneOfTwoAlike() }
run("AssistantRegularChecks.keptInTheSetupToo") { try AssistantRegularChecks().keptInTheSetupToo() }
run("ConnectChecks.makesTheFile") { try ConnectChecks().makesTheFile() }
run("ConnectChecks.addsToTheList") { try ConnectChecks().addsToTheList() }
run("ConnectChecks.keepsTheLayout") { try ConnectChecks().keepsTheLayout() }
run("ConnectChecks.pointsAnOlderEntryHere") { try ConnectChecks().pointsAnOlderEntryHere() }
run("ConnectChecks.leavesWhatItCantRead") { ConnectChecks().leavesWhatItCantRead() }
run("ConnectChecks.writtenOut") { try ConnectChecks().writtenOut() }
run("ConnectChecks.onDisk") { try ConnectChecks().onDisk() }
run("ConnectChecks.changedUnderneath") { try ConnectChecks().changedUnderneath() }
run("ReadStatementChecks.addsUp") { try ReadStatementChecks().addsUp() }
run("ReadStatementChecks.refusedWhenItDoesntAddUp") { try ReadStatementChecks().refusedWhenItDoesntAddUp() }
run("ReadStatementChecks.makesTheAccount") { try ReadStatementChecks().makesTheAccount() }
run("ReadStatementChecks.notTwice") { try ReadStatementChecks().notTwice() }
run("ReadStatementChecks.findsTheAccount") { try ReadStatementChecks().findsTheAccount() }
run("ReadStatementChecks.newerBalanceStays") { try ReadStatementChecks().newerBalanceStays() }
run("ReadStatementChecks.whichAccountExactly") { try ReadStatementChecks().whichAccountExactly() }
run("ReadStatementChecks.typedInEntryIsInTheBalance") { try ReadStatementChecks().typedInEntryIsInTheBalance() }
run("ReadStatementChecks.deletedOneComesBack") { try ReadStatementChecks().deletedOneComesBack() }
run("ReadStatementChecks.fileStillBringsItsBalance") { try ReadStatementChecks().fileStillBringsItsBalance() }
run("AddAccountChecks.makesAnEmptyAccount") { try AddAccountChecks().makesAnEmptyAccount() }
run("AddAccountChecks.notTwice") { try AddAccountChecks().notTwice() }
run("AddAccountChecks.refusals") { AddAccountChecks().refusals() }
run("AddAccountChecks.laterStatementLandsInIt") { try AddAccountChecks().laterStatementLandsInIt() }
run("AddAccountChecks.droppedFileLandsInIt") { try AddAccountChecks().droppedFileLandsInIt() }
run("AddAccountChecks.setLaterStays") { try AddAccountChecks().setLaterStays() }
run("AddAccountChecks.notTheStarter") { try AddAccountChecks().notTheStarter() }
run("AddAccountChecks.noRows") { AddAccountChecks().noRows() }
run("AddAccountChecks.inTheSetupStatus") { try AddAccountChecks().inTheSetupStatus() }
run("AddAccountChecks.listed") { AddAccountChecks().listed() }
run("ReadChecks.offByDefault") { try ReadChecks().offByDefault() }
run("ReadChecks.offDuringSetup") { try ReadChecks().offDuringSetup() }
run("ReadChecks.balances") { try ReadChecks().balances() }
run("ReadChecks.balancesToday") { try ReadChecks().balancesToday() }
run("ReadChecks.balancesTodayInOnePlace") { try ReadChecks().balancesTodayInOnePlace() }
run("ReadChecks.calendar") { try ReadChecks().calendar() }
run("ReadChecks.budget") { try ReadChecks().budget() }
run("ActChecks.offByDefault") { try ActChecks().offByDefault() }
run("ActChecks.markPaid") { try ActChecks().markPaid() }
run("ActChecks.markPaidFiling") { try ActChecks().markPaidFiling() }
run("ActChecks.markTransfer") { try ActChecks().markTransfer() }
run("ActChecks.skip") { try ActChecks().skip() }
run("ActChecks.categorize") { try ActChecks().categorize() }
run("ActChecks.setBalance") { try ActChecks().setBalance() }
run("ActChecks.listed") { ActChecks().listed() }
run("AskChecks.switches") { AskChecks().switches() }
run("AskChecks.refusalSaysWhich") { AskChecks().refusalSaysWhich() }
run("AskChecks.asking") { AskChecks().asking() }
run("AskChecks.wording") { AskChecks().wording() }
run("AssistantToolChecks.everyToolHonoursItsSwitch") { AssistantToolChecks().everyToolHonoursItsSwitch() }
run("AssistantToolChecks.readOnlyToolsChangeNothing") { AssistantToolChecks().readOnlyToolsChangeNothing() }
run("AssistantToolChecks.noBalanceWithReadingOff") { AssistantToolChecks().noBalanceWithReadingOff() }
run("AssistantToolChecks.refusalsChangeNothing") { AssistantToolChecks().refusalsChangeNothing() }
run("AssistantToolChecks.sameCallTwiceIsSafe") { AssistantToolChecks().sameCallTwiceIsSafe() }
run("AssistantToolChecks.undoTakesBackARunOfChanges") { AssistantToolChecks().undoTakesBackARunOfChanges() }
run("AssistantToolChecks.amountsAreDollarsToTheCent") { AssistantToolChecks().amountsAreDollarsToTheCent() }
run("AssistantToolChecks.addBillHoldsBackThePaymentWithReadingOff") { AssistantToolChecks().addBillHoldsBackThePaymentWithReadingOff() }
run("AssistantToolChecks.payrollRRSPIsMarkedWithThePay") { AssistantToolChecks().payrollRRSPIsMarkedWithThePay() }
run("AssistantToolChecks.archivedCategoriesAreNotFound") { AssistantToolChecks().archivedCategoriesAreNotFound() }
run("AssistantToolChecks.negativePayLineIsOneTimePay") { AssistantToolChecks().negativePayLineIsOneTimePay() }
run("AssistantToolChecks.negativePayLineIsTaxedOnItsGross") { AssistantToolChecks().negativePayLineIsTaxedOnItsGross() }
run("AssistantToolChecks.negativePayLineRefiledKeepsSalary") { AssistantToolChecks().negativePayLineRefiledKeepsSalary() }
run("AssistantToolChecks.negativePayLineRRSPRatesFromItsGross") { AssistantToolChecks().negativePayLineRRSPRatesFromItsGross() }
run("AssistantToolChecks.cancellingOneTimePayKeepsRRSPRates") { AssistantToolChecks().cancellingOneTimePayKeepsRRSPRates() }
run("AssistantToolChecks.negativePayLineCountsInProjectedGross") { AssistantToolChecks().negativePayLineCountsInProjectedGross() }
run("AssistantToolChecks.negativeNetPayIsRefused") { AssistantToolChecks().negativeNetPayIsRefused() }
run("AssistantToolChecks.correctionOnlyPayStatementIsRefused") { AssistantToolChecks().correctionOnlyPayStatementIsRefused() }
run("AssistantToolChecks.impossibleDatesAreRefused") { AssistantToolChecks().impossibleDatesAreRefused() }
run("AssistantToolChecks.hugeAmountsAreRefused") { AssistantToolChecks().hugeAmountsAreRefused() }
run("MortgageSplitTests.addsTheCategories") { MortgageSplitTests().addsTheCategories() }
run("MortgageSplitTests.futurePaymentsFollowTheSchedule") { MortgageSplitTests().futurePaymentsFollowTheSchedule() }
run("MortgageSplitTests.pastPaymentsWorkBackFromTheBalance") { MortgageSplitTests().pastPaymentsWorkBackFromTheBalance() }
run("MortgageSplitTests.usesTheBanksNumbers") { MortgageSplitTests().usesTheBanksNumbers() }
run("MortgageSplitTests.skipsAGapInTheStatement") { MortgageSplitTests().skipsAGapInTheStatement() }
run("MortgageSplitTests.markingAPaymentSplitsIt") { MortgageSplitTests().markingAPaymentSplitsIt() }
run("MortgageChecks.firstPayment") { MortgageChecks().firstPayment() }
run("MortgageChecks.laterPayment") { MortgageChecks().laterPayment() }
run("MortgageChecks.balanceAfterAYear") { MortgageChecks().balanceAfterAYear() }
run("MortgageChecks.finalPaymentIsSmaller") { MortgageChecks().finalPaymentIsSmaller() }
run("MortgageChecks.forecastEachPaymentDay") { MortgageChecks().forecastEachPaymentDay() }
run("MortgageChecks.budgetPlanForAMonth") { MortgageChecks().budgetPlanForAMonth() }
run("MortgageChecks.propertyTaxCarried") { MortgageChecks().propertyTaxCarried() }
run("MortgageChecks.prepayment") { MortgageChecks().prepayment() }
run("MortgageChecks.splitsRecordedPayments") { MortgageChecks().splitsRecordedPayments() }
run("MortgageChecks.payoffByLumpSum") { MortgageChecks().payoffByLumpSum() }
run("MortgageChecks.paymentsAddUp") { MortgageChecks().paymentsAddUp() }
run("MortgageChecks.workBackFromAPayoff") { MortgageChecks().workBackFromAPayoff() }
run("MortgageChecks.workBackKeepsThePayment") { MortgageChecks().workBackKeepsThePayment() }
run("MortgageChecks.paymentsMovedOntoThePayoffDay") { MortgageChecks().paymentsMovedOntoThePayoffDay() }
run("MortgageChecks.negativeExtraChargesNoInterest") { MortgageChecks().negativeExtraChargesNoInterest() }
run("ReceiptChecks.addsUpToTheCent") { try ReceiptChecks().addsUpToTheCent() }
run("ReceiptChecks.matchesWithinItsDays") { ReceiptChecks().matchesWithinItsDays() }
run("ReceiptChecks.matchesTheAmountAndStore") { ReceiptChecks().matchesTheAmountAndStore() }
run("ReceiptChecks.waitsForTheStatement") { ReceiptChecks().waitsForTheStatement() }
run("ReceiptChecks.splitsIntoLinesAndCategories") { ReceiptChecks().splitsIntoLinesAndCategories() }
run("ReceiptChecks.taxesCountUnderTheRowsCategory") { ReceiptChecks().taxesCountUnderTheRowsCategory() }
run("ReceiptChecks.refund") { ReceiptChecks().refund() }
run("ReceiptChecks.returnAndBuy") { ReceiptChecks().returnAndBuy() }
run("ReceiptChecks.couponLine") { ReceiptChecks().couponLine() }
run("ReceiptChecks.itemsBoughtAndPrices") { ReceiptChecks().itemsBoughtAndPrices() }
run("ReceiptChecks.readTwiceIsAddedOnce") { ReceiptChecks().readTwiceIsAddedOnce() }
run("ReceiptChecks.secondPurchaseSameStoreDayAndTotal") { ReceiptChecks().secondPurchaseSameStoreDayAndTotal() }
run("ReceiptChecks.sameReceiptOrAnotherPurchase") { ReceiptChecks().sameReceiptOrAnotherPurchase() }
run("ReceiptChecks.twoPurchasesConserveMoney") { ReceiptChecks().twoPurchasesConserveMoney() }
run("ReceiptChecks.cardDecidesANameTie") { ReceiptChecks().cardDecidesANameTie() }
run("ReceiptChecks.couponTakesOffItsCategory") { ReceiptChecks().couponTakesOffItsCategory() }
run("ReceiptChecks.categoryShareFollowsTheReceipt") { ReceiptChecks().categoryShareFollowsTheReceipt() }
run("PayrollTests.matchesTheStatements") { PayrollTests().matchesTheStatements() }
run("PayrollTests.filesAndForecasts") { try PayrollTests().filesAndForecasts() }
run("PayrollTests.earlierPaysAreForecast") { try PayrollTests().earlierPaysAreForecast() }
run("PayrollTests.oneJobRefundsNoCPPOrEI") { try PayrollTests().oneJobRefundsNoCPPOrEI() }
run("PayrollTests.statementsBetweenPayDaysCount") { try PayrollTests().statementsBetweenPayDaysCount() }
run("PayrollTests.lateStatementsCountOnce") { try PayrollTests().lateStatementsCountOnce() }
run("OneTimePayChecks.bonusIsNotSalary") { try OneTimePayChecks().bonusIsNotSalary() }
run("OneTimePayChecks.bonusOnItsOwnBeforeAPayDay") { try OneTimePayChecks().bonusOnItsOwnBeforeAPayDay() }
run("OneTimePayChecks.bonusDepositNearTheRegularPay") { try OneTimePayChecks().bonusDepositNearTheRegularPay() }
run("OneTimePayChecks.goesByTheName") { try OneTimePayChecks().goesByTheName() }
run("OneTimePayChecks.onlyABonus") { try OneTimePayChecks().onlyABonus() }
run("OneTimePayChecks.bonusAndQPIP") { try OneTimePayChecks().bonusAndQPIP() }
run("OneTimePayChecks.refiledAsABonus") { try OneTimePayChecks().refiledAsABonus() }
run("OneTimePayChecks.correctedOnOpening") { try OneTimePayChecks().correctedOnOpening() }
run("PayrollTests.roundsHalfCentsUp") { PayrollTests().roundsHalfCentsUp() }
run("PayrollTests.refusesAStatementThatDoesntAddUp") { PayrollTests().refusesAStatementThatDoesntAddUp() }
run("WealthsimpleTests.readsAccountsAndActivity") { WealthsimpleTests().readsAccountsAndActivity() }
run("WealthsimpleTests.syncLandsInTheData") { WealthsimpleTests().syncLandsInTheData() }
run("WealthsimpleTests.managedAccountsAndGroupContributions") { WealthsimpleTests().managedAccountsAndGroupContributions() }
run("InvestmentActivityChecks.wordsSaved") { InvestmentActivityChecks().wordsSaved() }
run("InvestmentActivityChecks.yearsIncomeAndCharges") { InvestmentActivityChecks().yearsIncomeAndCharges() }
run("InvestmentActivityChecks.feesAYear") { InvestmentActivityChecks().feesAYear() }
run("InvestmentActivityChecks.fundsOfAManagedPortfolio") { InvestmentActivityChecks().fundsOfAManagedPortfolio() }
run("InvestmentReportTests.periodReturns") { InvestmentReportTests().periodReturns() }
run("InvestmentReportTests.tfsaContributions") { InvestmentReportTests().tfsaContributions() }
run("InvestmentReportTests.readsHoldings") { InvestmentReportTests().readsHoldings() }
run("InvestmentReportTests.emptiedAccountLeavesHistory") { InvestmentReportTests().emptiedAccountLeavesHistory() }
run("InvestmentChecks.putInAndGrowthForOneAccount") { InvestmentChecks().putInAndGrowthForOneAccount() }
run("InvestmentChecks.putInAndGrowthForAllAccounts") { InvestmentChecks().putInAndGrowthForAllAccounts() }
run("InvestmentChecks.returnsOverOneThreeFiveYearsAndAll") { InvestmentChecks().returnsOverOneThreeFiveYearsAndAll() }
run("InvestmentChecks.thisYearAndLastTwelveMonths") { InvestmentChecks().thisYearAndLastTwelveMonths() }
run("InvestmentChecks.dividendsInterestAndFeesByKind") { InvestmentChecks().dividendsInterestAndFeesByKind() }
run("InvestmentChecks.taxFiguresFromActivity") { InvestmentChecks().taxFiguresFromActivity() }
run("InvestmentChecks.contributionRoom") { InvestmentChecks().contributionRoom() }
run("InvestmentChecks.holdingsCombinedAcrossAccounts") { InvestmentChecks().holdingsCombinedAcrossAccounts() }
run("InvestmentChecks.cashNotInAHolding") { InvestmentChecks().cashNotInAHolding() }
run("InvestmentChecks.accountOpenLessThanAYear") { InvestmentChecks().accountOpenLessThanAYear() }
run("InvestmentChecks.feeRateUnderAYearIsYearly") { InvestmentChecks().feeRateUnderAYearIsYearly() }
run("InvestmentChecks.emptiedAccountCountsInAllAccounts") { InvestmentChecks().emptiedAccountCountsInAllAccounts() }
run("InvestmentChecks.closedAccountKeepsItsGrowth") { InvestmentChecks().closedAccountKeepsItsGrowth() }
run("InvestmentChecks.allAccountsAgreesWithTheChart") { InvestmentChecks().allAccountsAgreesWithTheChart() }
run("WealthsimpleSyncChecks.pendingWaitsThenComesInOnce") { WealthsimpleSyncChecks().pendingWaitsThenComesInOnce() }
run("WealthsimpleSyncChecks.cancelledOrRejectedDropped") { WealthsimpleSyncChecks().cancelledOrRejectedDropped() }
run("WealthsimpleSyncChecks.conversionsAndOtherCurrenciesLeftOut") { WealthsimpleSyncChecks().conversionsAndOtherCurrenciesLeftOut() }
run("WealthsimpleSyncChecks.moveBetweenLinkedAccountsIsATransferOnBothSides") { WealthsimpleSyncChecks().moveBetweenLinkedAccountsIsATransferOnBothSides() }
run("WealthsimpleSyncChecks.movesBetweenRRSPsOrTFSAsAreNotContributions") { WealthsimpleSyncChecks().movesBetweenRRSPsOrTFSAsAreNotContributions() }
run("WealthsimpleSyncChecks.groupRRSPAndEmployerDepositsDontCount") { WealthsimpleSyncChecks().groupRRSPAndEmployerDepositsDontCount() }
run("WealthsimpleSyncChecks.thisYearFromJanuaryFirst") { WealthsimpleSyncChecks().thisYearFromJanuaryFirst() }
run("WealthsimpleSyncChecks.tfsaInAndOut") { WealthsimpleSyncChecks().tfsaInAndOut() }
run("WealthsimpleSyncChecks.rrspByCalendarYear") { try WealthsimpleSyncChecks().rrspByCalendarYear() }
run("WealthsimpleSyncChecks.lastYearUpdatesUntilApril") { WealthsimpleSyncChecks().lastYearUpdatesUntilApril() }
run("WealthsimpleSyncChecks.closedAccountStillCounts") { WealthsimpleSyncChecks().closedAccountStillCounts() }
run("WealthsimpleSyncChecks.seenAccountsAreOptional") { try WealthsimpleSyncChecks().seenAccountsAreOptional() }
run("WealthsimpleSyncChecks.closedEmployerRRSPIsThroughPayroll") { WealthsimpleSyncChecks().closedEmployerRRSPIsThroughPayroll() }
run("WealthsimpleSyncChecks.cardInCreditKeepsItsSign") { WealthsimpleSyncChecks().cardInCreditKeepsItsSign() }
run("WealthsimpleSyncChecks.pendingDoesntCountYet") { WealthsimpleSyncChecks().pendingDoesntCountYet() }
run("WealthsimpleSyncChecks.fhsaToRRSPIsNotAContribution") { WealthsimpleSyncChecks().fhsaToRRSPIsNotAContribution() }
run("CardForecastChecks.inFullPaysTheStatement") { CardForecastChecks().inFullPaysTheStatement() }
run("CardForecastChecks.purchasesAfterTheCloseGoOnTheNextStatement") { CardForecastChecks().purchasesAfterTheCloseGoOnTheNextStatement() }
run("CardForecastChecks.payAsYouGo") { CardForecastChecks().payAsYouGo() }
run("CardForecastChecks.statementAndDueDaysAtMonthEnds") { CardForecastChecks().statementAndDueDaysAtMonthEnds() }
run("CardForecastChecks.dueDateOnAWeekendOrHoliday") { CardForecastChecks().dueDateOnAWeekendOrHoliday() }
run("CardForecastChecks.statementClosingTodayDueBeforeToday") { CardForecastChecks().statementClosingTodayDueBeforeToday() }
run("CardForecastChecks.twoCardsFromOneAccount") { CardForecastChecks().twoCardsFromOneAccount() }
run("CardForecastChecks.cardWithNoHabitIsLeftOut") { CardForecastChecks().cardWithNoHabitIsLeftOut() }
run("CardForecastChecks.inFullSplitsAtTheLastStatement") { CardForecastChecks().inFullSplitsAtTheLastStatement() }
run("CardForecastChecks.creditsReduceWhatsPaid") { CardForecastChecks().creditsReduceWhatsPaid() }
run("CardForecastChecks.transferIntoACardIsACredit") { CardForecastChecks().transferIntoACardIsACredit() }
run("CardForecastChecks.creditBeforeTheDueDateComesOffThatStatement") { CardForecastChecks().creditBeforeTheDueDateComesOffThatStatement() }
run("CardForecastChecks.dueDateMovedBeforeTodayIsPaidToday") { CardForecastChecks().dueDateMovedBeforeTodayIsPaidToday() }
run("CardForecastChecks.overdueStatementIsPaidToday") { CardForecastChecks().overdueStatementIsPaidToday() }
run("CardForecastChecks.overduePaymentsAddUp") { CardForecastChecks().overduePaymentsAddUp() }
run("ProfileTests.listCreateSwitchRemove") { ProfileTests().listCreateSwitchRemove() }
run("ProfileTests.nothingOfYours") { ProfileTests().nothingOfYours() }
run("ProfileTests.demoIsRealistic") { ProfileTests().demoIsRealistic() }
run("RateScenarioTests.defaults") { RateScenarioTests().defaults() }
run("RateScenarioTests.forecastFollowsTheScenario") { RateScenarioTests().forecastFollowsTheScenario() }
run("RetirementTests.governmentPensions") { RetirementTests().governmentPensions() }
run("RetirementTests.demoPlan") { RetirementTests().demoPlan() }
run("RetirementTests.followsRecurringItems") { RetirementTests().followsRecurringItems() }
run("RetirementTests.payrollRRSPFromPay") { RetirementTests().payrollRRSPFromPay() }
run("RetirementTests.skippedPayAddsNoRRSP") { RetirementTests().skippedPayAddsNoRRSP() }
run("RetirementTests.yearlyRaises") { RetirementTests().yearlyRaises() }
run("RetirementTests.homeSale") { RetirementTests().homeSale() }
run("RetirementTests.partlyIndexedPension") { RetirementTests().partlyIndexedPension() }
run("RetirementTests.flatPension") { RetirementTests().flatPension() }
run("RetirementTests.planIncomeNames") { RetirementTests().planIncomeNames() }
run("RetirementTests.savesAndLoads") { try RetirementTests().savesAndLoads() }
run("AutoPlanChecks.runsOut") { AutoPlanChecks().runsOut() }
run("AutoPlanChecks.registeredAccounts") { AutoPlanChecks().registeredAccounts() }
run("AutoPlanChecks.rrifMinimums") { AutoPlanChecks().rrifMinimums() }
run("CoupleChecks.twoReturns") { CoupleChecks().twoReturns() }
run("CoupleChecks.pensionSplitting") { CoupleChecks().pensionSplitting() }
run("CoupleChecks.owners") { CoupleChecks().owners() }
run("SeniorsChecks.formulas") { SeniorsChecks().formulas() }
run("SeniorsChecks.inTheForecast") { SeniorsChecks().inTheForecast() }
run("SeniorsChecks.yearAfter") { SeniorsChecks().yearAfter() }
run("SeniorsChecks.anyHorizon") { SeniorsChecks().anyHorizon() }
run("CoupleChecks.pensionKinds") { CoupleChecks().pensionKinds() }
run("CoupleChecks.jointRegistered") { CoupleChecks().jointRegistered() }
run("CoupleChecks.partnerTurns65") { CoupleChecks().partnerTurns65() }
run("MoneyOutChecks.taxHeldBack") { MoneyOutChecks().taxHeldBack() }
run("MoneyOutChecks.minimumIsNotHeldBack") { MoneyOutChecks().minimumIsNotHeldBack() }
run("MoneyOutChecks.canTake") { MoneyOutChecks().canTake() }
run("MoneyOutChecks.maximumIsShared") { MoneyOutChecks().maximumIsShared() }
run("MoneyOutChecks.minimumDue") { MoneyOutChecks().minimumDue() }
run("MoneyOutChecks.lookingAhead") { MoneyOutChecks().lookingAhead() }
run("WithdrawalChecks.stopsAtZero") { WithdrawalChecks().stopsAtZero() }
run("WithdrawalChecks.billElsewhere") { WithdrawalChecks().billElsewhere() }
run("WithdrawalChecks.whereverItGoes") { WithdrawalChecks().whereverItGoes() }
run("WithdrawalChecks.maximumAnywhere") { WithdrawalChecks().maximumAnywhere() }
run("WithdrawalChecks.paysOffALoan") { WithdrawalChecks().paysOffALoan() }
run("WithdrawalChecks.lockedIn") { WithdrawalChecks().lockedIn() }
run("WithdrawalChecks.withoutAPlan") { WithdrawalChecks().withoutAPlan() }
run("WithdrawalChecks.seesWhatIsComing") { WithdrawalChecks().seesWhatIsComing() }
run("WithdrawalChecks.nobodyCanPay") { WithdrawalChecks().nobodyCanPay() }
run("WithdrawalChecks.minimumAfterALoan") { WithdrawalChecks().minimumAfterALoan() }
run("WithdrawalChecks.estimateAfterTheEnd") { WithdrawalChecks().estimateAfterTheEnd() }
run("WithdrawalChecks.homeSaleThroughSavings") { WithdrawalChecks().homeSaleThroughSavings() }
run("WithdrawalChecks.topUpLowersGIS") { WithdrawalChecks().topUpLowersGIS() }
run("WithdrawalChecks.budgetFromAnRRSP") { WithdrawalChecks().budgetFromAnRRSP() }
run("RetirementLimitsChecks.lifMaximum") { RetirementLimitsChecks().lifMaximum() }
run("RetirementLimitsChecks.lockedIn") { RetirementLimitsChecks().lockedIn() }
run("RetirementLimitsChecks.lifPastMaximum") { RetirementLimitsChecks().lifPastMaximum() }
run("RetirementLimitsChecks.ownWithdrawals") { RetirementLimitsChecks().ownWithdrawals() }
run("RetirementLimitsChecks.grossUpPastMinimum") { RetirementLimitsChecks().grossUpPastMinimum() }
run("RetirementLimitsChecks.shortDays") { RetirementLimitsChecks().shortDays() }
run("AutoPlanChecks.grossUp") { AutoPlanChecks().grossUp() }
run("AutoPlanChecks.timeline") { AutoPlanChecks().timeline() }
run("AutoPlanChecks.helpers") { AutoPlanChecks().helpers() }
run("AutoPlanChecks.demoPlan") { AutoPlanChecks().demoPlan() }
run("OneForecastChecks.timeline") { OneForecastChecks().timeline() }
run("OneForecastChecks.pensionsAndHelpers") { OneForecastChecks().pensionsAndHelpers() }
run("OneForecastChecks.demo") { OneForecastChecks().demo() }
run("TakeHomePayChecks.recognising") { TakeHomePayChecks().recognising() }
run("TakeHomePayChecks.endsWithWork") { TakeHomePayChecks().endsWithWork() }
run("TakeHomePayChecks.taxedAlready") { TakeHomePayChecks().taxedAlready() }
run("TakeHomePayChecks.billedOnTop") { TakeHomePayChecks().billedOnTop() }
run("TakeHomePayChecks.otherIncomeAlone") { TakeHomePayChecks().otherIncomeAlone() }
run("PlanStartChecks.startsWithAFewTransfers") { PlanStartChecks().startsWithAFewTransfers() }
run("PlanStartChecks.opensAnOldPlan") { try PlanStartChecks().opensAnOldPlan() }
run("PlanStartChecks.endsWork") { PlanStartChecks().endsWork() }
run("PlanStartChecks.startingOver") { PlanStartChecks().startingOver() }
run("ScheduledMovesChecks.gapsAndFixes") { ScheduledMovesChecks().gapsAndFixes() }
run("ScheduledMovesChecks.asNeeded") { ScheduledMovesChecks().asNeeded() }
run("ScheduledMovesChecks.playing") { ScheduledMovesChecks().playing() }
run("ScheduledMovesChecks.changingAnAnswer") { ScheduledMovesChecks().changingAnAnswer() }
run("ScheduledMovesChecks.wholeBalance") { ScheduledMovesChecks().wholeBalance() }
run("ScheduledMovesChecks.emptiedOnItsDay") { ScheduledMovesChecks().emptiedOnItsDay() }
run("ScheduledMovesChecks.workingYearTax") { ScheduledMovesChecks().workingYearTax() }
run("ScheduledMovesChecks.skippedWholeBalance") { ScheduledMovesChecks().skippedWholeBalance() }
run("ScheduledMovesChecks.skippedAsNeeded") { ScheduledMovesChecks().skippedAsNeeded() }
run("ScheduledMovesChecks.topUpSeesTaxHeldBack") { ScheduledMovesChecks().topUpSeesTaxHeldBack() }
run("ScheduledMovesChecks.topUpUsesTheMinimum") { ScheduledMovesChecks().topUpUsesTheMinimum() }
run("ScheduledMovesChecks.ownWithdrawalsPastTheEnd") { ScheduledMovesChecks().ownWithdrawalsPastTheEnd() }
run("ScheduledMovesChecks.yourAsNeededTransferStays") { ScheduledMovesChecks().yourAsNeededTransferStays() }
run("ScheduledMovesChecks.clearingLetsTiesGo") { ScheduledMovesChecks().clearingLetsTiesGo() }
run("ScheduledMovesChecks.asNeededWithoutAPlanMovesNothing") { ScheduledMovesChecks().asNeededWithoutAPlanMovesNothing() }
run("PlanEndChecks.everyFeatureStopsOnTheSameDay") { PlanEndChecks().everyFeatureStopsOnTheSameDay() }
run("PlanEndChecks.endDay") { PlanEndChecks().endDay() }
run("TodaysDollarsChecks.rule") { TodaysDollarsChecks().rule() }
run("TodaysDollarsChecks.oneGrowthRule") { TodaysDollarsChecks().oneGrowthRule() }
run("TodaysDollarsChecks.planFigures") { TodaysDollarsChecks().planFigures() }
run("BudgetPlanChecks.addsUp") { BudgetPlanChecks().addsUp() }
run("BudgetPlanChecks.pace") { BudgetPlanChecks().pace() }
run("BudgetPlanChecks.covering") { BudgetPlanChecks().covering() }
run("BudgetPlanChecks.closing") { BudgetPlanChecks().closing() }
run("BudgetPlanChecks.pots") { BudgetPlanChecks().pots() }
run("BudgetPlanChecks.planning") { BudgetPlanChecks().planning() }
run("BudgetPlanChecks.fromHistory") { BudgetPlanChecks().fromHistory() }
run("BudgetPlanChecks.firstFullMonth") { BudgetPlanChecks().firstFullMonth() }
run("BudgetPlanChecks.firstFullMonthRule") { BudgetPlanChecks().firstFullMonthRule() }
run("BudgetPlanChecks.planningAMonthAhead") { BudgetPlanChecks().planningAMonthAhead() }
run("BudgetPlanChecks.datedPlans") { BudgetPlanChecks().datedPlans() }
run("BudgetPlanChecks.potFunding") { BudgetPlanChecks().potFunding() }
run("BudgetPlanChecks.mergingKeepsTheBook") { BudgetPlanChecks().mergingKeepsTheBook() }
run("BudgetPlanChecks.buildingABudget") { BudgetPlanChecks().buildingABudget() }
run("BudgetPlanChecks.buildingANewCushion") { BudgetPlanChecks().buildingANewCushion() }
run("BudgetPlanChecks.partlyFiled") { BudgetPlanChecks().partlyFiled() }
run("BudgetPlanChecks.billsOver") { BudgetPlanChecks().billsOver() }
run("BudgetPlanChecks.planKeepsItsPlace") { BudgetPlanChecks().planKeepsItsPlace() }
run("PotChecks.balanceAndMonthlyNeeded") { PotChecks().balanceAndMonthlyNeeded() }
run("PotChecks.paymentLaterThisMonth") { PotChecks().paymentLaterThisMonth() }
run("PotChecks.paymentDueTodayOrOverdue") { PotChecks().paymentDueTodayOrOverdue() }
run("PotChecks.dueThisMonthAddsUp") { PotChecks().dueThisMonthAddsUp() }
run("AddCategoryChecks.whereItShows") { AddCategoryChecks().whereItShows() }
run("AddCategoryChecks.refusesNames") { AddCategoryChecks().refusesNames() }
run("BudgetCountsChecks.mortgageSideIsLeftOut") { BudgetCountsChecks().mortgageSideIsLeftOut() }
run("BudgetCountsChecks.savingsTransferIsSetAside") { BudgetCountsChecks().savingsTransferIsSetAside() }
run("BudgetCountsChecks.historyStartsAtFirstTransaction") { BudgetCountsChecks().historyStartsAtFirstTransaction() }
run("BudgetCountsChecks.potsStopAtTheMonth") { BudgetCountsChecks().potsStopAtTheMonth() }
run("BudgetCountsChecks.entriesMatchTheRow") { BudgetCountsChecks().entriesMatchTheRow() }
run("BudgetPaymentChecks.oneRowForEachPayment") { BudgetPaymentChecks().oneRowForEachPayment() }
run("BudgetPaymentChecks.demoRowsAddUp") { BudgetPaymentChecks().demoRowsAddUp() }
run("BudgetPaymentChecks.untilPayday") { BudgetPaymentChecks().untilPayday() }
run("BudgetForecastChecks.followsThePlan") { BudgetForecastChecks().followsThePlan() }
run("BudgetForecastChecks.atYourPace") { BudgetForecastChecks().atYourPace() }
run("BudgetForecastChecks.cashCheck") { BudgetForecastChecks().cashCheck() }
run("BudgetAccountChecks.nilIsTheAppsPick") { BudgetAccountChecks().nilIsTheAppsPick() }
run("BudgetAccountChecks.usesTheChosenAccount") { BudgetAccountChecks().usesTheChosenAccount() }
run("BudgetAccountChecks.estimateChangesDontMoveTheChoice") { BudgetAccountChecks().estimateChangesDontMoveTheChoice() }
run("BudgetAccountChecks.goneAccountFallsBack") { BudgetAccountChecks().goneAccountFallsBack() }
run("BudgetAccountChecks.savedWithTheSettings") { BudgetAccountChecks().savedWithTheSettings() }
run("ClearBudgetChecks.clearsOnlyDayToDayPlans") { ClearBudgetChecks().clearsOnlyDayToDayPlans() }
run("ClearBudgetChecks.undoGivesItAllBack") { ClearBudgetChecks().undoGivesItAllBack() }
run("ClearBudgetChecks.withoutAnEstimate") { ClearBudgetChecks().withoutAnEstimate() }
run("ClearBudgetChecks.keepsTheBookAndTheAccount") { ClearBudgetChecks().keepsTheBookAndTheAccount() }
run("ClearBudgetChecks.demo") { ClearBudgetChecks().demo() }
run("NotInBudgetChecks.spendingStillCounts") { NotInBudgetChecks().spendingStillCounts() }
run("NotInBudgetChecks.sharesThePlanAbove") { NotInBudgetChecks().sharesThePlanAbove() }
run("NotInBudgetChecks.forecastUnchanged") { NotInBudgetChecks().forecastUnchanged() }
run("NotInBudgetChecks.oneMonthAtNothingStaysARow") { NotInBudgetChecks().oneMonthAtNothingStaysARow() }
run("NotInBudgetChecks.clearThenAddBack") { NotInBudgetChecks().clearThenAddBack() }
run("SettingsPlanChecks.pastMonthsKeepTheirPlans") { SettingsPlanChecks().pastMonthsKeepTheirPlans() }
run("SettingsPlanChecks.dayToDayStaysDayToDay") { SettingsPlanChecks().dayToDayStaysDayToDay() }
run("TypingRunChecks.sequenceOfEdits") { TypingRunChecks().sequenceOfEdits() }
run("TypingRunChecks.markCountsChanges") { TypingRunChecks().markCountsChanges() }
run("BudgetForecastChecks.planEffect") { BudgetForecastChecks().planEffect() }
run("BudgetForecastChecks.eachMonthsOwnPlans") { BudgetForecastChecks().eachMonthsOwnPlans() }
run("BudgetForecastChecks.shortForecast") { BudgetForecastChecks().shortForecast() }
run("BudgetForecastChecks.cashCheckCauses") { BudgetForecastChecks().cashCheckCauses() }
run("BudgetForecastChecks.planLessAddsUp") { BudgetForecastChecks().planLessAddsUp() }
run("BudgetForecastChecks.planLessAfterCovering") { BudgetForecastChecks().planLessAfterCovering() }
run("BudgetForecastChecks.cashCheckAfterCovering") { BudgetForecastChecks().cashCheckAfterCovering() }
run("BudgetForecastChecks.lastDayOfMonth") { BudgetForecastChecks().lastDayOfMonth() }
run("BudgetForecastChecks.oneTimeEstimatesStay") { BudgetForecastChecks().oneTimeEstimatesStay() }
run("VaryingBillChecks.staysABill") { VaryingBillChecks().staysABill() }
run("VaryingBillChecks.matchesRoughly") { VaryingBillChecks().matchesRoughly() }
run("VaryingBillChecks.weeklyShopIsSpending") { VaryingBillChecks().weeklyShopIsSpending() }
run("VaryingBillChecks.olderFile") { VaryingBillChecks().olderFile() }
run("VaryingBillChecks.breakdownMakesABill") { VaryingBillChecks().breakdownMakesABill() }
run("DayToDayChecks.onlySpendingInEffectToday") { DayToDayChecks().onlySpendingInEffectToday() }
run("DayToDayChecks.endsOnItsLastPaymentDay") { DayToDayChecks().endsOnItsLastPaymentDay() }
run("DayToDayChecks.demoIsItsWeeklyEstimate") { DayToDayChecks().demoIsItsWeeklyEstimate() }
run("DayToDayChecks.scheduledTotalsLeaveOutEnded") { DayToDayChecks().scheduledTotalsLeaveOutEnded() }
run("SameDayPaymentsChecks.markedOneAtATime") { SameDayPaymentsChecks().markedOneAtATime() }
run("SameDayPaymentsChecks.skippedOneAtATime") { SameDayPaymentsChecks().skippedOneAtATime() }
run("SameDayPaymentsChecks.recordedAutomatically") { SameDayPaymentsChecks().recordedAutomatically() }
run("SameDayPaymentsChecks.matchedToAStatement") { try SameDayPaymentsChecks().matchedToAStatement() }
run("SameDayPaymentsChecks.savedFilesReadTheSame") { try SameDayPaymentsChecks().savedFilesReadTheSame() }
run("SameDayPaymentsChecks.payWithAnRRSP") { SameDayPaymentsChecks().payWithAnRRSP() }
run("SameDayPaymentsChecks.mortgageInterestOnce") { SameDayPaymentsChecks().mortgageInterestOnce() }
run("SkippedBillChecks.skippedBillLeavesTheBudget") { SkippedBillChecks().skippedBillLeavesTheBudget() }
run("SkippedBillChecks.sameDayPayments") { SkippedBillChecks().sameDayPayments() }
run("SettlementChecks.turnsCloseUp") { SettlementChecks().turnsCloseUp() }
run("SettlementChecks.turnsAreAlike") { SettlementChecks().turnsAreAlike() }
run("SettlementChecks.mortgageCountsItsOwn") { SettlementChecks().mortgageCountsItsOwn() }
run("SettlementChecks.paymentBeatsSkip") { SettlementChecks().paymentBeatsSkip() }
run("SettlementChecks.skipsUpToWhatsLeft") { SettlementChecks().skipsUpToWhatsLeft() }
run("SettlementChecks.dayTransfersGoByDate") { SettlementChecks().dayTransfersGoByDate() }
run("SettlementChecks.importSeesPastTypedIn") { SettlementChecks().importSeesPastTypedIn() }
run("SettlementChecks.rowReplacesTypedIn") { SettlementChecks().rowReplacesTypedIn() }
run("NearestRowChecks.earlierRowLeavesMarkedPaid") { NearestRowChecks().earlierRowLeavesMarkedPaid() }
run("NearestRowChecks.earlierRowLeavesTypedIn") { NearestRowChecks().earlierRowLeavesTypedIn() }
run("NearestRowChecks.pairedRowKeepsItsPayment") { NearestRowChecks().pairedRowKeepsItsPayment() }
run("NearestRowChecks.mortgageTextWinsATie") { NearestRowChecks().mortgageTextWinsATie() }
run("NearestRowChecks.namedRowWinsATie") { NearestRowChecks().namedRowWinsATie() }
run("NearestRowChecks.shuffledFilesPairNearest") { NearestRowChecks().shuffledFilesPairNearest() }
run("SettlementChecks.workedOutItemsHaveNoKey") { SettlementChecks().workedOutItemsHaveNoKey() }
run("SettlementChecks.marksAreByDate") { SettlementChecks().marksAreByDate() }
run("SettlementChecks.deletedStaysDeleted") { SettlementChecks().deletedStaysDeleted() }
run("SettlementChecks.orderOfTests") { SettlementChecks().orderOfTests() }
run("SettlementChecks.skipThenPutBack") { SettlementChecks().skipThenPutBack() }
run("SettlementChecks.markPaidThenDelete") { SettlementChecks().markPaidThenDelete() }
run("SettlementChecks.importTwice") { SettlementChecks().importTwice() }
run("SettlementChecks.importEitherOrder") { SettlementChecks().importEitherOrder() }
run("SettlementChecks.sumOfAccounts") { SettlementChecks().sumOfAccounts() }
run("SettlementChecks.replay1") { SettlementChecks().replay(part: 1) }
run("SettlementChecks.replay2") { SettlementChecks().replay(part: 2) }
run("SettlementChecks.replay3") { SettlementChecks().replay(part: 3) }
run("DeleteItemChecks.deletingOffersItAgain") { DeleteItemChecks().deletingOffersItAgain() }
run("DeleteItemChecks.paymentsKeepTheirFigures") { DeleteItemChecks().paymentsKeepTheirFigures() }
run("DeleteItemChecks.otherItemsKeepTheirMatches") { DeleteItemChecks().otherItemsKeepTheirMatches() }
run("DeleteItemChecks.pausingOrEndingKeepsLinks") { DeleteItemChecks().pausingOrEndingKeepsLinks() }
run("DeleteItemChecks.undoBringsTheLinksBack") { DeleteItemChecks().undoBringsTheLinksBack() }
run("ScheduleChangeChecks.dayChangedAfterPaying") { ScheduleChangeChecks().dayChangedAfterPaying() }
run("ScheduleChangeChecks.recordsItselfOnce") { ScheduleChangeChecks().recordsItselfOnce() }
run("ScheduleChangeChecks.skipsMoveOldPaymentsStay") { ScheduleChangeChecks().skipsMoveOldPaymentsStay() }
run("ScheduleChangeChecks.twiceAMonthKeepsWhichOne") { ScheduleChangeChecks().twiceAMonthKeepsWhichOne() }
run("ScheduleChangeChecks.nothingDoublesUp") { ScheduleChangeChecks().nothingDoublesUp() }
run("ScheduleChangeChecks.twoOnOneDateMoveOneByOne") { ScheduleChangeChecks().twoOnOneDateMoveOneByOne() }
run("ScheduleChangeChecks.twiceAMonthWholeMonth") { ScheduleChangeChecks().twiceAMonthWholeMonth() }
run("ScheduleChangeChecks.leftoverSkipStays") { ScheduleChangeChecks().leftoverSkipStays() }
run("ScheduleChangeChecks.leftoverSkipKeepsTheMonthsPay") { ScheduleChangeChecks().leftoverSkipKeepsTheMonthsPay() }
run("DaysOffChangeChecks.dayOffAfterPay") { DaysOffChangeChecks().dayOffAfterPay() }
run("DaysOffChangeChecks.dayOffRemoved") { DaysOffChangeChecks().dayOffRemoved() }
run("DaysOffChangeChecks.holidayUnticked") { DaysOffChangeChecks().holidayUnticked() }
run("DaysOffChangeChecks.fixedDayUnaffected") { DaysOffChangeChecks().fixedDayUnaffected() }
run("DaysOffChangeChecks.recordsItselfOnce") { DaysOffChangeChecks().recordsItselfOnce() }
run("DaysOffChangeChecks.leftoverSkipStays") { DaysOffChangeChecks().leftoverSkipStays() }
run("DaysOffChangeChecks.deletedStaysDeleted") { DaysOffChangeChecks().deletedStaysDeleted() }
run("SettlementChecks.replay4") { SettlementChecks().replay(part: 4) }
run("NoCategoryScheduledChecks.fixedPaymentCounts") { NoCategoryScheduledChecks().fixedPaymentCounts() }
run("NoCategoryScheduledChecks.paceCountsIt") { NoCategoryScheduledChecks().paceCountsIt() }
run("NoCategoryScheduledChecks.spendingEstimate") { NoCategoryScheduledChecks().spendingEstimate() }
run("NoCategoryScheduledChecks.notSpending") { NoCategoryScheduledChecks().notSpending() }
run("NotPlannedYetChecks.partPlanned") { NotPlannedYetChecks().partPlanned() }
run("NotPlannedYetChecks.coveredByThePlans") { NotPlannedYetChecks().coveredByThePlans() }
run("NotPlannedYetChecks.laterMonthsWithoutPlans") { NotPlannedYetChecks().laterMonthsWithoutPlans() }
run("NotPlannedYetChecks.estimateLoweredOrPaused") { NotPlannedYetChecks().estimateLoweredOrPaused() }
run("NotPlannedYetChecks.cashCheckAndPace") { NotPlannedYetChecks().cashCheckAndPace() }
run("NotPlannedYetChecks.savingsAreNotSpending") { NotPlannedYetChecks().savingsAreNotSpending() }
run("NotPlannedYetChecks.risesWithTheEstimate") { NotPlannedYetChecks().risesWithTheEstimate() }
run("CountedOnTopChecks.saysWhy") { CountedOnTopChecks().saysWhy() }
run("CountedOnTopChecks.billsAndEndings") { CountedOnTopChecks().billsAndEndings() }
run("CountedOnTopChecks.letTheBudgetPlanIt") { CountedOnTopChecks().letTheBudgetPlanIt() }
run("CountedOnTopChecks.keepBoth") { try CountedOnTopChecks().keepBoth() }
run("DataUndoChecks.onlyItsOwnChange") { DataUndoChecks().onlyItsOwnChange() }
run("DataUndoChecks.sameValuesAgain") { DataUndoChecks().sameValuesAgain() }
run("FieldNumberChecks.decimalComma") { FieldNumberChecks().decimalComma() }
run("FieldNumberChecks.decimalPoint") { FieldNumberChecks().decimalPoint() }
run("FieldNumberChecks.rates") { FieldNumberChecks().rates() }
run("FieldNumberChecks.notANumber") { FieldNumberChecks().notANumber() }
run("FieldNumberChecks.everyRegionReadsWhatItShows") { FieldNumberChecks().everyRegionReadsWhatItShows() }
run("FieldNumberChecks.unchangedKeepsEveryDecimal") { FieldNumberChecks().unchangedKeepsEveryDecimal() }
run("BudgetForecastAgreeChecks.thisMonth") { BudgetForecastAgreeChecks().thisMonth() }
run("BudgetForecastAgreeChecks.laterMonths") { BudgetForecastAgreeChecks().laterMonths() }
run("BudgetForecastAgreeChecks.groupSharesOnePlan") { BudgetForecastAgreeChecks().groupSharesOnePlan() }
run("BudgetForecastAgreeChecks.zeroOnPurposeKeepsItsOwnRow") { BudgetForecastAgreeChecks().zeroOnPurposeKeepsItsOwnRow() }
run("BudgetForecastAgreeChecks.monthAtNothingOnPurpose") { BudgetForecastAgreeChecks().monthAtNothingOnPurpose() }
run("BudgetForecastAgreeChecks.noCategoryCounts") { BudgetForecastAgreeChecks().noCategoryCounts() }
run("BudgetForecastAgreeChecks.savingsIsNotDayToDay") { BudgetForecastAgreeChecks().savingsIsNotDayToDay() }
run("BudgetForecastAgreeChecks.classesFromJanuaryAgree") { BudgetForecastAgreeChecks().classesFromJanuaryAgree() }
run("BudgetForecastAgreeChecks.kindsByMonth") { BudgetForecastAgreeChecks().kindsByMonth() }
run("BudgetForecastAgreeChecks.keptEstimateComesOffItsPlan") { BudgetForecastAgreeChecks().keptEstimateComesOffItsPlan() }
run("BudgetForecastAgreeChecks.everyMonthsPlansAreTheBudgets") { BudgetForecastAgreeChecks().everyMonthsPlansAreTheBudgets() }
run("ClosedMonthChecks.householdIsAsSaid") { ClosedMonthChecks().householdIsAsSaid() }
run("ClosedMonthChecks.planFromThisMonthOn") { ClosedMonthChecks().planFromThisMonthOn() }
run("ClosedMonthChecks.planOnlyThisMonth") { ClosedMonthChecks().planOnlyThisMonth() }
run("ClosedMonthChecks.planLessAndCovering") { ClosedMonthChecks().planLessAndCovering() }
run("ClosedMonthChecks.buildPlans") { ClosedMonthChecks().buildPlans() }
run("ClosedMonthChecks.buildPlansWithACushionThere") { ClosedMonthChecks().buildPlansWithACushionThere() }
run("ClosedMonthChecks.removeFromBudget") { ClosedMonthChecks().removeFromBudget() }
run("ClosedMonthChecks.clearMyBudget") { ClosedMonthChecks().clearMyBudget() }
run("ClosedMonthChecks.settingsMonthlyBudget") { ClosedMonthChecks().settingsMonthlyBudget() }
run("ClosedMonthChecks.merging") { ClosedMonthChecks().merging() }
run("ClosedMonthChecks.mergingKeepsEachMonthsTotal") { ClosedMonthChecks().mergingKeepsEachMonthsTotal() }
run("ClosedMonthChecks.kindOnThatMonthsPlan") { ClosedMonthChecks().kindOnThatMonthsPlan() }
run("ClosedMonthChecks.keptPlacementUndone") { ClosedMonthChecks().keptPlacementUndone() }
run("ClosedMonthChecks.planFromALaterMonth") { ClosedMonthChecks().planFromALaterMonth() }
run("ClosedMonthChecks.laterPlanThenLowerKeepsClosedMonths") { ClosedMonthChecks().laterPlanThenLowerKeepsClosedMonths() }
run("ClosedMonthChecks.keptPlacementWithoutItsMonth") { try ClosedMonthChecks().keptPlacementWithoutItsMonth() }
run("ClosedMonthChecks.earlierLowerPlanKeepsFromThen") { ClosedMonthChecks().earlierLowerPlanKeepsFromThen() }
run("ClosedMonthChecks.buildYourBudgetKeepsTheStartMonth") { ClosedMonthChecks().buildYourBudgetKeepsTheStartMonth() }
run("ClosedMonthChecks.movedYourselfCoversEveryMonth") { ClosedMonthChecks().movedYourselfCoversEveryMonth() }
run("ClosedMonthChecks.buildPlansWithANewCushion") { ClosedMonthChecks().buildPlansWithANewCushion() }
run("StatementAccountAgreeChecks.chequingAtTwoBanks") { try StatementAccountAgreeChecks().chequingAtTwoBanks() }
run("StatementAccountAgreeChecks.twoCards") { try StatementAccountAgreeChecks().twoCards() }
run("StatementAccountAgreeChecks.twoAtTheSameBank") { try StatementAccountAgreeChecks().twoAtTheSameBank() }
run("StatementAccountAgreeChecks.cardsMadeByAddAccount") { try StatementAccountAgreeChecks().cardsMadeByAddAccount() }
run("StatementAccountAgreeChecks.numberWithSpacesOrDashes") { try StatementAccountAgreeChecks().numberWithSpacesOrDashes() }
run("StatementAccountAgreeChecks.accountWithNoNumber") { try StatementAccountAgreeChecks().accountWithNoNumber() }
run("StatementAccountAgreeChecks.digitsInsideANumber") { try StatementAccountAgreeChecks().digitsInsideANumber() }
run("StatementAccountAgreeChecks.sameFourDigits") { try StatementAccountAgreeChecks().sameFourDigits() }
run("StatementAccountAgreeChecks.digitsOverName") { try StatementAccountAgreeChecks().digitsOverName() }
run("MonthCloseChecks.leftoverGoesToNextMonth") { MonthCloseChecks().leftoverGoesToNextMonth() }
run("MonthCloseChecks.nothingIsMadeUp") { MonthCloseChecks().nothingIsMadeUp() }
run("MonthCloseChecks.potStartsAtTheFirstTransaction") { MonthCloseChecks().potStartsAtTheFirstTransaction() }
run("MonthCloseChecks.mergingCarriesWhatMoved") { MonthCloseChecks().mergingCarriesWhatMoved() }
run("MonthCloseChecks.renameChangesNothing") { MonthCloseChecks().renameChangesNothing() }
run("MonthCloseChecks.refundNextMonthCountsWhenItArrives") { MonthCloseChecks().refundNextMonthCountsWhenItArrives() }
run("MonthCloseChecks.latePurchaseInAClosedMonth") { MonthCloseChecks().latePurchaseInAClosedMonth() }
run("MonthCloseChecks.closingOutOfOrder") { MonthCloseChecks().closingOutOfOrder() }
run("ClosedRunChecks.readsCostTheSame") { ClosedRunChecks().readsCostTheSame() }
run("ClosedRunChecks.chainPassesOnInOrder") { ClosedRunChecks().chainPassesOnInOrder() }
run("ClosedRunChecks.latePurchaseConservesMoney") { ClosedRunChecks().latePurchaseConservesMoney() }
run("PlanPlayChecks.previewsWorkOnACopy") { PlanPlayChecks().previewsWorkOnACopy() }
run("PlanPlayChecks.pickingAppliesWhatWasPreviewed") { PlanPlayChecks().pickingAppliesWhatWasPreviewed() }
run("PlanPlayChecks.answerRestInTheScenarioOnScreen") { PlanPlayChecks().answerRestInTheScenarioOnScreen() }
run("PlanPlayChecks.removedTransfersLoseTheirMatches") { PlanPlayChecks().removedTransfersLoseTheirMatches() }
run("PlanPlayChecks.removingTransfersKeepsEveryPayment") { PlanPlayChecks().removingTransfersKeepsEveryPayment() }
run("PlanPlayChecks.startOverKeepsYourAsNeededTransfer") { PlanPlayChecks().startOverKeepsYourAsNeededTransfer() }
run("PayDayRuleChecks.sharedRuleAgreesWithTheOldPlaces") { PayDayRuleChecks().sharedRuleAgreesWithTheOldPlaces() }
run("PayDayRuleChecks.windowEdge") { PayDayRuleChecks().windowEdge() }
run("ReadOnceChecks.placementGivesWhatTheReaderGave") { try ReadOnceChecks().placementGivesWhatTheReaderGave() }
run("ReadOnceChecks.moneyCellsAsBefore") { ReadOnceChecks().moneyCellsAsBefore() }
run("BillRuleChecks.taxRateAsBefore") { BillRuleChecks().taxRateAsBefore() }
run("BillRuleChecks.reviewAsBefore") { BillRuleChecks().reviewAsBefore() }
run("BillRuleChecks.sameUseAsBefore") { try BillRuleChecks().sameUseAsBefore() }
run("BillRuleChecks.rematchReachAsBefore") { BillRuleChecks().rematchReachAsBefore() }
run("TermBillChecks.yearlyBillerFromAFirstBill") { try TermBillChecks().yearlyBillerFromAFirstBill() }
run("TermBillChecks.renewalMovesTheDueDateAYear") { try TermBillChecks().renewalMovesTheDueDateAYear() }
run("TermBillChecks.monthlyBillerAsBefore") { try TermBillChecks().monthlyBillerAsBefore() }
run("TermBillChecks.forecastOnlyOnTheDueDate") { try TermBillChecks().forecastOnlyOnTheDueDate() }
run("TermBillChecks.everyFewMonths") { try TermBillChecks().everyFewMonths() }
run("TermBillChecks.recordedPaymentMovesWithTheTerm") { try TermBillChecks().recordedPaymentMovesWithTheTerm() }
run("TermBillChecks.nextAfterAWeekendMove") { try TermBillChecks().nextAfterAWeekendMove() }
run("TermBillChecks.quarterlyRenewalKeepsEarlierPayments") { try TermBillChecks().quarterlyRenewalKeepsEarlierPayments() }
run("TermBillChecks.everyBillKeepsItsPaymentMonth") { try TermBillChecks().everyBillKeepsItsPaymentMonth() }
run("TermBillChecks.nextEstimateOnTheNextPayment") { try TermBillChecks().nextEstimateOnTheNextPayment() }
run("TermBillChecks.earlierRenewalKeepsTheFirstPayment") { try TermBillChecks().earlierRenewalKeepsTheFirstPayment() }
run("TermBillChecks.laterStartStillHasANextPayment") { try TermBillChecks().laterStartStillHasANextPayment() }
run("TermBillChecks.renewalTwoWeeksEarlierKeepsLastYear") { try TermBillChecks().renewalTwoWeeksEarlierKeepsLastYear() }
run("TermBillChecks.twoMovesDontAddATermBefore") { try TermBillChecks().twoMovesDontAddATermBefore() }
run("TermBillChecks.paidDayByScheduledDate") { try TermBillChecks().paidDayByScheduledDate() }
run("TermBillChecks.recordedPaymentMovesAcrossNewYear") { try TermBillChecks().recordedPaymentMovesAcrossNewYear() }
run("TermBillChecks.misreadFarTermMovesNothing") { try TermBillChecks().misreadFarTermMovesNothing() }
run("ScheduledItemChecks.yearlyOnceAYear") { try ScheduledItemChecks().yearlyOnceAYear() }
run("ScheduledItemChecks.matchTextLinksTheTransaction") { try ScheduledItemChecks().matchTextLinksTheTransaction() }
run("ScheduledItemChecks.undoRemovesIt") { try ScheduledItemChecks().undoRemovesIt() }
run("ScheduledItemChecks.refusals") { try ScheduledItemChecks().refusals() }
run("BudgetPlanToolChecks.fromThisMonthOn") { try BudgetPlanToolChecks().fromThisMonthOn() }
run("BudgetPlanToolChecks.onlyThisMonth") { try BudgetPlanToolChecks().onlyThisMonth() }
run("BudgetPlanToolChecks.touchesNothingElse") { try BudgetPlanToolChecks().touchesNothingElse() }
run("BudgetPlanToolChecks.showUnder") { try BudgetPlanToolChecks().showUnder() }
run("BudgetPlanToolChecks.estimateOnlyWhenReading") { try BudgetPlanToolChecks().estimateOnlyWhenReading() }
run("BudgetPlanToolChecks.refusals") { try BudgetPlanToolChecks().refusals() }
run("BudgetPlanToolChecks.reviewCases") { try BudgetPlanToolChecks().reviewCases() }
run("BudgetPlanToolChecks.undo") { try BudgetPlanToolChecks().undo() }
run("CoverToolChecks.fromAnotherCategory") { try CoverToolChecks().fromAnotherCategory() }
run("CoverToolChecks.fromNextMonth") { try CoverToolChecks().fromNextMonth() }
run("CoverToolChecks.partOfIt") { try CoverToolChecks().partOfIt() }
run("CoverToolChecks.refusals") { try CoverToolChecks().refusals() }
run("CoverToolChecks.reviewCases") { try CoverToolChecks().reviewCases() }
run("CoverToolChecks.undo") { try CoverToolChecks().undo() }
run("RaiseToolChecks.grossFromADate") { try RaiseToolChecks().grossFromADate() }
run("RaiseToolChecks.salaryAndPercent") { try RaiseToolChecks().salaryAndPercent() }
run("RaiseToolChecks.replacesTheSameDay") { try RaiseToolChecks().replacesTheSameDay() }
run("RaiseToolChecks.yearly") { try RaiseToolChecks().yearly() }
run("RaiseToolChecks.refusals") { try RaiseToolChecks().refusals() }
run("RaiseToolChecks.reviewCases") { try RaiseToolChecks().reviewCases() }
run("RaiseToolChecks.undo") { try RaiseToolChecks().undo() }
run("RecordTransactionChecks.spending") { try RecordTransactionChecks().spending() }
run("RecordTransactionChecks.matchesScheduled") { try RecordTransactionChecks().matchesScheduled() }
run("RecordTransactionChecks.transferBothSides") { try RecordTransactionChecks().transferBothSides() }
run("RecordTransactionChecks.split") { try RecordTransactionChecks().split() }
run("RecordTransactionChecks.againForASecond") { try RecordTransactionChecks().againForASecond() }
run("RecordTransactionChecks.undoTakesItBack") { try RecordTransactionChecks().undoTakesItBack() }
run("RecordTransactionChecks.payStatementSplit") { try RecordTransactionChecks().payStatementSplit() }
run("RecordTransactionChecks.refusals") { RecordTransactionChecks().refusals() }
run("ManageCategoryChecks.adds") { try ManageCategoryChecks().adds() }
run("ManageCategoryChecks.renames") { try ManageCategoryChecks().renames() }
run("ManageCategoryChecks.moves") { try ManageCategoryChecks().moves() }
run("ManageCategoryChecks.undoTakesItBack") { try ManageCategoryChecks().undoTakesItBack() }
run("ManageCategoryChecks.refusals") { try ManageCategoryChecks().refusals() }
run("AssistantCloseChecks.listsChoicesWithoutTo") { AssistantCloseChecks().listsChoicesWithoutTo() }
run("AssistantCloseChecks.leftoverToNextMonth") { try AssistantCloseChecks().leftoverToNextMonth() }
run("AssistantCloseChecks.leftoverToPot") { try AssistantCloseChecks().leftoverToPot() }
run("AssistantCloseChecks.overspentCoveredByNextMonth") { try AssistantCloseChecks().overspentCoveredByNextMonth() }
run("AssistantCloseChecks.cushion") { try AssistantCloseChecks().cushion() }
run("AssistantCloseChecks.sharedPotNames") { try AssistantCloseChecks().sharedPotNames() }
run("AssistantCloseChecks.undoTakesItBack") { try AssistantCloseChecks().undoTakesItBack() }
run("AssistantCloseChecks.refusals") { try AssistantCloseChecks().refusals() }
run("MortgageUpdateChecks.renewal") { try MortgageUpdateChecks().renewal() }
run("MortgageUpdateChecks.newPayment") { try MortgageUpdateChecks().newPayment() }
run("MortgageUpdateChecks.extras") { try MortgageUpdateChecks().extras() }
run("MortgageUpdateChecks.interestGuard") { try MortgageUpdateChecks().interestGuard() }
run("MortgageUpdateChecks.undoTakesItBack") { try MortgageUpdateChecks().undoTakesItBack() }
run("MortgageUpdateChecks.refusals") { try MortgageUpdateChecks().refusals() }
run("MortgageUpdateChecks.unusedChange") { try MortgageUpdateChecks().unusedChange() }
run("MortgageUpdateChecks.shiftedCorrection") { try MortgageUpdateChecks().shiftedCorrection() }
run("MortgageUpdateChecks.sameDayChanges") { try MortgageUpdateChecks().sameDayChanges() }
run("MortgageUpdateChecks.recordedPaymentSplitAgain") { try MortgageUpdateChecks().recordedPaymentSplitAgain() }
run("MortgageUpdateChecks.renewalWithNewPayment") { try MortgageUpdateChecks().renewalWithNewPayment() }
run("MortgageUpdateChecks.holidayShift") { try MortgageUpdateChecks().holidayShift() }
run("MortgageUpdateChecks.sameBalanceTwice") { try MortgageUpdateChecks().sameBalanceTwice() }
run("MortgageUpdateChecks.midMonthBalance") { try MortgageUpdateChecks().midMonthBalance() }
run("EditTransactionChecks.typedInAmount") { try EditTransactionChecks().typedInAmount() }
run("EditTransactionChecks.typedInDateAccountPayee") { try EditTransactionChecks().typedInDateAccountPayee() }
run("EditTransactionChecks.typedInTransferAndBack") { try EditTransactionChecks().typedInTransferAndBack() }
run("EditTransactionChecks.typedInIncomeFromAccount") { try EditTransactionChecks().typedInIncomeFromAccount() }
run("EditTransactionChecks.automaticNoteGoes") { try EditTransactionChecks().automaticNoteGoes() }
run("EditTransactionChecks.importedKeepsTheBanks") { try EditTransactionChecks().importedKeepsTheBanks() }
run("EditTransactionChecks.sameTwice") { try EditTransactionChecks().sameTwice() }
run("EditTransactionChecks.undoTakesItBack") { try EditTransactionChecks().undoTakesItBack() }
run("EditTransactionChecks.refusals") { try EditTransactionChecks().refusals() }
run("AssistantPayeeRuleChecks.filesWhatsWaiting") { try AssistantPayeeRuleChecks().filesWhatsWaiting() }
run("AssistantPayeeRuleChecks.accountAndTransfer") { try AssistantPayeeRuleChecks().accountAndTransfer() }
run("AssistantPayeeRuleChecks.nothingWaitingAndUndo") { try AssistantPayeeRuleChecks().nothingWaitingAndUndo() }
run("AssistantPayeeRuleChecks.refusals") { try AssistantPayeeRuleChecks().refusals() }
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
