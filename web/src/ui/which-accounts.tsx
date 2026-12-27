import { useState } from "react"
import { Button, Input, Label, TextField } from "react-aria-components"
import { calledInFile, couldBe, type NewAccount, proposedAccount, type Waiting } from "../application/import-file.ts"
import type { Household } from "../contexts/household/index.ts"
import { kindName } from "../contexts/importing/index.ts"
import type { AccountKind } from "../contexts/ledger/index.ts"
import { type AccountId, Days, Money } from "../shared-kernel/index.ts"
import { count, range } from "./import-words.ts"
import { Picker } from "./picker.tsx"
import { Problem } from "./problem.tsx"
import type { ImportingHere } from "./use-importing.tsx"

/* Files for an account that isn't here, until the person says whose they are. */

const names = new Intl.ListFormat("en", { type: "conjunction", style: "long" })
const someKinds: ReadonlyArray<AccountKind> = ["chequing", "savings", "creditCard", "loan", "mortgage", "investment"]
const kinds = someKinds.map((id) => ({ id, name: kindName[id] }))

const Whose = ({ household, onLeave, onSay, waiting }: { readonly household: Household; readonly waiting: Waiting; readonly onLeave: () => void; readonly onSay: (to: AccountId | NewAccount) => string | undefined }) => {
  const { files, unknown } = waiting, options = couldBe(household, unknown)
  const [to, setTo] = useState<AccountId | "new">(() => options.find((a) => a.id === unknown.mayBe)?.id ?? "new")
  const [made, setMade] = useState(() => proposedAccount(unknown))
  const [refused, setRefused] = useState<string>()
  const picked = options.find((a) => a.id === to), key = household.importing.links.find((l) => l.account === to)?.importKey
  const called = calledInFile(unknown), title = called.charAt(0).toUpperCase() + called.slice(1)
  const name = made.name.trim()
  return (
    <li><div className="whose" role="group" aria-label={title}>
      <h3>{title}</h3>
      <p className="subtitle">
        {unknown.transactions > 0 ? `${count(unknown.transactions, "transaction")}, ${range(unknown.from, unknown.to)}` : "No transactions"}
        {unknown.balance && `, with a balance of ${Money.formatMoney(unknown.balance.amount)} on ${Days.mediumDate(unknown.balance.day)}`}. From {names.format(files.map((f) => f.name))}.
      </p>
      <div className="fields">
        <Picker label="Account" options={[{ id: "new", name: "A new account" }, ...options.map((a) => ({ id: a.id, name: a.name }))]} value={to} onPick={(id) => setTo(id as AccountId | "new")} />
        {!picked && (
          <>
            <Picker label="Kind" options={kinds} value={made.kind} onPick={(kind) => setMade({ ...made, kind })} />
            <TextField value={made.name} onChange={(typed) => setMade({ ...made, name: typed })}><Label>Name</Label><Input className="input" /></TextField>
          </>
        )}
      </div>
      {picked && key && unknown.importKey && key !== unknown.importKey && (
        <p className="hint">{picked.name}'s files are known by “{key}” now. From here on it's “{unknown.importKey}”.</p>
      )}
      {refused && <Problem text={refused} />}
      <div className="buttons">
        <Button className="button" onPress={onLeave}>Not now</Button>
        <Button className="button prominent" isDisabled={!picked && name === ""} onPress={() => setRefused(onSay(picked ? picked.id : { ...made, name }))}>Import</Button>
      </div>
    </div></li>
  )
}

export const WhichAccounts = ({ household, importing: { onLeave, onSay, waiting }, onGone }: {
  readonly household: Household; readonly importing: ImportingHere
  /** One was answered, and went. */
  readonly onGone: () => void
}) => waiting.length > 0 && (
  <section aria-labelledby="whose">
    <h2 id="whose">Which account is this?</h2>
    <p className="subtitle">Nothing here answers to what the file calls it. Say it once, and its next file finds it.</p>
    <ul>
      {waiting.map((w) => (
        <Whose
          key={w.id} household={household} waiting={w}
          onLeave={() => {
            onLeave(w)
            onGone()
          }}
          onSay={(to) => {
            const why = onSay(w, to)
            if (why === undefined) onGone()
            return why
          }}
        />
      ))}
    </ul>
  </section>
)
