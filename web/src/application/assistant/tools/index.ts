import type { ToolName } from "../../../contexts/assistance/index.ts"
import type { Tool } from "../tool.ts"
import { addingAccounts } from "./accounts.ts"
import { seeingBalances } from "./balances.ts"
import { addingBills } from "./adding-bills.ts"
import { addingPay } from "./adding-pay.ts"
import { seeingBills } from "./bills.ts"
import { seeingBudget } from "./budget.ts"
import { seeingInvestments } from "./investments.ts"
import { checkingATrade } from "./trade-check.ts"
import { tidyingTheCatalogue } from "./catalogue.ts"
import { dealingWithPayments } from "./expected.ts"
import { filingWhatWasSpent } from "./filing.ts"
import { looking } from "./looking.ts"
import { seeingTheMortgage } from "./mortgage.ts"
import { settingUpTheMortgage } from "./mortgage-setup.ts"
import { changingTheMortgage } from "./mortgage-changes.ts"
import { seeingPay } from "./pay.ts"
import { planningTheBudget } from "./planning.ts"
import { recordingARaise } from "./raise.ts"
import { addingReceipts } from "./receipts.ts"
import { recordingTransactions } from "./recording.ts"
import { findingWhatRepeats, schedulingWhatRepeats } from "./regular.ts"
import { seeingThePlan } from "./retirement.ts"
import { schedulingByHand } from "./scheduling.ts"
import { settingABalance } from "./set-balance.ts"
import { lookingAtTheSetup } from "./setup-status.ts"
import { seeingSpending } from "./spending.ts"
import { addingStatements } from "./statement.ts"
import { seeingATransaction } from "./transaction.ts"

/** The tools there are so far, by name, in the order they're listed. */
export const tools: Readonly<Partial<Record<ToolName, Tool>>> = {
  ...looking, ...lookingAtTheSetup, ...addingBills, ...addingPay, ...addingReceipts, ...findingWhatRepeats, ...addingStatements, ...addingAccounts, ...schedulingWhatRepeats, ...settingUpTheMortgage,
  ...seeingBalances, ...seeingBudget, ...seeingATransaction, ...seeingThePlan, ...seeingInvestments, ...checkingATrade, ...seeingTheMortgage, ...seeingPay, ...seeingSpending, ...seeingBills,
  ...dealingWithPayments, ...filingWhatWasSpent, ...settingABalance, ...recordingTransactions,
  ...schedulingByHand, ...tidyingTheCatalogue, ...planningTheBudget, ...recordingARaise, ...changingTheMortgage
}
