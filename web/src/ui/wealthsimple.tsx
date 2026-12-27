import { Button, Checkbox } from "react-aria-components"
import { bringInFrom, linkable, linkAccount, setThroughPayroll } from "../application/investments/sync.ts"
import { howLongAgo } from "../application/relative-day.ts"
import type { Household } from "../contexts/household/index.ts"
import { type HeldAccount, typeName, type WealthsimpleLink } from "../contexts/investments/index.ts"
import type { AccountId } from "../shared-kernel/index.ts"
import { send } from "./dealing.tsx"
import { Check } from "./icons.tsx"
import { DayInPlace } from "./in-place.tsx"
import { MoneyText } from "./money.tsx"
import { Picker } from "./picker.tsx"
import { Problem } from "./problem.tsx"
import { type Session, useServices } from "./services.ts"
import { useSheet } from "./use-sheet.ts"
import type { AtWealthsimpleNow } from "./use-wealthsimple.ts"
import { SignIn } from "./wealthsimple-sign-in.tsx"

/* The connection to Wealthsimple: who's signed in, and which account here each one there keeps up to date. */

interface Of { readonly household: Household; readonly session: Session; readonly at: AtWealthsimpleNow }

const Connection = ({ at, household, session }: Of) => {
  const { now } = useServices(), [signing, setSigning] = useSheet<true>(session), { door, isOurs, isSyncing, problem, signedIn } = at, link = household.investments.wealthsimple
  const synced = link?.lastSync === undefined ? "Not synced yet." : `Synced ${howLongAgo(link.lastSync, now())}.${link.lastResult === undefined ? "" : ` ${link.lastResult}`}`
  return (
    <div className="connection">
      <div className="who">
        {!door ? <p>Signing in to Wealthsimple takes Financy's desktop app. A browser doesn't let a page like this one read there.</p>
          : !signedIn ? <p>Not connected.</p>
          : isOurs ? <p className="signed-in"><Check />{signedIn.email === undefined ? "Signed in with your passkey" : `Signed in as ${signedIn.email}`}</p>
          : <p>This computer is signed in to Wealthsimple{signedIn.email === undefined ? "" : ` as ${signedIn.email}`}, but not for this household.</p>}
        {(link?.lastSync !== undefined || isOurs) && <p className="hint" role="status">{isSyncing ? "Syncing…" : synced}</p>}
      </div>
      {door && (
        <div className="buttons">
          {!signedIn ? <Button className="button prominent" onPress={() => setSigning(true)}>Sign in to Wealthsimple…</Button>
            : <>
                {isOurs ? <Button className="button" onPress={at.onSync} isDisabled={isSyncing}>Sync now</Button> : <Button className="button" onPress={() => at.onSignedIn(signedIn)} isDisabled={isSyncing}>Use it here</Button>}
                <Button className="button" onPress={at.onSignOut} isDisabled={isSyncing}>Sign out</Button>
              </>}
        </div>
      )}
      {problem !== undefined && <Problem text={problem} />}
      {signing && door && <SignIn door={door} onClose={() => setSigning(undefined)} onSignedIn={at.onSignedIn} />}
    </div>
  )
}

const notLinked = "none"
const Account = ({ a, household, link, session }: Pick<Of, "household" | "session"> & { readonly a: HeldAccount; readonly link: WealthsimpleLink }) => {
  const kept = household.investments.links.find((l) => l.wealthsimple === a.id)?.account
  return (
    <tr>
      <th scope="row">
        {a.name}<span className="hint">{[a.number, typeName(a.type)].filter((t) => t !== undefined && t !== a.name).join(" · ")}</span>
        {a.type.includes("RRSP") && <Checkbox className="checkbox" aria-label={`Through payroll: ${a.name}`} isSelected={link.throughPayroll.includes(a.id)} onChange={(isOn) => void send(session, setThroughPayroll(household, a.id, isOn))}><span className="box" aria-hidden="true" />Through payroll</Checkbox>}
      </th>
      <td>{a.value === undefined ? <span className="faint" role="img" aria-label="Not known">—</span> : <><MoneyText cents={a.value} />{a.currency !== "CAD" && <span className="currency">{a.currency}</span>}</>}</td>
      <td>
        <Picker
          label={`The account that ${a.name} keeps up to date`} hidesLabel value={kept ?? notLinked}
          options={[{ id: notLinked, name: "Not linked" }, ...linkable(household).map(({ id, name }) => ({ id: id as string, name }))]}
          onPick={(id) => void send(session, linkAccount(household, a.id, id === notLinked ? undefined : id as AccountId))}
        />
      </td>
    </tr>
  )
}

const Accounts = ({ household, link, session }: Pick<Of, "household" | "session"> & { readonly link: WealthsimpleLink }) => (
  <>
    <div className="wide-table" tabIndex={0} role="region" aria-labelledby="wealthsimple">
      <table className="invested linked">
        <thead><tr><th scope="col">Wealthsimple account</th><th scope="col">Worth</th><th scope="col">Keeps up to date</th></tr></thead>
        <tbody>{link.accounts.map((a) => <Account key={a.id} a={a} household={household} link={link} session={session} />)}</tbody>
      </table>
    </div>
    <p className="hint">
      A linked account takes Wealthsimple's value as its balance, and its deposits, withdrawals, interest and dividends come in as transactions. Buying and selling inside it isn't brought in. RRSP deposits and
      taxable interest and dividends in all these accounts go to the tax estimate on Pay. Through payroll is for an RRSP whose deposits come off your pay, as those are in the tax estimate already.
    </p>
    {link.importFrom !== undefined && (
      <div className="bring-in">
        <DayInPlace label="Bring in activity from" value={link.importFrom} onSave={(day) => send(session, bringInFrom(household, day))} />
        <p className="hint">Takes effect on the next sync; nothing is brought in twice.</p>
      </div>
    )}
  </>
)

export const WealthsimpleSection = ({ at, household, session }: Of) => {
  const link = household.investments.wealthsimple
  return (
    <section aria-labelledby="wealthsimple">
      <div className="section-title"><div><h2 id="wealthsimple">Wealthsimple</h2><p className="subtitle">Sign in, and Financy keeps your Wealthsimple accounts up to date for you. It only reads: it can't trade or move money.</p></div></div>
      <Connection at={at} household={household} session={session} />
      {link && link.accounts.length > 0 && <Accounts household={household} link={link} session={session} />}
    </section>
  )
}
