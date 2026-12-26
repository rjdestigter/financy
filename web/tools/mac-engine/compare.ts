import { readFileSync, writeFileSync } from "node:fs"
import { Result } from "effect"
import { householdForecast } from "../../src/application/household-forecast.ts"
import { read } from "../../src/infrastructure/household-file/codec.ts"
import { Days } from "../../src/shared-kernel/index.ts"
import { asMacForecast, canonical, fingerprint, type MacForecast, withoutLaterPhases } from "../../tests/support/mac-forecast.ts"

/*
 * Compares this app's forecasts with the Mac engine's for the same households, and with `--keep N` writes the first N
 * that agree as the golden file. See README.md beside this.
 */

interface Job {
  readonly file: string
  readonly today: string
  readonly months: number
  readonly scenario?: "conservative" | "expected" | "optimistic"
}

const json = (path: string) => JSON.parse(readFileSync(path, "utf8"))
const [jobsFile = "", macFile = "", , keep = "0"] = process.argv.slice(2)
const jobs: ReadonlyArray<Job> = json(jobsFile)
const mac: ReadonlyArray<MacForecast> = json(macFile)

const mine = ({ file, months, scenario, today: iso }: Job): MacForecast => {
  const today = Days.fromIso(iso)
  if (today === undefined) throw new Error(`${iso} isn't a day`)
  const household = withoutLaterPhases(Result.getOrThrow(read(readFileSync(file, "utf8"))).household)
  return asMacForecast(householdForecast(household, today, { through: Days.addMonths(today, months), ...(scenario ? { scenario } : {}) }))
}

const differing = jobs.filter((job, i) => {
  const theirs = mac[i]
  return !theirs || fingerprint(mine(job)) !== fingerprint(theirs)
})
console.log(`${jobs.length} forecasts, ${differing.length} differ`)
for (const { file, today } of differing.slice(0, 20)) console.log(`  ${file} on ${today}`)

if (Number(keep) > 0) {
  const line = (x: unknown): string => JSON.stringify(x)
  const agreed = jobs.flatMap((job, i) => (differing.includes(job) ? [] : [{ job, theirs: mac[i]! }])).slice(0, Number(keep))
  const { categories, imports, items, payeeRules, version } = json(agreed[0]!.job.file)
  const plain = categories.map(({ budgetKind: _, monthlyBudget: __, monthPlans: ___, planHistory: ____, planSince: _____, ...c }: Record<string, unknown>) =>
    ({ ...c, monthlyBudget: 0 }))
  const households = agreed.map(({ job, theirs }) => {
    const { accounts, mortgage, rules, settings, transactions } = json(job.file)
    return line({
      today: job.today, months: job.months, scenario: job.scenario, household: { accounts, rules, transactions, mortgage, settings },
      items: canonical(theirs).items.length,
      last: Object.fromEntries(Object.entries(theirs.daily).map(([id, days]) => [id, days.at(-1)])),
      fingerprint: fingerprint(theirs)
    })
  })
  writeFileSync(
    new URL("../../tests/golden/forecast-made-up.json", import.meta.url),
    `{"shared":${line({ version, categories: plain, items, imports, payeeRules })},\n"households":[\n${households.join(",\n")}\n]}\n`
  )
}
