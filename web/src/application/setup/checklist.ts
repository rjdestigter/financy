import { type Household, jobsOf } from "../../contexts/household/index.ts"
import { findAccount, isImported, register } from "../../contexts/ledger/index.ts"
import { type Day, Days } from "../../shared-kernel/index.ts"
import { billersHere } from "../bills/history.ts"
import { provinceWords } from "../province-words.ts"
import { regularIn, regularWords } from "./scheduled-already.ts"

/*
 * What the first-run setup lists while an assistant does it: each part it can fill in, and whether that's there, waiting for the person, or not there
 * yet. It's made from the household as it is, so it fills in as the assistant works. `get_setup_status` says as much to the assistant.
 */

export interface ChecklistRow {
  readonly id: "province" | "accounts" | "regularItems" | "pay" | "bills" | "mortgage"
  readonly title: string
  readonly detail: string
  /** `needsYou`: found, and the person says which of it to keep. */
  readonly mark: "done" | "needsYou" | "notYet"
}
export interface SetupChecklist {
  readonly rows: ReadonlyArray<ChecklistRow>
  /** Nothing was added yet: there's the province and nothing else. */
  readonly isWaiting: boolean
}

const count = (n: number, one: string): string => `${n} ${one}${n === 1 ? "" : "s"}`
const names = (all: ReadonlyArray<{ readonly name: string }>): string => all.map((a) => a.name).join(", ")

const accounts = ({ ledger }: Household): string => {
  const all = ledger.accounts, days = register(ledger).filter((r) => isImported(r.posting)).map((r) => r.day)
  return all.length === 0 ? "None yet. They're made from the statements you hand your assistant." : `${count(all.length, "account")}: ${names(all)}.${
    days.length === 0 ? "" : ` ${count(days.length, "transaction")} from statements, ${Days.mediumDate(days.reduce(Days.earliest))} to ${Days.mediumDate(days.reduce(Days.latest))}.`}`
}
const regularItems = (scheduled: string, found: number, hasRows: boolean): string =>
  found > 0 ? `${found} found repeating in your statements${scheduled === "" ? "" : `, besides ${scheduled} already scheduled`}. Tick the ones to keep.`
    : scheduled !== "" ? `${scheduled} scheduled.`
    : hasRows ? "Nothing repeats in your statements yet. It takes a few months of them." : "Nothing yet. Financy finds them in your statements."

/** With how many regular items the statements show that aren't scheduled. */
export const setupChecklist = (h: Household, today: Day, found: number): SetupChecklist => {
  const paid = jobsOf(h).filter((j) => j.statements.length > 0), billers = billersHere(h).map((b) => b.item), scheduled = regularWords(regularIn(h, today))
  const payer = h.mortgage && findAccount(h.ledger, h.mortgage.payFromAccountID), isThere = (is: boolean): ChecklistRow["mark"] => (is ? "done" : "notYet")
  return {
    isWaiting: h.ledger.accounts.length === 0 && h.scheduling.items.length === 0 && paid.length === 0 && !h.mortgage && (h.purchases.receipts ?? []).length === 0,
    rows: [
      // No tool sets it. It's shown with the forecast, where it can be changed.
      { id: "province", title: "Province", detail: provinceWords(h.daysOff.province), mark: "done" },
      { id: "accounts", title: "Accounts", detail: accounts(h), mark: isThere(h.ledger.accounts.length > 0) },
      { id: "regularItems", title: "Regular pay and bills", detail: regularItems(scheduled, found, h.ledger.entries.some((e) => e.kind === "recorded")), mark: found > 0 ? "needsYou" : isThere(scheduled !== "") },
      {
        id: "pay", title: "Your pay", mark: isThere(paid.length > 0),
        detail: paid.length === 0 ? "No pay statement yet. One or two recent ones give exact take-home, tax, CPP and EI."
          : `${paid.map((j) => `${j.employer}: ${count(j.statements.length, "pay statement")}, the latest ${Days.mediumDate(j.statements.map((s) => s.payDate).reduce(Days.latest))}`).join("; ")}.`
      },
      {
        id: "bills", title: "Utility bills", mark: isThere(billers.length > 0),
        detail: billers.length === 0 ? "No bill yet. A recent one from each provider breaks it into its lines." : `${names(billers)}: set up from ${billers.length === 1 ? "its bill" : "their bills"}.`
      },
      {
        id: "mortgage", title: "Mortgage", mark: isThere(h.mortgage !== undefined),
        detail: h.mortgage ? `Set up from its statement${payer ? `, paid from ${payer.name}` : ""}. Its terms are on the Mortgage screen.`
          : "None yet. Your mortgage statement gives what's owed, the rate and the payment. Skip it if you don't have one."
      }
    ]
  }
}
