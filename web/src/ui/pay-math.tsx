import { useMemo } from "react"
import { boxOf, type Box, mathGroups, mathNotes, storysCarriedWords, taxMath, type TaxMath } from "../application/pay/math-words.ts"
import { money } from "../application/pay/figures.ts"
import type { PayStory } from "../application/pay/story.ts"
import type { WorkedLine } from "../application/pay/worksheet.ts"
import type { Household } from "../contexts/household/index.ts"
import { deductionsOf, grossOf } from "../contexts/payroll/index.ts"
import { MoneyText } from "./money.tsx"
import { shareColours } from "./pay-shares.ts"

/* A pay as a worksheet: each line as its sum, income tax step by step, and what's deposited as the rest. */

const TaxWorking = ({ math: { says, steps, taxable, taxes } }: { readonly math: TaxMath }) => (
  <div className="math-box">
    <table>
      <tbody>
        {steps.map((s) => <tr key={s.label}><th scope="row">{s.label}</th><td>{s.amount}</td><td /><td /></tr>)}
        <tr className="result"><th scope="row">Taxable this pay</th><td>{taxable.aPay}</td><td>× {taxable.times}</td><td>= {taxable.aYear}</td></tr>
        {taxes.map((t) => <tr key={t.label}><th scope="row">{t.label}</th><td>{t.aYear}</td><td>÷ {taxable.times.split(" ")[0]}</td><td>= {t.aPay}</td></tr>)}
      </tbody>
    </table>
    <p className="hint">{says}</p>
  </div>
)

const shades = [1, 0.6, undefined, 0.3]
const ContributionBox = ({ box: { about, bar, inexact, instead, rows, year } }: { readonly box: Box }) => (
  <div className="math-box">
    {instead !== undefined && <p>{instead}</p>}
    {rows.length > 0 && <table><tbody>{rows.map((r) => <tr key={r.label} className={r.isResult ? "result" : ""}><th scope="row">{r.label}</th><td>{r.figure}</td></tr>)}</tbody></table>}
    {inexact !== undefined && <p>{inexact}</p>}
    <div className="years-bar" aria-hidden="true">{bar.map((share, i) => <span key={i} style={{ width: `${share * 100}%`, background: shades[i] === undefined ? "var(--mute)" : shareColours.contributions, opacity: shades[i] ?? 1 }} />)}</div>
    <p className="hint">{year}</p>
    <p className="hint">{about}</p>
  </div>
)

const Line = ({ box, line: { amount, kind, name, note, sum }, tax }: { readonly line: WorkedLine; readonly box: Box | undefined; readonly tax: TaxMath }) => (
  <>
    <tr>
      <th scope="row">{name} {note !== "" && <span className="hint">{note}</span>}</th>
      <td>{!box && sum && (sum.less === undefined ? money(sum.of) : `(${money(sum.of)} − ${money(sum.less)})`)}</td>
      <td>{!box && sum && `× ${sum.rate}`}</td>
      <td>= <MoneyText cents={amount} quiet={kind === "benefit" || amount === 0} /></td>
    </tr>
    {(box || kind === "incomeTax") && <tr><td colSpan={4} className="boxed">{box ? <ContributionBox box={box} /> : <TaxWorking math={tax} />}</td></tr>}
  </>
)

export const PayMath = ({ household, story }: { readonly household: Household; readonly story: PayStory }) => {
  const groups = useMemo(() => mathGroups(story).map((g) => ({ ...g, lines: g.lines.map((line) => ({ line, box: boxOf(story, line.kind) })) })), [story]), tax = useMemo(() => taxMath(story), [story])
  const { pay } = story.it, isLate = storysCarriedWords(story)
  return (
    <div className="pay-math">
      <table>
        {groups.map((g) => (
          <tbody key={g.name}>
            <tr className="group-name"><th colSpan={4} scope="colgroup">{g.name}</th></tr>
            {g.lines.map(({ box, line }, i) => <Line key={`${line.name} ${i}`} line={line} box={box} tax={tax} />)}
          </tbody>
        ))}
        <tbody><tr className="net"><th scope="row">Net <span className="hint">what's deposited</span></th><td>{money(grossOf(pay))}</td><td>− {money(deductionsOf(pay))}</td><td>= <MoneyText cents={pay.net} /></td></tr></tbody>
      </table>
      {mathNotes(household, story).map((n) => <p key={n} className="hint">{n}</p>)}
      {isLate !== undefined && <p className="hint warn">{isLate}</p>}
    </div>
  )
}
