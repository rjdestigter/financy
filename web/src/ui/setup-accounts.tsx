import { useRef, useState } from "react"
import { Button, Input, Label, TextField } from "react-aria-components"
import { answering, type Built, type MadeAccount, type ReadFile, saying, type SetupDraft, withoutAccount, withoutFile } from "../application/setup/draft.ts"
import { daysCoveredBy, isShort } from "../application/setup/words.ts"
import { kindName } from "../contexts/importing/index.ts"
import { type AccountKind, debtKinds } from "../contexts/ledger/index.ts"
import { type AccountId, Money } from "../shared-kernel/index.ts"
import { readAmount } from "./amount-and-day.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { Close, Warning } from "./icons.tsx"
import { AmountOrNone, TextInPlace } from "./in-place.tsx"
import { MoneyText } from "./money.tsx"
import { Picker } from "./picker.tsx"
import { useServices } from "./services.ts"
import { DropZone, StepHeading } from "./setup-parts.tsx"

interface Editing {
  readonly draft: SetupDraft
  readonly built: Built
  readonly onChange: (next: SetupDraft) => void
}

const someKinds: ReadonlyArray<AccountKind> = ["chequing", "savings", "cash", "creditCard", "loan", "mortgage", "investment"]
/** What was pressed is gone with what it took out, so the keyboard goes on from the top of the step. */
const toTheTop = () => whenFocusIsLost(() => document.querySelector<HTMLElement>(".setup-page h1"))
const names = new Intl.ListFormat("en", { type: "conjunction", style: "long" })

const count = (n: number, one: string): string => `${n} ${one}${n === 1 ? "" : "s"}`

const AccountRow = ({ account, built, draft, onChange }: Editing & { readonly account: MadeAccount }) => {
  const { balance, files, from, hasBalance, isKindKnown, kind, name, to } = account, owes = debtKinds.has(kind), isByHand = files.length === 0
  const say = (more: Parameters<typeof saying>[2]) => onChange(saying(draft, account.key, more))
  const missing = owes ? "Owed today" : "Balance today"
  return (
    <li className="setup-account" aria-label={name}>
      <div className="what">
        {isByHand
          ? <p><strong>{name}</strong> <span className="chip">{kindName[kind]}</span></p>
          : (
            <div className="named">
              <TextInPlace label="Account name" hidesLabel value={name} onSave={(typed) => {
                say({ name: typed })
                return undefined
              }} />
              <Picker label="Kind of account" hidesLabel options={someKinds.map((id) => ({ id, name: id === kind && !isKindKnown ? `${kindName[id]}?` : kindName[id] }))} value={kind} onPick={(kind) => say({ kind })} />
            </div>
          )}
        <p className="detail">{isByHand ? "Added by hand" : `${daysCoveredBy(from, to)}, from ${names.format(files)}`}</p>
        {!isKindKnown && <p className="detail warn">Check the kind: the file doesn't say.</p>}
        {!isByHand && isShort(from, to) && <p className="detail warn">Add an older download too, so monthly bills can be found.</p>}
      </div>
      {hasBalance || isByHand
        ? <p className="held"><MoneyText cents={owes ? Money.negate(balance ?? Money.zero) : balance ?? Money.zero} />{owes && " owed"}</p>
        : (
          <div className="held">
            <AmountOrNone label={`${missing} for ${name}`} placeholder="Type it in" value={draft.said.get(account.key)?.balance} onSave={(balance) => say({ balance })} />
            <p className={balance === undefined ? "hint warn" : "hint"}>{missing}: not in the file</p>
          </div>
        )}
      <Button className="button icon plain" aria-label={isByHand ? `Take out ${name}` : `Take out ${names.format(files)}`} onPress={() => {
        onChange(withoutAccount(draft, built, account))
        toTheTop()
      }}><Close /></Button>
    </li>
  )
}

/** A file that asks something, or that wasn't read. */
const FileNote = ({ built, draft, file, onChange }: Editing & { readonly file: ReadFile }) => {
  const { alike, name, problem } = file, said = draft.drops.find((d) => d.id === file.id)?.positiveIs, asksWhichWayIn = file.asksWhichWayIn || said !== undefined, other = alike && built.accounts.find((a) => a.id === alike.account)
  return (
    <li className={problem ? "setup-note warn" : "setup-note"} aria-label={name}>
      {problem && <Warning />}
      <div>
        {other && (
          <>
            <p><strong>{name}</strong> names no account. It's laid out like {other.name}: is it more of that one?</p>
            <div className="choices" role="group" aria-label={`Whose ${name} is`}>
              <Button className="button" aria-pressed={alike.isApart} onPress={() => onChange(answering(draft, file.id, { isApart: true }))}>Its own account</Button>
              <Button className="button" aria-pressed={!alike.isApart} onPress={() => onChange(answering(draft, file.id, { isApart: false }))}>More of {other.name}</Button>
            </div>
          </>
        )}
        {problem && <p>{other ? "As its own account: " : <><strong>{name}</strong>: </>}{problem}</p>}
        {asksWhichWayIn && (
          <div className="choices" role="group" aria-label={`Are the positive amounts in ${name} money in?`}>
            <span>{problem ? "" : <><strong>{name}</strong>: </>}Are the positive amounts money in?</span>
            <Button className="button" aria-pressed={said === "moneyIn"} onPress={() => onChange(answering(draft, file.id, { positiveIs: "moneyIn" }))}>Yes, money in</Button>
            <Button className="button" aria-pressed={said === "moneyOut"} onPress={() => onChange(answering(draft, file.id, { positiveIs: "moneyOut" }))}>No, money out</Button>
          </div>
        )}
      </div>
      <Button className="button icon plain" aria-label={`Take out ${name}`} onPress={() => {
        onChange(withoutFile(draft, built, file.id))
        toTheTop()
      }}><Close /></Button>
    </li>
  )
}

/** A name, a kind and what's in it, for an account with no statement. */
const ByHand = ({ onAdd, onClose }: { readonly onAdd: (name: string, kind: AccountKind, amount: Money.Cents) => void; readonly onClose: () => void }) => {
  const [name, setName] = useState(""), [kind, setKind] = useState<AccountKind>("savings"), [amount, setAmount] = useState("")
  const [tried, setTried] = useState(false), read = readAmount(amount), missing = name.trim() === ""
  return (
    <form
      className="setup-box" aria-label="Add an account by hand"
      onSubmit={(e) => {
        e.preventDefault()
        setTried(true)
        if (!missing && "amount" in read) onAdd(name.trim(), kind, read.amount)
      }}
    >
      <h2>Add an account by hand</h2>
      <div className="fields three">
        <TextField value={name} onChange={setName} autoFocus isInvalid={tried && missing}><Label>Name</Label><Input className="input" />{tried && missing && <span className="field-error">Give it a name.</span>}</TextField>
        <Picker label="Kind" options={someKinds.map((id) => ({ id, name: kindName[id] }))} value={kind} onPick={setKind} />
        <TextField value={amount} onChange={setAmount} isInvalid={tried && "problem" in read}>
          <Label>{debtKinds.has(kind) ? "Owed today" : "Balance today"}</Label><Input className="input amount" inputMode="decimal" />{tried && "problem" in read && <span className="field-error">{read.problem}</span>}
        </TextField>
      </div>
      <div className="buttons"><Button className="button" onPress={onClose}>Cancel</Button><Button className="button prominent" type="submit">Add account</Button></div>
    </form>
  )
}

/** Step 1: each download becomes its account. */
export const SetupAccounts = ({ onFiles, ...editing }: Editing & { readonly onFiles: (files: ReadonlyArray<File>) => void }) => {
  const { fresh } = useServices(), { built: { accounts, files }, draft, onChange } = editing
  const [isAdding, setIsAdding] = useState(false)
  const asking = files.filter((f) => f.problem !== undefined || f.alike !== undefined || draft.drops.some((d) => d.id === f.id && d.positiveIs !== undefined)), unread = files.filter((f) => f.problem !== undefined).length
  const byHand = useRef<HTMLButtonElement>(null)
  const close = () => {
    setIsAdding(false)
    whenFocusIsLost(() => byHand.current)
  }
  return (
    <>
      <StepHeading step={1} lead="Each download becomes its account. Three months is the least that shows monthly bills.">Add 6 months from each account</StepHeading>
      <DropZone title={files.length === 0 ? "Drag your downloads here" : "Drag more here"} detail="or click to choose them" onFiles={onFiles} />
      <p className="unseen" role="status">{files.length === 0 && accounts.length === 0 ? "" : `${count(accounts.length, "account")}${unread > 0 ? `, and ${count(unread, "file")} that couldn't be read yet` : ""}.`}</p>
      {accounts.length > 0 && <ul className="setup-rows" aria-label="Accounts">{accounts.map((a) => <AccountRow key={a.id} account={a} {...editing} />)}</ul>}
      {asking.length > 0 && <ul className="setup-notes" aria-label="Files to look at">{asking.map((f) => <FileNote key={f.id} file={f} {...editing} />)}</ul>}
      {isAdding
        ? (
          <ByHand
            onClose={close}
            onAdd={(name, kind, amount) => {
              onChange({ ...draft, byHand: [...draft.byHand, { id: fresh().id() as AccountId, name, kind, amount }] })
              close()
            }}
          />
        )
        : <p className="mute">No download for an account? <Button ref={byHand} className="link" onPress={() => setIsAdding(true)}>Add it by hand</Button></p>}
    </>
  )
}
