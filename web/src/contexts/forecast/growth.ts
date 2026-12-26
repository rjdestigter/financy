import type { CategoryId, Cents, Day } from "../../shared-kernel/index.ts"
import { Days } from "../../shared-kernel/index.ts"
import { type Account, rateFor, type RateScenario } from "../ledger/index.ts"
import type { ForecastItem } from "./item.ts"

/** Its balance is what it's worth, so growth so far this month is already in it. */
const isValued = (a: Account): boolean => a.kind === "investment" || a.kind === "asset"

const yearlyRate = (a: Account, scenario: RateScenario): number => {
  const rate = rateFor(a, scenario) ?? 0
  if (a.kind === "asset") return Math.max(rate, -0.99)
  return a.kind === "savings" || a.kind === "investment" ? Math.max(rate, 0) : 0
}

/** An investment's rate is what a whole year gives; a bank's is divided over the days. */
export const dailyGrowth = (a: Account, scenario: RateScenario): number => {
  const yearly = yearlyRate(a, scenario)
  return isValued(a) ? Math.pow(1 + yearly, 1 / 365) - 1 : yearly / 365
}

/** Interest already built up this month when the forecast starts, at today's balance, in cents with decimals. */
export const growthSoFar = (a: Account, daily: number, balance: Cents, today: Day): number =>
  isValued(a) ? 0 : daily * Math.max(balance, 0) * (Days.civil(today).day - 1)

const percent = new Intl.NumberFormat("en-CA", { maximumFractionDigits: 3, useGrouping: false })
const scenarioName = { conservative: "Conservative estimate", expected: "Estimate", optimistic: "Optimistic estimate" }

/** A month's interest or growth, paid on its last day. */
export const growthItem = (
  a: Account, day: Day, amount: Cents, scenario: RateScenario, category: CategoryId | undefined
): ForecastItem => ({
  id: `interest|${a.id}|${Days.toIso(day)}`,
  day,
  nominal: day,
  name: a.kind === "asset" ? "Change in value" : a.kind === "investment" ? "Expected growth" : "Interest",
  detail: `${isValued(a) ? scenarioName[scenario] : scenarioName.expected} at ${percent.format((rateFor(a, scenario) ?? 0) * 100)}% a year`,
  account: a.id,
  amount,
  category,
  source: { kind: "growth", account: a.id },
  isEstimate: true,
  isTransfer: false,
  isLate: false
})
