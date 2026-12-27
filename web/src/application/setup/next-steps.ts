import type { Household } from "../../contexts/household/index.ts"
import { jobsOf } from "../../contexts/household/index.ts"
import { isImported, register } from "../../contexts/ledger/index.ts"
import { type AccountId, Days } from "../../shared-kernel/index.ts"
import type { Dealt } from "../dealing.ts"

/* What's left to do once a household is set up, going by what its statements show. */

export interface NextStep {
  readonly kind: "statements" | "regular" | "olderDownload" | "pay" | "bill" | "mortgage" | "budget" | "assistant"
  readonly title: string
  readonly detail: string
  readonly isDone: boolean
  /** The one an older download is for. */
  readonly account?: AccountId
}

/** In less than three months a monthly bill isn't seen often enough to be found. */
export const enoughDays = 88
const utility = /hydro|electric|power|energy|natural gas|utilit|water/i
const count = (n: number, one: string): string => `${n} ${one}${n === 1 ? "" : "s"}`

/** The ones that are done come first: the list starts part of the way through. */
export const nextSteps = (h: Household, isAssistantConnected: boolean): ReadonlyArray<NextStep> => {
  const { items } = h.scheduling, days = Map.groupBy(register(h.ledger).filter((r) => isImported(r.posting)), (r) => r.account), inUse = h.ledger.accounts.filter((a) => days.has(a.id))
  const billers = new Set(h.billing.map((b) => b.item)), hasBill = items.some((i) => billers.has(i.id))
  const steps: ReadonlyArray<NextStep> = [
    inUse.length === 0 ? { kind: "statements", title: "Add your bank downloads", detail: "Each one makes its account, with its balance", isDone: false } : { kind: "statements", title: "Statements added", detail: count(inUse.length, "account"), isDone: true },
    items.length === 0 ? { kind: "regular", title: "Schedule your pay and bills", detail: "So the forecast knows they're coming", isDone: false } : { kind: "regular", title: "Regular items scheduled", detail: count(items.length, "item"), isDone: true },
    ...inUse.flatMap(({ id, name }): ReadonlyArray<NextStep> => {
      const own = days.get(id)!.map((r) => r.day)
      return own.reduce(Days.latest) - own.reduce(Days.earliest) >= enoughDays ? [] : [{ kind: "olderDownload", title: `Add an older download of ${name}`, detail: "So its monthly bills can be found", isDone: false, account: id }]
    }),
    ...(items.some((i) => i.flow.kind === "income") ? [{ kind: "pay", title: "Add a pay statement", detail: "For exact take-home, tax, CPP and EI", isDone: jobsOf(h).some((j) => j.statements.length > 0) } as const] : []),
    ...(hasBill || items.some((i) => utility.test(i.name)) ? [{ kind: "bill", title: "Add a utility bill", detail: "To see its lines, and the next one estimated", isDone: hasBill } as const] : []),
    ...(h.mortgage || items.some((i) => /mortgage/i.test(i.name)) ? [{ kind: "mortgage", title: "Set up your mortgage", detail: "Interest and principal, and your payoff date", isDone: h.mortgage !== undefined } as const] : []),
    { kind: "budget", title: "Set a monthly budget", detail: "For the categories you care about", isDone: h.budget.plans.some((p) => p.monthly > 0) },
    { kind: "assistant", title: "Connect an AI assistant", detail: "Optional. It reads PDFs: pay statements, bills, receipts", isDone: isAssistantConnected }
  ]
  return [...steps.filter((s) => s.isDone), ...steps.filter((s) => !s.isDone)]
}

export const hideNextSteps: Dealt = { command: { domain: "preferences", command: { kind: "showNextSteps", isOn: false } }, says: "Next steps hidden." }
