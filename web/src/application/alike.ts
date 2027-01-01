import { Equal, Result } from "effect"
import { change, type Household, type HouseholdCommand } from "../contexts/household/index.ts"
import { bankWords, fromNowOn } from "../contexts/importing/index.ts"
import { filedAs, register, type RegisterRow, waits } from "../contexts/ledger/index.ts"
import { type CategoryId, Days, type RowId } from "../shared-kernel/index.ts"
import { type Dealing, doing, type Fresh, refuse, together } from "./dealing.ts"
import { fold } from "./find.ts"

/*
 * Filing one of a payee's transactions somewhere else says something of the others, and of those to come. It's offered, never done by
 * itself: what was filed before may have been right.
 */

/** What can be done after one was filed, for the rest of its payee. */
export interface Alike {
  readonly payee: string
  readonly category: CategoryId
  /** Where it was. */
  readonly from: CategoryId | undefined
  /** What the bank calls it, as it was before its name was changed along with it. */
  readonly words: string | undefined
  /** The others that are where it was, the latest first. */
  readonly others: ReadonlyArray<RegisterRow>
  /** The one that was filed, by which the ones to come are known. */
  readonly row: RowId
  /** Where the ones to come go: there already, there if asked, or nobody can tell which they are. */
  readonly next: "already" | "ifAsked" | "unknown"
}

/** In one category as a whole: one that's split between several says more than where its payee goes. */
const isPlain = (r: RegisterRow): boolean => !r.isMove && r.parts.every((p) => !p.line && p.category === r.category)
const samePayee = (a: Pick<RegisterRow, "payee">, b: Pick<RegisterRow, "payee">): boolean => fold(a.payee.trim()) === fold(b.payee.trim())
/** Still one of the payee's, and still where the first one was. */
const isOther = (r: RegisterRow, { from, payee }: Pick<Alike, "from" | "payee">): boolean => isPlain(r) && r.category === from && samePayee(r, { payee })

/** Undefined when the change did anything else, such as filing several payees, or when there's nothing left to offer. */
export const alikeAfter = (before: Household, after: Household): Alike | undefined => {
  if (before.ledger.entries === after.ledger.entries) return undefined
  const was = new Map(register(before.ledger).map((r) => [r.row, r])), rows = register(after.ledger), here = new Set(after.ledger.categories.map((c) => c.id))
  const filed = rows.flatMap((now) => {
    const then = was.get(now.row)
    return then && isPlain(now) && isPlain(then) && now.category !== then.category ? [{ now, then }] : []
  })
  const [one] = filed, category = one?.now.category
  if (!one || category === undefined || one.then.payee.trim() === "" || filed.some(({ now, then }) => now.category !== category || !samePayee(then, one.then))) return undefined
  // A merged category took all of its own along, and nobody filed anything.
  const from = one.then.category
  if (from !== undefined && !here.has(from)) return undefined
  const others = rows.filter((r) => isOther(r, { from, payee: one.then.payee })).toReversed().toSorted((a, b) => Days.daysBetween(a.day, b.day)), words = bankWords(before.importing.payeeRules, one.then)
  const ruling = fromNowOn(after.importing.payeeRules, one.now, words, category, "")
  const next = ruling === undefined ? "unknown" : ruling === "already" ? "already" : "ifAsked"
  return others.length === 0 && next !== "ifAsked" ? undefined : { payee: one.then.payee, category, from, words, others, row: one.now.row, next }
}

const nameOf = (h: Household, id: CategoryId): string => h.ledger.categories.find((c) => c.id === id)?.name ?? "that category"

/** "Change the other 5 from Enmax too…" */
export const offerWords = ({ others, payee }: Alike): string =>
  others.length === 0 ? `Always do this for ${payee}…` : others.length === 1 ? `Change the other one from ${payee} too…` : `Change the other ${others.length} from ${payee} too…`

/** Files the ones picked where the first went, and with `always` the ones to come as well. One change, undone as one. */
export const fileAlike = (h: Household, alike: Alike, picked: ReadonlySet<RowId>, always: boolean, { id }: Fresh): Dealing => {
  const { category, payee, row, words } = alike
  if (!h.ledger.categories.some((c) => c.id === category)) return refuse("That category isn't there any more, so nothing was filed.")
  const rows = register(h.ledger), { payeeRules } = h.importing, shown = new Map(alike.others.map((r) => [r.row, r]))
  // An assistant or a sync may have changed some while the list was open. Those stay as they are now.
  const those = rows.filter((r) => picked.has(r.row) && Equal.equals(r, shown.get(r.row))), gone = picked.size - those.length, waiting = those.filter(waits), first = rows.find((r) => r.row === row)
  const ruling = always && first ? fromNowOn(payeeRules, first, words, category, id()) : undefined
  const commands: ReadonlyArray<HouseholdCommand> = [
    ...(waiting.length > 0 ? [{ domain: "ledger", command: { kind: "reviewRows", rows: waiting.map((r) => r.row), choice: { kind: "category", category } } } as const] : []),
    ...those.filter((r) => !waits(r)).map((r) => ({ domain: "ledger", command: { kind: "fileRow", row: r.row, payee: r.payee, memo: r.memo, ...filedAs(r.parts, category) } }) as const),
    ...(ruling === undefined || ruling === "already" ? [] : ruling.map((command) => ({ domain: "importing", command }) as const))
  ]
  if (commands.length === 0) return refuse("They changed in the meantime, so nothing was filed.")
  const name = nameOf(h, category), rules = Result.isSuccess(change(h, together(commands))) && always && ruling !== undefined
  const left = gone > 0 ? ` ${gone} changed in the meantime and ${gone === 1 ? "stays as it is" : "stay as they are"}.` : ""
  return doing(h, together(commands), those.length === 0 ? `${payee} will go to ${name} from now on.${left}`
    : `Filed ${those.length} more from ${payee} as ${name}.${left}${rules ? " The ones to come go there too." : ""}`)
}
