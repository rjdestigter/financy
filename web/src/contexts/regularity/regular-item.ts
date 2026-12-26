import { type AccountId, type CategoryId, type Cents, Money, type RowId } from "../../shared-kernel/index.ts"
import { type Flow, type Schedule, timesAYear } from "../scheduling/index.ts"

/** Something that repeats in what's recorded and isn't scheduled yet: rent, pay, a subscription, a bill. */
export interface RegularItem {
  /** The account, the direction and the payee, so it's the same each time it's found. */
  readonly key: string
  readonly name: string
  /** Money that shows up in another of the household's accounts is a transfer, from the side it leaves. */
  readonly flow: Flow
  /** Each time. When it varies, the middle of the recent ones. */
  readonly amount: Cents
  /** It isn't the same each time, as with a utility's bill or pay by the hour. */
  readonly varies: boolean
  readonly schedule: Schedule
  /** What all of its rows have in their words, which finds the next one. */
  readonly matchText: ReadonlyArray<string>
  /** What most of its rows are filed under. */
  readonly category: CategoryId | undefined
  /** The rows it was found in, the oldest first. */
  readonly rows: ReadonlyArray<RowId>
}

/** Twice, a year or a month apart, may be chance. */
export const isSure = ({ rows }: Pick<RegularItem, "rows">): boolean => rows.length >= 3

/** What it comes to in a year. */
export const yearly = ({ amount, schedule }: Pick<RegularItem, "amount" | "schedule">): Cents => Money.rounded(amount * (timesAYear(schedule) ?? 1))

/** Everyday spending rather than a bill: something different every week or two, like a shop. A bill that varies comes less often. */
export const isEverydaySpending = ({ flow, schedule: { recurrence }, varies }: Pick<RegularItem, "flow" | "schedule" | "varies">): boolean =>
  varies && flow.kind === "expense" && recurrence.kind === "weekly" && recurrence.weeks <= 2

export const accountOf = ({ flow }: Pick<RegularItem, "flow">): AccountId => (flow.kind === "transfer" ? flow.from : flow.account)
