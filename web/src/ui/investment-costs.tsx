import { Button } from "react-aria-components"
import { type CostToType, setCost } from "../application/investments/costs.ts"
import type { CostRow, InvestmentReport } from "../application/investments/report.ts"
import { atLeast, costsAre, costsMean, costsSay, percent, wholeMoney } from "../application/investments/words.ts"
import type { Household } from "../contexts/household/index.ts"
import { mostCost } from "../contexts/investments/index.ts"
import { type Day, Days } from "../shared-kernel/index.ts"
import { send } from "./dealing.tsx"
import { PercentOrNone } from "./in-place.tsx"
import { Missing, Section } from "./investment-parts.tsx"
import type { Session } from "./services.ts"

/* What it costs: the fees Wealthsimple charges, and what the funds take, which someone types. */

const Charged = ({ of: { charged, isAllInOne, untyped } }: { readonly of: CostRow }) =>
  isAllInOne && untyped.length === 0 ? <span className="faint">In the plan's cost</span> : charged === undefined ? <Missing /> : charged === 0 ? "None" : percent(charged, 2)
const Inside = ({ of: { inside, isUnread, made, untyped } }: { readonly of: CostRow }) =>
  isUnread ? <Missing /> : made.length === 0 ? "None" : untyped.length === made.length ? <span className="faint">Not typed yet</span> : <>{atLeast(percent(inside, 2), untyped.length > 0)}</>
/** Nothing known isn't "at least nothing". */
const Known = ({ isAtLeast, says, yearly }: { readonly isAtLeast: boolean; readonly yearly: number; readonly says: string }) => (isAtLeast && yearly === 0 ? <Missing /> : <>{atLeast(says, isAtLeast)}</>)

const Typed = ({ household, of, session, today }: { readonly household: Household; readonly session: Session; readonly today: Day; readonly of: CostToType }) => (
  <div>
    <PercentOrNone
      label={`${of.name}: cost a year (%)`} value={of.typed?.rate} placeholder="Not known" most={mostCost * 100} onSave={(rate) => send(session, setCost(household, of, rate, today))}
      hint={[of.about, ...(of.typed ? [`typed ${Days.mediumDate(of.typed.on)}`] : [])].filter((s) => s !== "").join(" · ")}
    />
  </div>
)

/** The costs someone types. */
export const TypedCosts = ({ household, session, toType, today }: { readonly household: Household; readonly session: Session; readonly today: Day; readonly toType: ReadonlyArray<CostToType> }) => toType.length === 0 ? null : (
  <>
    <h3>What funds cost</h3>
    <p className="hint">{costsAre}</p>
    <div className="fund-costs" role="group" aria-label="Costs you type">{toType.map((t) => <Typed key={`${t.of} ${t.id}`} of={t} household={household} session={session} today={today} />)}</div>
  </>
)

export const CostsSection = ({ costs: { each, isAtLeast, rate, toType, yearly }, onType }: Pick<InvestmentReport, "costs"> & { readonly onType: () => void }) => each.length === 0 ? null : (
  <Section id="costs" title="What it costs" says={costsSay}>
    <div className="wide-table" tabIndex={0} role="region" aria-labelledby="costs">
      <table className="invested">
        <thead><tr><th scope="col">Account</th><th scope="col">Charged to you</th><th scope="col">Inside the funds</th><th scope="col">Together</th><th scope="col">About a year</th></tr></thead>
        <tbody>
          {each.length > 1 && (
            <tr className="total">
              <th scope="row">All of these</th><td /><td />
              <td><Known isAtLeast={isAtLeast} yearly={yearly} says={percent(rate, 2)} /></td><td><Known isAtLeast={isAtLeast} yearly={yearly} says={wholeMoney(yearly)} /></td>
            </tr>
          )}
          {each.map((c) => (
            <tr key={c.account.id}>
              <th scope="row">{c.name}{c.isUnread && <span className="hint">What's in it hasn't come in</span>}{c.without.length > 0 && !(c.without.length === 1 && c.without[0] === c.name) && <span className="hint">Without {c.without.join(", ")}</span>}</th>
              <td className="mute"><Charged of={c} /></td><td className="mute"><Inside of={c} /></td>
              <td><Known isAtLeast={c.isAtLeast} yearly={c.yearly} says={percent(c.rate, 2)} /></td><td><Known isAtLeast={c.isAtLeast} yearly={c.yearly} says={wholeMoney(c.yearly)} /></td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
    <p className="hint">{costsMean}{toType.length > 0 && <> <Button className="link" onPress={onType}>Type the funds' costs</Button></>}</p>
  </Section>
)
