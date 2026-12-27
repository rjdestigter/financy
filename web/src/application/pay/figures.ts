import type { Province } from "../../contexts/calendar/index.ts"
import { toCents } from "../../contexts/payroll/index.ts"
import { type Cents, Days, type Day, Money } from "../../shared-kernel/index.ts"

/* Figures of a pay as they're read. Those that are worked out are in dollars, not rounded. */

export const money = Money.formatMoney
export const wholeMoney = (c: Cents): string => money(c, { decimals: false })
export const dollars = (d: number): string => money(toCents(d))
export const wholeDollars = (d: number): string => wholeMoney(toCents(d))
/** "$96,000" for what's near it. */
export const aboutDollars = (d: number): string => wholeDollars(Math.round(d / 100) * 100)
/** "2.5%", with no more places than it needs. */
export const percent = (rate: number, places = 2): string => `${Number((rate * 100).toFixed(places))}%`
/** "30.5¢": the tax on a dollar. */
export const inCents = (rate: number): string => `${Number((rate * 100).toFixed(1))}¢`

/** What the public pension is called where the job is. Its second contribution has a 2 after it. */
export const pensionName = (employment: Province): "QPP" | "CPP" => (employment === "QC" ? "QPP" : "CPP")

export const listed = (all: ReadonlyArray<string>): string =>
  all.length < 3 ? all.join(" and ") : `${all.slice(0, -1).join(", ")} and ${all.at(-1)}`
export const fullMonth = (month: number): string => Days.monthName(Days.day(2000, month, 1))
export const ofDay = (d: Day): string => `${Days.monthDay(d)} pay`
