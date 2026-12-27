import type { Province } from "../../calendar/index.ts"
import { type Day, Days } from "../../../shared-kernel/index.ts"
import { tables2026 } from "./2026.ts"
import { tables2027 } from "./2027.ts"
import type { Contributions, ProvincialTax, TaxingProvince, YearTables } from "./year-tables.ts"

export type { BasicAmount, Bracket, Contributions, ProvincialTax, Reduction, SeniorAmounts, TaxingProvince, YearTables } from "./year-tables.ts"

/** The figures one household or job goes by. */
export interface PayTables extends Pick<YearTables, "federal" | "ceiling" | "secondCeiling" | "exemption" | "seniors"> {
  /** Whose provincial tax it is: Alberta's stands in for Quebec's, which isn't built. */
  readonly taxedBy: TaxingProvince
  readonly provincial: ProvincialTax
  readonly contributions: Contributions
  /** The year's own aren't published yet, so the last year's that are stand in. */
  readonly isCarriedForward: boolean
}

/** Every year with tables, oldest first. */
export const published: ReadonlyArray<YearTables> = [tables2026, tables2027]
const newest = published.at(-1)!

const forYear = (year: number): YearTables => published.find((t) => year <= t.year) ?? newest

const taxedBy = (province: Province): TaxingProvince => province === "QC" ? "AB" : province

const tablesFrom = (t: YearTables, year: number, province: Province, contributionsOf: Province, provincial: ProvincialTax): PayTables => ({
  federal: t.federal, ceiling: t.ceiling, secondCeiling: t.secondCeiling, exemption: t.exemption, seniors: t.seniors,
  taxedBy: taxedBy(province),
  provincial,
  contributions: contributionsOf === "QC" ? t.quebec : t.canada,
  isCarriedForward: year > newest.year
})

/** The figures for the tax on a whole year. `contributionsOf` is where the jobs are, when that's another province. */
export const yearTables = (year: number, province: Province, contributionsOf: Province = province): PayTables => {
  const t = forYear(year)
  return tablesFrom(t, year, province, contributionsOf, t.provinces[taxedBy(province)])
}

/** The figures an employer withholds with on a pay day: the year's, with any that hold for only part of it. */
export const withholdingTables = (payDate: Day, province: Province): PayTables => {
  const { year } = Days.civil(payDate), t = forYear(year), by = taxedBy(province)
  const partOfYear = year > newest.year ? undefined : t.withheld.findLast((w) => w.from <= payDate)?.provinces[by]
  return tablesFrom(t, year, province, province, partOfYear ?? t.provinces[by])
}
