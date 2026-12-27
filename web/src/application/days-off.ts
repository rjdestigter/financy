import { type CalendarKind, type Holiday, holidaysOf, nameInASentence, type Province } from "../contexts/calendar/index.ts"
import { type DaysOffCommand, type Household, itemsAfterDaysOff } from "../contexts/household/index.ts"
import { type Day, Days } from "../shared-kernel/index.ts"
import { type Dealing, doing } from "./dealing.ts"
import { carriedWords } from "./scheduled.ts"

/* Where the household lives, and the days off there. Bills move for the banks' holidays, and pay for payroll's. */

/** Says what kept up with it: December's pay, received on its last business day, still counts when that's another day now. */
const changing = (h: Household, command: DaysOffCommand, says: string): Dealing => {
  const carried = itemsAfterDaysOff(h, command).flatMap(({ carried, item }) => carried.map(carriedWords(item, item.name)))
  return doing(h, { domain: "daysOff", command }, [says, ...carried].join(" "))
}

export const liveIn = (h: Household, province: Province, today: Day): Dealing =>
  changing(h, { kind: "setProvince", province, today }, `Holidays and pay dates follow ${nameInASentence(province)}.`)

export const takeHoliday = (h: Household, { id, name }: Pick<Holiday, "id" | "name">, who: CalendarKind, isOff: boolean, today: Day): Dealing =>
  changing(h, { kind: "setHoliday", holiday: id, who, isOff, today }, who === "bank"
    ? `Banks are ${isOff ? "closed" : "open"} on ${name}.` : isOff ? `No pay comes in on ${name}.` : `Pay comes in on ${name}.`)

export interface HolidayRow extends Holiday {
  /** The day taken off for it, where that's another one. */
  readonly instead: string | undefined
}
/** Last year to three years on. */
export const yearsOfHolidays = (today: Day): ReadonlyArray<number> => [-1, 0, 1, 2, 3].map((by) => Days.civil(today).year + by)
export const holidayRows = (h: Household, year: number): ReadonlyArray<HolidayRow> => holidaysOf(year, h.daysOff).map((x) => ({
  ...x, instead: x.observed === x.date ? undefined : `${x.payrollDay === undefined ? "Banks only: " : "Observed "}${Days.shortDate(x.observed)}`
}))
