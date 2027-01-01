import { Button } from "react-aria-components"
import type { InvestmentReport } from "../application/investments/report.ts"
import { setSplit, type SplitToType } from "../application/investments/splits.ts"
import { atLeast, madeOfMeans, madeOfSays, percent, splitsAre, splitWords, wholeMoney } from "../application/investments/words.ts"
import type { Household } from "../contexts/household/index.ts"
import { isAtLeastMadeOf, type MadeOf, sharesOf } from "../contexts/investments/index.ts"
import { type Cents, type Day, Days } from "../shared-kernel/index.ts"
import { send } from "./dealing.tsx"
import { readNumber } from "./field-number.ts"
import { TextInPlace } from "./in-place.tsx"
import { Missing, Section } from "./investment-parts.tsx"
import type { Session } from "./services.ts"

/* Stocks and bonds: what the investments are made of, looking inside the funds. */

const parts = [["stocks", "Stocks", "var(--play-1)"], ["bonds", "Bonds", "var(--play-3)"], ["other", "Cash and other", "var(--play-0)"], ["unknown", "Not known", "var(--line)"]] as const

const Row = ({ className = "", hints, made, name, worth }: { readonly name: string; readonly hints: ReadonlyArray<string>; readonly worth: Cents; readonly made: MadeOf; readonly className?: string }) => {
  const shares = sharesOf(made), isAtLeast = isAtLeastMadeOf(made)
  // Nothing found yet isn't "at least nothing".
  const say = (share: number | undefined) => (share === undefined || (isAtLeast && share < 0.0005) ? <Missing /> : atLeast(percent(share, 0), isAtLeast))
  return (
    <tr className={className}>
      <th scope="row">{name}{hints.map((hint) => <span key={hint} className="hint">{hint}</span>)}</th>
      <td>{wholeMoney(worth)}</td>
      <td className="made-of"><div className="mix-bar" aria-hidden="true">{parts.filter(([id]) => made[id] > 0).map(([id, , colour]) => <span key={id} style={{ flexGrow: made[id], background: colour }} />)}</div></td>
      <td>{say(shares?.stocks)}</td><td>{say(shares?.bonds)}</td><td className="mute">{say(shares?.other)}</td>
    </tr>
  )
}

const howToType = "Type stocks and bonds as two percentages, such as 60/40."
/** "60/40", or "60/37" when the rest is in neither. */
const readSplit = (typed: string): { readonly stocks: number; readonly bonds: number } | undefined => {
  const [stocks, bonds, ...more] = typed.split("/").map((t) => readNumber(t, { thousands: false }))
  return stocks === undefined || bonds === undefined || more.length > 0 ? undefined : { stocks: stocks / 100, bonds: bonds / 100 }
}

const Typed = ({ household, of, session, today }: { readonly household: Household; readonly session: Session; readonly today: Day; readonly of: SplitToType }) => (
  <div>
    <TextInPlace
      label={`${of.name}: stocks/bonds (%)`} className="input amount" value={of.typed ? splitWords(of.typed) : ""} placeholder={of.aim ? splitWords(of.aim) : "Not known"}
      hint={[of.about, ...(of.typed ? [`typed ${Days.mediumDate(of.typed.on)}`] : of.aim ? [`aims for ${splitWords(of.aim)}, which counts until you type`] : [])].filter((s) => s !== "").join(" · ")}
      onSave={(typed) => { const split = readSplit(typed); return typed.trim() !== "" && !split ? howToType : send(session, setSplit(household, of, split, today)) }}
    />
  </div>
)

/** The splits someone types. */
export const TypedSplits = ({ household, session, toType, today }: { readonly household: Household; readonly session: Session; readonly today: Day; readonly toType: ReadonlyArray<SplitToType> }) => toType.length === 0 ? null : (
  <>
    <h3>Stocks and bonds in each</h3>
    <p className="hint">{splitsAre}</p>
    <div className="fund-costs" role="group" aria-label="Stocks and bonds you type">{toType.map((t) => <Typed key={`${t.of} ${t.id}`} of={t} household={household} session={session} today={today} />)}</div>
  </>
)

export const MadeOfSection = ({ madeOf: { each, made, toType, worth }, onType }: Pick<InvestmentReport, "madeOf"> & { readonly onType: () => void }) => each.length === 0 ? null : (
  <Section id="made-of" title="Stocks and bonds" says={madeOfSays}>
    <ul className="legend">{parts.filter(([id]) => id !== "unknown" || made.unknown > 0).map(([id, name, colour]) => <li key={id}><i className="swatch" style={{ background: colour }} />{name}</li>)}</ul>
    <div className="wide-table" tabIndex={0} role="region" aria-labelledby="made-of">
      <table className="invested">
        <thead><tr><th scope="col">Account</th><th scope="col">Worth</th><td /><th scope="col">Stocks</th><th scope="col">Bonds</th><th scope="col">Cash and other</th></tr></thead>
        <tbody>
          {each.length > 1 && <Row className="total" name="All of these" hints={[]} worth={worth} made={made} />}
          {each.map((a) => (
            <Row
              key={a.account.id} name={a.name} worth={a.worth} made={a.made}
              hints={[...(a.isUnread ? ["What's in it now hasn't come in"] : []), ...(a.without.length > 0 && !(a.without.length === 1 && a.without[0] === a.name) ? [`Without ${a.without.join(", ")}`] : [])]}
            />
          ))}
        </tbody>
      </table>
    </div>
    <p className="hint">{madeOfMeans}{toType.length > 0 && <> <Button className="link" onPress={onType}>Type what the others hold</Button></>}</p>
  </Section>
)
