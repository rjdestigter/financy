import { Result } from "effect"
import type { Household, HouseholdCommand } from "../../../contexts/household/index.ts"
import { change } from "../../../contexts/household/index.ts"
import { switchNames } from "../../../contexts/assistance/index.ts"
import { register } from "../../../contexts/ledger/index.ts"
import { isSure, type RegularItem } from "../../../contexts/regularity/index.ts"
import { recurrenceLabel } from "../../../contexts/scheduling/index.ts"
import { type Day, Days, nameKey } from "../../../shared-kernel/index.ts"
import { NotDealt, refuse, together } from "../../dealing.ts"
import { regularItems, scheduleRegular, stillFound } from "../../regular-items.ts"
import { flag, type Given, phrases } from "../arguments.ts"
import { hashOf } from "../relay.ts"
import { type Answering, type Asked, did, dollars, mayRead, nothing, shows, tool, whereSwitches } from "../tool.ts"
import { accountName, counted, iso } from "../words.ts"

/* What repeats in the statements, for an assistant that helps someone set up: finding it, and scheduling what they keep. */

const kindWords = { income: "income", expense: "bill or payment", transfer: "transfer" } as const satisfies Readonly<Record<RegularItem["flow"]["kind"], string>>
const accountsOf = ({ flow }: RegularItem) => (flow.kind === "transfer" ? { account: flow.from, to: flow.to } : { account: flow.account, to: undefined })

/**
 * What it's named by. It's worked out from the oldest row it was found in, so nothing about the payee, the account or the amount can be read from
 * it, and it stays with those rows: when one of two alike is scheduled, the other keeps its own.
 */
const idOf = ({ key, rows }: RegularItem): string => `r-${hashOf(rows[0] ?? key)}`

const lastSeen = (h: Household, { rows }: RegularItem): Day | undefined => {
  const its = new Set(rows), days = register(h.ledger).filter((r) => its.has(r.row)).map((r) => r.day)
  return days.length === 0 ? undefined : days.reduce(Days.latest)
}

const found = (asked: Asked) => {
  const { household: h } = asked, all = regularItems(h), reads = mayRead(asked)
  return shows({
    found: all.map((item) => {
      const { account, to } = accountsOf(item), last = lastSeen(h, item)
      return {
        id: idOf(item), name: item.name, kind: kindWords[item.flow.kind], account: accountName(h, account), toAccount: to && accountName(h, to), howOften: recurrenceLabel(item.schedule.recurrence),
        timesSeen: item.rows.length, lastSeen: last === undefined ? undefined : iso(last), sure: isSure(item), amountVaries: item.varies, amount: reads ? dollars(item.amount) : undefined
      }
    }),
    notes: all.length === 0 ? [h.ledger.entries.length === 0
      ? "There are no transactions yet. Regular items are found in bank statements: the person drops them on the app, or you add one you've read with add_statement."
      : "Nothing more repeats in the transactions that isn't scheduled already. A few months of statements are needed to see a monthly item, and more than a year for a yearly one."]
      : [
        "Show the person this list and ask which to keep; schedule_regular_items adds the ones they say. `sure` is seen three times or more. One that isn't sure was seen twice, and may be chance: ask before keeping it.",
        reads ? "Amounts are in dollars, positive. When `amountVaries`, it's an estimate from the recent ones."
          : `Amounts are left out: reading is turned off ("${switchNames.reading}", ${whereSwitches(h)}). The app works them out itself when an item is scheduled, and the person sees them on its Scheduled screen.`,
        ...(h.preferences.setupPending ? ["The first-run setup is on screen in the app, and its “What repeats” step does this too. Either way works; what's scheduled here is kept when the person presses Open Financy."] : [])
      ]
  })
}

const takes = {
  items: phrases("The `id` of each item to schedule, as find_regular_items gave it. A name works too when only one found item has it."),
  everySureOne: flag("Schedule every item seen three times or more, as well as any in `items`. For when the person says to keep them all.")
}

/** The found ones that were named, in the order they're found, and the names that none of them has. */
const picked = (all: ReadonlyArray<RegularItem>, wanted: ReadonlyArray<string>, everySure: boolean) => {
  const by = wanted.map((want) => {
    const its = all.find((i) => idOf(i) === want), called = all.filter((i) => nameKey(i.name) === nameKey(want))
    return { want, fits: its ? [its] : called }
  })
  const some = new Set(by.flatMap((b) => (b.fits.length === 1 ? b.fits : []))), those = (is: (n: number) => boolean) => by.filter((b) => is(b.fits.length)).map((b) => b.want)
  return { items: all.filter((i) => some.has(i) || (everySure && isSure(i))), unclear: those((n) => n > 1), missing: those((n) => n === 0) }
}

const inWords = (h: Household, item: RegularItem): string => {
  const { account, to } = accountsOf(item)
  return `${item.name} (${kindWords[item.flow.kind]}, ${recurrenceLabel(item.schedule.recurrence).toLowerCase()}, ${accountName(h, account)}${to ? ` to ${accountName(h, to)}` : ""})${
    item.varies ? ", its amount an estimate because it varies" : ""}${isSure(item) ? "" : ", seen only twice"}`
}

interface Scheduled {
  readonly h: Household
  readonly commands: ReadonlyArray<HouseholdCommand>
  readonly items: ReadonlyArray<RegularItem>
  /** What was picked, and has its transactions in one that was scheduled before it. */
  readonly covered: ReadonlyArray<RegularItem>
}
const schedule = ({ everySureOne = false, items: wanted = [] }: Given<typeof takes>, { fresh, household: h }: Asked): Answering => {
  if (wanted.length === 0 && !everySureOne) return refuse("Say which to schedule: the ids (or names) from find_regular_items in `items`, or `everySureOne: true` when the person wants all the ones seen three times or more.")
  const all = regularItems(h)
  if (all.length === 0) return refuse("Nothing repeats in the transactions that isn't scheduled already.")
  const { items, missing, unclear } = picked(all, wanted, everySureOne)
  if (unclear.length > 0) return refuse(`More than one item found is called ${unclear.join(", ")}. Give its id from find_regular_items instead.`)
  if (items.length === 0) {
    return refuse(missing.length === 0 ? "None of what was found has been seen three times yet, so none is sure. Name the ones the person wants in `items`."
      : `Not among what find_regular_items finds now: ${missing.join(", ")}. It may be scheduled already; call find_regular_items again.`)
  }
  // Each is found again in what the one before left, since scheduling one can tie up rows of another. All of them, or none.
  const each = items.reduce<Result.Result<Scheduled, NotDealt>>((so, item) => Result.flatMap(so, ({ commands, covered, h, items }) => {
    const now = stillFound(h, item)
    if (!now) return Result.succeed<Scheduled>({ h, commands, items, covered: [...covered, item] })
    const { command } = scheduleRegular(h, now, fresh)
    return Result.mapBoth(change(h, command), {
      onFailure: ({ message }) => new NotDealt({ message: `${item.name} can't be scheduled, so nothing was: ${message}` }), onSuccess: (h): Scheduled => ({ h, commands: [...commands, command], items: [...items, now], covered })
    })
  }), Result.succeed({ h, commands: [], items: [], covered: [] }))
  return Result.flatMap(each, (done) => told(h, done, missing))
}

const told = (h: Household, done: Scheduled, missing: ReadonlyArray<string>): Answering => {
  const { covered, items } = done, n = items.length, before = new Set(h.scheduling.items.map((i) => i.id)), made = new Set(done.h.scheduling.items.map((i) => i.id).filter((id) => !before.has(id)))
  const tied = register(done.h.ledger).filter((r) => r.posting.settles && made.has(r.posting.settles.item)).length, left = regularItems(done.h).length
  const text = [
    `Scheduled ${counted(n, "regular item")}: ${items.map((i) => inWords(h, i)).join("; ")}. ${counted(tied, "transaction is", "transactions are")} tied to ${n === 1 ? "it" : "them"}, so ${tied === 1 ? "it isn't" : "they aren't"} expected again.`,
    "The person can change or remove any of them on the app's Scheduled screen.",
    ...(covered.length > 0 ? [`Not scheduled, because one of those has its transactions already: ${covered.map((i) => i.name).join(", ")}.`] : []),
    ...(missing.length > 0 ? [`Not among what was found, so not scheduled: ${missing.join(", ")}. It may be scheduled already; find_regular_items says what's left.`] : []),
    ...(left > 0 ? [`${counted(left, "more found item isn't", "more found items aren't")} scheduled.`] : []),
    ...(h.preferences.setupPending ? ["The first-run setup is still on screen in the app. The person finishes it there with Open Financy; what was scheduled here is kept."] : [])
  ].join("\n")
  return did(together(done.commands), text, `scheduled ${counted(n, "regular item")} found in your statements${n <= 3 ? `: ${items.map((i) => i.name).join(", ")}` : ""}.`)
}

export const findingWhatRepeats = {
  find_regular_items: tool("What repeats in the person's bank and card transactions and isn't scheduled yet: pay, rent, subscriptions, bills, regular transfers. For each: a name, whether it's income, a bill or payment, or a transfer, the account, how often, how many times it was seen and when last, and whether that's enough to be sure. Use it after statements are in (dropped on the app, or added with add_statement) when helping someone set up, then show them the list and ask which to keep. Changes nothing. Amounts are included only when the person has turned on \"Let assistants see balances, transactions and the budget\" in the app's Settings.", nothing, (_, asked) => found(asked))
}
export const schedulingWhatRepeats = {
  schedule_regular_items: tool("Makes found items into scheduled items in the app's forecast: the ones the person said to keep, from find_regular_items. Each is tied to the transactions it was found in, so those aren't expected again, and takes its amount and dates from them. Scheduling the same item twice isn't possible: once scheduled it's no longer found. The person can undo it from the app's banner, and change or remove any item on the Scheduled screen. Ask the person before scheduling one that isn't `sure`.", takes, schedule)
}
