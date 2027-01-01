import type { Household, HouseholdCommand } from "../contexts/household/index.ts"
import { inDayOrder, isImported, register, type RegisterRow } from "../contexts/ledger/index.ts"
import { type AccountId, Days, type RowId } from "../shared-kernel/index.ts"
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

const byDay = (h: Household) => Map.groupBy(inDayOrder(register(h.ledger)), (r) => `${r.account}|${r.day}`)

/**
 * What a file brought in, in the file's order: after what a statement showed of that day before, and before what none has.
 * One that was recorded already, or is the other side of a transfer that was here, would be where that was otherwise. Only
 * days where that differs are put in order, and what someone put in place that no statement has shown stays where it is.
 */
export const inFileOrder = (before: Household, after: Household, file: ReadonlyArray<{ readonly account: AccountId; readonly fingerprint: string }>): ReadonlyArray<HouseholdCommand> => {
  const at = new Map(file.map((f, i) => [`${f.account}|${f.fingerprint}`, i])), was = byDay(before)
  return [...byDay(after)].flatMap(([key, rows]): ReadonlyArray<HouseholdCommand> => {
    const shown = new Map((was.get(key) ?? []).filter((r) => isImported(r.posting)).map((r, i) => [r.row, i]))
    const turn = (r: RegisterRow): number => shown.get(r.row) ?? shown.size + (at.get(`${r.account}|${r.posting.bank?.fingerprint}`) ?? file.length)
    const seen = rows.filter((r) => isImported(r.posting)), sorted = seen.toSorted((a, b) => turn(a) - turn(b)), [first] = rows
    const isPut = ({ day, posting }: RegisterRow): boolean => !isImported(posting) && posting.place?.day === day
    const others = [...sorted, ...rows.filter((r) => !isImported(r.posting) && !isPut(r))].values()
    return !first || sorted.every((r, i) => r === seen[i]) ? [] : [{
      domain: "ledger",
      command: { kind: "orderDay", account: first.account, day: first.day, rows: rows.map((r) => (isPut(r) ? r : others.next().value!).row) }
    }]
  })
}
