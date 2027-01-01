import type { Household } from "../contexts/household/index.ts"
import { inDayOrder, register, type RegisterRow } from "../contexts/ledger/index.ts"
import { Days, type RowId } from "../shared-kernel/index.ts"
import { type Dealing, doing } from "./dealing.ts"

const named = ({ payee }: RegisterRow): string => payee || "a transaction"

/**
 * Puts a transaction in another's place among its account's of that day, or trades it with the one above or below, so that
 * the balances after each are the ones the bank shows. Undefined when there's nowhere to go.
 */
export const moveWithinDay = (h: Household, row: RowId, to: RowId | -1 | 1): Dealing | undefined => {
  const rows = register(h.ledger), it = rows.find((r) => r.row === row)
  if (!it) return undefined
  const day = inDayOrder(rows.filter((r) => r.account === it.account && r.day === it.day)), from = day.indexOf(it)
  const at = typeof to === "number" ? from + to : day.findIndex((r) => r.row === to), onto = day[at]
  if (!onto || onto === it) return undefined
  return doing(
    h, { domain: "ledger", command: { kind: "orderDay", account: it.account, day: it.day, rows: day.toSpliced(from, 1).toSpliced(at, 0, it).map((r) => r.row) } },
    `Moved ${named(it)} ${at < from ? "before" : "after"} ${named(onto)} on ${Days.shortDate(it.day)}.`
  )
}
