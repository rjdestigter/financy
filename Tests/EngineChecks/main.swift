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
    current = name
    let before = failures
    do { try body() } catch { failures += 1; print("  ✘ \(name) threw \(error)") }
    print(failures == before ? "✔ \(name)" : "✘ \(name)")
}
// For a test copy of the app: FINANCES_WRITE_DEMO=<path> writes the made-up demo household there and stops.
if let path = ProcessInfo.processInfo.environment["FINANCES_WRITE_DEMO"] {
    let day = ProcessInfo.processInfo.environment["FINANCES_TODAY"].flatMap { Day(iso: $0) } ?? Day.today()
    // FINANCES_OLD_PLAN: with the plan as it was before one forecast, to see it converted when the app opens it.
    var demo = Demo.make(today: day, oneForecast: ProcessInfo.processInfo.environment["FINANCES_OLD_PLAN"] == nil)
    // FINANCES_PLAY_TO_SHORT: with the plan played up to its first question about coming up short, to see that card.
    if ProcessInfo.processInfo.environment["FINANCES_PLAY_TO_SHORT"] != nil {
        demo.makeMovesScheduled(today: day)
        demo.startPlayOver()
        for _ in 0..<20 {
            guard let p = demo.playProjection(today: day), let q = demo.nextPlayQuestion(today: day, projection: p), q.kind != .short,
                  let a = q.accounts.first.flatMap({ demo.account($0) }) else { break }
            demo.answerPlay(q, with: a, today: day)
        }
    }
    // FINANCES_PROVINCE: living somewhere else, by its two-letter code (ON, QC), to see that province's screens.
    if let p = ProcessInfo.processInfo.environment["FINANCES_PROVINCE"].flatMap(Province.init(rawValue:)) { demo.settings.home = p }
    try DataFile(url: URL(fileURLWithPath: path)).save(demo)
    print("Wrote the demo household to \(path)")
    exit(0)
}
run("DayTests.weekdays") { DayTests().weekdays() }
run("DayTests.roundTrip") { DayTests().roundTrip() }
run("DayTests.addMonthsClamps") { DayTests().addMonthsClamps() }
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
run("ProjectionTests.projectsAndFindsLowPoint") { ProjectionTests().projectsAndFindsLowPoint() }
run("ManualTests.cardPaymentClearsCard") { ManualTests().cardPaymentClearsCard() }
run("ManualTests.markAsPaidTakesItOffTheForecast") { ManualTests().markAsPaidTakesItOffTheForecast() }
run("ManualTests.skipAndRestore") { ManualTests().skipAndRestore() }
run("ManualTests.statementReplacesTypedEntry") { try ManualTests().statementReplacesTypedEntry() }
run("InterestTests.paidMonthlyOnDailyBalance") { InterestTests().paidMonthlyOnDailyBalance() }
run("InvestmentTests.growsWithContributions") { InvestmentTests().growsWithContributions() }
run("LongRangeTests.paymentsStopAtPayoff") { LongRangeTests().paymentsStopAtPayoff() }
run("AssetTests.changesByYearlyRate") { AssetTests().changesByYearlyRate() }
run("AutoRecordTests.recordsDueOccurrencesOnce") { AutoRecordTests().recordsDueOccurrencesOnce() }
run("CategoryTests.migratesGroupsToTree") { CategoryTests().migratesGroupsToTree() }
run("CategoryTests.editsTheTree") { CategoryTests().editsTheTree() }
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
run("BillFileTests.readsAndFiles") { try BillFileTests().readsAndFiles() }
run("BillFileTests.setsUpABillerAndFilesBills") { try BillFileTests().setsUpABillerAndFilesBills() }
run("BillFileTests.keepsTheBillsDocument") { try BillFileTests().keepsTheBillsDocument() }
run("TypedInBalanceTests.oldEntriesDontMoveTheBalance") { TypedInBalanceTests().oldEntriesDontMoveTheBalance() }
run("BillPaymentTests.billUpdatesARecordedPayment") { try BillPaymentTests().billUpdatesARecordedPayment() }
run("BillPaymentTests.statementReplacesAnEstimatedPayment") { BillPaymentTests().statementReplacesAnEstimatedPayment() }
run("BudgetFromBillsTests.plansFromBills") { BudgetFromBillsTests().plansFromBills() }
run("JobChecks.risingAmounts") { JobChecks().risingAmounts() }
run("JobChecks.secondJobPays") { JobChecks().secondJobPays() }
run("JobChecks.secondJobInRetirement") { JobChecks().secondJobInRetirement() }
run("JobChecks.statementsFileToTheirJob") { try JobChecks().statementsFileToTheirJob() }
run("PayProvinceChecks.quebecLinesFit") { try PayProvinceChecks().quebecLinesFit() }
run("PayProvinceChecks.qpipStopsAtItsMaximum") { try PayProvinceChecks().qpipStopsAtItsMaximum() }
run("PayProvinceChecks.employerMatchInFrench") { try PayProvinceChecks().employerMatchInFrench() }
run("PayProvinceChecks.otherProvinces") { try PayProvinceChecks().otherProvinces() }
run("PayProvinceChecks.worksInQuebec") { try PayProvinceChecks().worksInQuebec() }
run("PayProvinceChecks.provinceInContext") { try PayProvinceChecks().provinceInContext() }
run("PayProvinceChecks.taxEstimateByProvince") { try PayProvinceChecks().taxEstimateByProvince() }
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
run("SnapshotChecks.balancesAddUp") { SnapshotChecks().balancesAddUp() }
run("SnapshotChecks.pastBalances") { SnapshotChecks().pastBalances() }
run("SnapshotChecks.totals") { SnapshotChecks().totals() }
run("SnapshotChecks.weekStarts") { SnapshotChecks().weekStarts() }
run("SnapshotChecks.months") { SnapshotChecks().months() }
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
run("ReadChecks.calendar") { try ReadChecks().calendar() }
run("ReadChecks.budget") { try ReadChecks().budget() }
run("ActChecks.offByDefault") { try ActChecks().offByDefault() }
run("ActChecks.markPaid") { try ActChecks().markPaid() }
run("ActChecks.markTransfer") { try ActChecks().markTransfer() }
run("ActChecks.skip") { try ActChecks().skip() }
run("ActChecks.categorize") { try ActChecks().categorize() }
run("ActChecks.setBalance") { try ActChecks().setBalance() }
run("ActChecks.listed") { ActChecks().listed() }
run("AskChecks.switches") { AskChecks().switches() }
run("AskChecks.refusalSaysWhich") { AskChecks().refusalSaysWhich() }
run("AskChecks.asking") { AskChecks().asking() }
run("AskChecks.wording") { AskChecks().wording() }
run("MortgageSplitTests.addsTheCategories") { MortgageSplitTests().addsTheCategories() }
run("MortgageSplitTests.futurePaymentsFollowTheSchedule") { MortgageSplitTests().futurePaymentsFollowTheSchedule() }
run("MortgageSplitTests.pastPaymentsWorkBackFromTheBalance") { MortgageSplitTests().pastPaymentsWorkBackFromTheBalance() }
run("MortgageSplitTests.usesTheBanksNumbers") { MortgageSplitTests().usesTheBanksNumbers() }
run("MortgageSplitTests.markingAPaymentSplitsIt") { MortgageSplitTests().markingAPaymentSplitsIt() }
run("PayrollTests.matchesTheStatements") { PayrollTests().matchesTheStatements() }
run("PayrollTests.filesAndForecasts") { try PayrollTests().filesAndForecasts() }
run("PayrollTests.roundsHalfCentsUp") { PayrollTests().roundsHalfCentsUp() }
run("PayrollTests.refusesAStatementThatDoesntAddUp") { PayrollTests().refusesAStatementThatDoesntAddUp() }
run("WealthsimpleTests.readsAccountsAndActivity") { WealthsimpleTests().readsAccountsAndActivity() }
run("WealthsimpleTests.syncLandsInTheData") { WealthsimpleTests().syncLandsInTheData() }
run("WealthsimpleTests.managedAccountsAndGroupContributions") { WealthsimpleTests().managedAccountsAndGroupContributions() }
run("InvestmentReportTests.periodReturns") { InvestmentReportTests().periodReturns() }
run("InvestmentReportTests.tfsaContributions") { InvestmentReportTests().tfsaContributions() }
run("InvestmentReportTests.readsHoldings") { InvestmentReportTests().readsHoldings() }
run("ProfileTests.listCreateSwitchRemove") { ProfileTests().listCreateSwitchRemove() }
run("ProfileTests.nothingOfYours") { ProfileTests().nothingOfYours() }
run("ProfileTests.demoIsRealistic") { ProfileTests().demoIsRealistic() }
run("RateScenarioTests.defaults") { RateScenarioTests().defaults() }
run("RateScenarioTests.forecastFollowsTheScenario") { RateScenarioTests().forecastFollowsTheScenario() }
run("RetirementTests.governmentPensions") { RetirementTests().governmentPensions() }
run("RetirementTests.demoPlan") { RetirementTests().demoPlan() }
run("RetirementTests.followsRecurringItems") { RetirementTests().followsRecurringItems() }
run("RetirementTests.drawdownInTheForecast") { RetirementTests().drawdownInTheForecast() }
run("RetirementTests.jobsAndPeriodsStandAlone") { RetirementTests().jobsAndPeriodsStandAlone() }
run("RetirementTests.payrollRRSPFromPay") { RetirementTests().payrollRRSPFromPay() }
run("RetirementTests.yearlyRaises") { RetirementTests().yearlyRaises() }
run("RetirementTests.homeSale") { RetirementTests().homeSale() }
run("RetirementTests.partlyIndexedPension") { RetirementTests().partlyIndexedPension() }
run("RetirementTests.savesAndLoads") { try RetirementTests().savesAndLoads() }
run("AutoPlanChecks.switching") { try AutoPlanChecks().switching() }
run("AutoPlanChecks.takesOver") { AutoPlanChecks().takesOver() }
run("AutoPlanChecks.runsOut") { AutoPlanChecks().runsOut() }
run("AutoPlanChecks.coversAndOrder") { AutoPlanChecks().coversAndOrder() }
run("AutoPlanChecks.registeredAccounts") { AutoPlanChecks().registeredAccounts() }
run("AutoPlanChecks.rrifMinimums") { AutoPlanChecks().rrifMinimums() }
run("CoupleChecks.twoReturns") { CoupleChecks().twoReturns() }
run("CoupleChecks.pensionSplitting") { CoupleChecks().pensionSplitting() }
run("CoupleChecks.owners") { CoupleChecks().owners() }
run("SeniorsChecks.formulas") { SeniorsChecks().formulas() }
run("SeniorsChecks.inTheForecast") { SeniorsChecks().inTheForecast() }
run("SeniorsChecks.yearAfter") { SeniorsChecks().yearAfter() }
run("CoupleChecks.pensionKinds") { CoupleChecks().pensionKinds() }
run("CoupleChecks.jointRegistered") { CoupleChecks().jointRegistered() }
run("CoupleChecks.partnerTurns65") { CoupleChecks().partnerTurns65() }
run("RetirementLimitsChecks.lifMaximum") { RetirementLimitsChecks().lifMaximum() }
run("RetirementLimitsChecks.lockedIn") { RetirementLimitsChecks().lockedIn() }
run("RetirementLimitsChecks.ownWithdrawals") { RetirementLimitsChecks().ownWithdrawals() }
run("RetirementLimitsChecks.grossUpPastMinimum") { RetirementLimitsChecks().grossUpPastMinimum() }
run("RetirementLimitsChecks.shortDays") { RetirementLimitsChecks().shortDays() }
run("AutoPlanChecks.grossUp") { AutoPlanChecks().grossUp() }
run("AutoPlanChecks.timeline") { AutoPlanChecks().timeline() }
run("AutoPlanChecks.helpers") { AutoPlanChecks().helpers() }
run("AutoPlanChecks.savingStops") { AutoPlanChecks().savingStops() }
run("AutoPlanChecks.demoPlan") { AutoPlanChecks().demoPlan() }
run("OneForecastChecks.converting") { try OneForecastChecks().converting() }
run("OneForecastChecks.rulesFromToday") { OneForecastChecks().rulesFromToday() }
run("OneForecastChecks.timeline") { OneForecastChecks().timeline() }
run("OneForecastChecks.pensionsAndHelpers") { OneForecastChecks().pensionsAndHelpers() }
run("OneForecastChecks.demo") { OneForecastChecks().demo() }
run("TakeHomePayChecks.recognising") { TakeHomePayChecks().recognising() }
run("TakeHomePayChecks.endsWithWork") { TakeHomePayChecks().endsWithWork() }
run("TakeHomePayChecks.taxedAlready") { TakeHomePayChecks().taxedAlready() }
run("TakeHomePayChecks.billedOnTop") { TakeHomePayChecks().billedOnTop() }
run("ScheduledMovesChecks.converting") { try ScheduledMovesChecks().converting() }
run("ScheduledMovesChecks.gapsAndFixes") { ScheduledMovesChecks().gapsAndFixes() }
run("ScheduledMovesChecks.asNeeded") { ScheduledMovesChecks().asNeeded() }
run("ScheduledMovesChecks.playing") { ScheduledMovesChecks().playing() }
run("ScheduledMovesChecks.wholeBalance") { ScheduledMovesChecks().wholeBalance() }
run("ScheduledMovesChecks.workingYearTax") { ScheduledMovesChecks().workingYearTax() }
run("BudgetPlanChecks.addsUp") { BudgetPlanChecks().addsUp() }
run("BudgetPlanChecks.pace") { BudgetPlanChecks().pace() }
run("BudgetPlanChecks.covering") { BudgetPlanChecks().covering() }
run("BudgetPlanChecks.closing") { BudgetPlanChecks().closing() }
run("BudgetPlanChecks.pots") { BudgetPlanChecks().pots() }
run("BudgetPlanChecks.planning") { BudgetPlanChecks().planning() }
run("BudgetPlanChecks.fromHistory") { BudgetPlanChecks().fromHistory() }
run("BudgetPlanChecks.datedPlans") { BudgetPlanChecks().datedPlans() }
run("BudgetPlanChecks.potFunding") { BudgetPlanChecks().potFunding() }
run("BudgetPlanChecks.mergingKeepsTheBook") { BudgetPlanChecks().mergingKeepsTheBook() }
run("BudgetPlanChecks.buildingABudget") { BudgetPlanChecks().buildingABudget() }
run("BudgetPlanChecks.partlyFiled") { BudgetPlanChecks().partlyFiled() }
run("DayToDayChecks.onlySpendingInEffectToday") { DayToDayChecks().onlySpendingInEffectToday() }
run("DayToDayChecks.demoIsItsWeeklyEstimate") { DayToDayChecks().demoIsItsWeeklyEstimate() }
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
