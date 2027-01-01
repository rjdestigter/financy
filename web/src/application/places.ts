import type { AccountId, CategoryId, Day, ScheduledItemId } from "../shared-kernel/index.ts"
import { type Screen, screens } from "./arrangement.ts"
import type { Span } from "./period.ts"
import { type SettingsGroup, settingsGroups } from "./settings-groups.ts"

/*
 * Where someone is in the app, so that Back can go there again. It's kept with the browser's own history, as plain values,
 * which outlives a reload: what comes back from there is read with care.
 */

export type Page = Screen | "settings" | "privacy"

export interface Place {
  readonly page: Page
  /** Whose cash flow. The main account's without, and every account's with "all". */
  readonly account?: AccountId | "all" | undefined
  /** The day in it to go to, rather than today. */
  readonly on?: Day | undefined
  /** What its past is filtered to, or "any" to take off a filter that was left on. */
  readonly category?: CategoryId | "any" | undefined
  /** The stretch of the calendar looked at, or the month of the cash flow. Today without. */
  readonly looking?: { readonly day: Day; readonly span: Span } | undefined
  /** The scheduled items picked. */
  readonly scheduled?: ReadonlyArray<ScheduledItemId> | undefined
  readonly group?: SettingsGroup | undefined
}

/** A place, and how many are behind it. */
export interface Spot {
  readonly at: number
  /** Which household that was opened it's of. */
  readonly of?: number | undefined
  readonly place: Place
}

/** The category that the cash flow was opened for, if it was. */
export const openedFor = ({ category }: Place): CategoryId | undefined => (category === "any" ? undefined : category)

/** What scrolls as one: another day of the calendar is the same page, and another category's cash flow isn't. */
export const pageOf = (place: Place): string => [place.page, place.account ?? place.group, openedFor(place)].filter((x) => x !== undefined).join(" ")

/** Somewhere else, rather than the same place again. */
export const isSamePlace = (a: Place, b: Place): boolean =>
  pageOf(a) === pageOf(b) && a.looking?.day === b.looking?.day && a.looking?.span === b.looking?.span && a.on === b.on && a.category === b.category && (a.scheduled ?? []).join() === (b.scheduled ?? []).join()

const pages: ReadonlyArray<string> = [...screens.map((s) => s.id), "settings", "privacy"], spans: ReadonlyArray<unknown> = ["day", "week", "month"] satisfies ReadonlyArray<Span>
const isRecord = (x: unknown): x is Readonly<Record<string, unknown>> => typeof x === "object" && x !== null

/** What was kept, without anything that isn't a place. An account or item that's gone since is for the screen to pass over. */
export const spotFrom = (kept: unknown): Spot | undefined => {
  if (!isRecord(kept) || !isRecord(kept.place) || !Number.isSafeInteger(kept.at) || (kept.at as number) < 0 || !pages.includes(kept.place.page as string)) return undefined
  const { account, category, group, looking, on, page, scheduled } = kept.place
  return {
    at: kept.at as number, ...(Number.isSafeInteger(kept.of) ? { of: kept.of as number } : {}),
    place: {
      page: page as Page,
      ...(typeof account === "string" ? { account: account as AccountId } : {}),
      ...(typeof category === "string" ? { category: category as CategoryId } : {}),
      ...(Number.isSafeInteger(on) ? { on: on as Day } : {}),
      ...(isRecord(looking) && Number.isSafeInteger(looking.day) && spans.includes(looking.span) ? { looking: { day: looking.day as Day, span: looking.span as Span } } : {}),
      ...(Array.isArray(scheduled) ? { scheduled: scheduled.filter((i): i is ScheduledItemId => typeof i === "string") } : {}),
      ...(settingsGroups.some((g) => g.id === group) ? { group: group as SettingsGroup } : {})
    }
  }
}
