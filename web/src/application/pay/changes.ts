import {
  type AmongOthers, expectedSalary, grossOf, type Job, type JobPay, type Pay, raisesOf, type Takes, takes, totalOf, yearOf
} from "../../contexts/payroll/index.ts"
import { type Cents, type Day, Days, Money, nameKey } from "../../shared-kernel/index.ts"
import { pensionName, percent } from "./figures.ts"

/* What moved a pay's net from the one before. Each part is a difference of lines, so together they are the change to the cent. */

export interface Change {
  readonly label: string
  /** More deposited, or less when it's below zero. */
  readonly amount: Cents
}

const inSalary = (job: Job, startsOn: Day, before: Pay, now: Pay, more: boolean): string | undefined => {
  const then = expectedSalary(job, before.payDate, startsOn), is = expectedSalary(job, now.payDate, startsOn)
  // With a bonus or overtime on either, that would be in the difference too.
  if (grossOf(before) !== then.gross || grossOf(now) !== is.gross) return undefined
  if (is.from === then.from) return more && is.raises > then.raises ? `Your ${percent(job.yearlyRaise ?? 0)} raise` : undefined
  return is.raises === 0 && raisesOf(job).some((r) => r.from === is.from) ? `The ${more ? "raise" : "pay change"} you recorded from ${Days.mediumDate(is.from!)}` : undefined
}

/** What happened to something that stops for the year. */
interface Course {
  readonly starts: boolean
  readonly finishes: boolean
  readonly isDone: boolean
}
/** Stopping is only said when no later pay of the year has any: one that skips it is a pause. */
const courseOf = ({ after, before, it }: AmongOthers, kind: Takes): Course => {
  const did = before !== undefined && takes(before, kind), does = takes(it, kind), isOver = !after.some((p) => takes(p, kind))
  const isNewYear = before !== undefined && yearOf(before) !== yearOf(it)
  return { starts: isNewYear && !did && does, finishes: does && isOver && after.length > 0, isDone: did && !does && isOver }
}

const named = (name: string, { finishes, isDone, starts }: Course): string =>
  isDone ? `${name} done for the year` : finishes ? `${name} finishes this pay` : starts ? `${name} starts again` : name

/** CPP and its second contribution are one line, as the second follows when the first is done. */
const pensionLabel = (among: AmongOthers, name: string): string => {
  const { before, it } = among, first = courseOf(among, "cpp"), second = courseOf(among, "cpp2")
  const was = before && totalOf(before.pay, "cpp"), is = totalOf(it.pay, "cpp"), was2 = before ? totalOf(before.pay, "cpp2") : 0, is2 = totalOf(it.pay, "cpp2")
  if (before && yearOf(before) !== yearOf(it)) return first.starts && was2 === 0 ? `${name} starts again` : name
  if (first.isDone) return is2 === 0 ? `${name} done for the year` : was2 === 0 ? `${name} done; a second, smaller ${name} amount starts` : `${name} done; the second, smaller amount goes on`
  if (first.finishes && is < (was ?? 0)) return `${name} finishes this pay`
  if (was2 === 0 && is2 > 0) return `A second, smaller ${name} amount starts`
  if (second.isDone) return `The second ${name} amount is done`
  return second.finishes && is2 < was2 ? `The second ${name} amount finishes this pay` : name
}

const deductions = (before: Pay, now: Pay): ReadonlyArray<Change> => {
  const lines = [...now.items, ...before.items].filter((i) => i.kind === "deduction"), names = new Map(lines.toReversed().map((i) => [nameKey(i.name), i.name]))
  return [...names].map(([key, name]) => {
    const of = ({ items }: Pay): Cents => Money.sum(items.filter((i) => i.kind === "deduction" && nameKey(i.name) === key).map((i) => i.amount))
    const was = of(before), is = of(now)
    return { label: was === 0 ? `${name} starts` : is === 0 ? `No ${name} this pay` : name, amount: Money.subtract(was, is) }
  })
}

/** Biggest first, and nothing that stayed the same. */
export const changesFrom = (before: JobPay, among: AmongOthers, job: Job, startsOn: Day): ReadonlyArray<Change> => {
  const { it } = among, was = before.pay, is = it.pay, name = pensionName(it.working.employment)
  /** What less of these comes off. */
  const less = (...kinds: Parameters<typeof takes>[1][]): Cents => Money.subtract(totalOf(was, ...kinds), totalOf(is, ...kinds))
  const gross = Money.subtract(grossOf(is), grossOf(was)), more = gross > 0
  const pension = less("cpp", "cpp2"), ei = less("ei"), tax = less("incomeTax"), rrsp = less("rrsp"), courseOfEI = courseOf(among, "ei")
  const bothRestart = courseOfEI.starts && courseOf(among, "cpp").starts && !takes(before, "cpp2")
  return [
    { label: inSalary(job, startsOn, was, is, more) ?? (more ? "More pay" : "Less pay"), amount: gross },
    ...(bothRestart ? [{ label: `${name} and EI start again each January`, amount: Money.add(pension, ei) }]
      : [{ label: pensionLabel(among, name), amount: pension }, { label: named("EI", courseOfEI), amount: ei }]),
    { label: named("QPIP", courseOf(among, "qpip")), amount: less("qpip") },
    { label: rrsp === 0 ? "Income tax" : tax === 0 ? "RRSP" : "Income tax and RRSP", amount: Money.add(tax, rrsp) },
    ...deductions(was, is)
  ].filter((c) => c.amount !== 0).toSorted((a, b) => Math.abs(b.amount) - Math.abs(a.amount))
}

/** What's worth pointing out beside a coming pay in the list. */
export const noteBeside = (before: Pay | undefined, { pay: now, working }: JobPay): string | undefined => {
  if (!before) return undefined
  const name = working ? pensionName(working.employment) : "CPP", year = (p: Pay): number => Days.civil(p.payDate).year
  if (year(now) !== year(before)) return `New year: ${name} and EI start again`
  // Less pay takes less of them too: only one with nothing left of the year's most is done.
  const isAtMost = (kind: "cpp" | "cpp2" | "ei"): boolean => working === undefined || Math.round((working.withholding.left[kind] * 100) - totalOf(now, kind)) <= 0
  // They move by cents with the benefits on each pay, so only a real drop counts.
  const drop = (kind: "cpp" | "cpp2" | "ei"): "gone" | "less" | undefined => {
    const was = totalOf(before, kind), is = totalOf(now, kind)
    return was > 0 && is < Math.floor(was / 2) && isAtMost(kind) ? is === 0 ? "gone" : "less" : undefined
  }
  const said = (what: string, how: "gone" | "less" | undefined): string | undefined => how && (how === "gone" ? `${what} maxed out` : `${what} reaches its maximum`)
  return said("EI", drop("ei")) ?? said(name, drop("cpp")) ?? (totalOf(before, "cpp2") > 0 && totalOf(now, "cpp2") === 0 && isAtMost("cpp2") ? `${name}2 maxed out` : grossOf(now) === grossOf(before) ? undefined : "Pay changes")
}
