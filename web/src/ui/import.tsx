import { useRef, useState } from "react"
import { Button, Input, Label, TextField } from "react-aria-components"
import type { AccountFreshness } from "../application/freshness.ts"
import { setImportFromDownloads } from "../application/downloads.ts"
import { calledInFile, couldBe, type NewAccount, proposedAccount, type Waiting } from "../application/import-file.ts"
import type { Household } from "../contexts/household/index.ts"
import { type ImportRecord, kindName, type SuggestedName } from "../contexts/importing/index.ts"
import type { AccountKind } from "../contexts/ledger/index.ts"
import { type AccountId, Days, Money, type RowId } from "../shared-kernel/index.ts"
import { whenFocusIsLost } from "./focus.ts"
import { Check, Tray, Warning } from "./icons.tsx"
import { Tick } from "./in-place.tsx"
import { Picker } from "./picker.tsx"
import { Problem } from "./problem.tsx"
import { ToReview } from "./review.tsx"
import { Receipts } from "./receipts.tsx"
import { Rules, SuggestedRules } from "./rules.tsx"
import { type Session, useServices } from "./services.ts"
import { Statements } from "./statements.tsx"
import type { ImportingHere } from "./use-importing.tsx"

/* Import: bringing statements in, saying whose one is, and what came in before. */

interface ScreenProps {
  readonly household: Household
  readonly importing: ImportingHere
  readonly session: Session
  readonly today: Days.Day
  readonly onEdit: (row: RowId) => void
  readonly freshness: ReadonlyArray<AccountFreshness>
  readonly onPage: (account: AccountId) => void
  /** Names given to imported payees, offered as rules. */
  readonly suggested: ReadonlyArray<SuggestedName>
  readonly onLeaveSuggestion: (s: SuggestedName) => void
}

const names = new Intl.ListFormat("en", { type: "conjunction", style: "long" })
const count = (n: number, one: string): string => `${n} ${one}${n === 1 ? "" : "s"}`
const range = (from: Days.Day, to: Days.Day): string => (from === to ? Days.mediumDate(from) : `${Days.mediumDate(from)} – ${Days.mediumDate(to)}`)

// ── An account that isn't here ──────────────────────────────────────────────────────────────────────────────────────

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

// ── What came in before ─────────────────────────────────────────────────────────────────────────────────────────────

const recordsShown = 20

const Imported = ({ record: r }: { readonly record: ImportRecord }) => {
  const { sayWhen } = useServices()
  return (
    <li className={r.problem === undefined ? undefined : "problematic"}>
      {r.problem === undefined ? <Check /> : <Warning />}
      <div>
        <p className="file">{r.fileName}</p>
        <p className="faint">{[sayWhen(r.date), ...(r.accountNames.length > 0 ? [r.accountNames.join(", ")] : [])].join(" · ")}</p>
        {r.problem !== undefined ? <p className="why">{r.problem}</p> : (
          <>
            <p>{r.added} new · {r.duplicates} already here · {r.matched} matched · {r.needsReview} to file{(r.receiptsMatched ?? 0) > 0 && ` · ${count(r.receiptsMatched!, "receipt")} matched`}</p>
            {r.firstDay !== undefined && r.lastDay !== undefined && <p className="faint">{range(r.firstDay, r.lastDay)}</p>}
          </>
        )}
      </div>
    </li>
  )
}

// ── The screen ──────────────────────────────────────────────────────────────────────────────────────────────────────

export const ImportScreen = ({ freshness, household, importing: { onChoose, onLeave, onSay, waiting }, onEdit, onLeaveSuggestion, onPage, session, suggested, today }: ScreenProps) => {
  const { downloads } = useServices(), choose = useRef<HTMLButtonElement>(null), { history } = household.importing
  /** The one that was answered goes, and the keyboard with it. */
  const goOn = () => whenFocusIsLost(() => choose.current)
  return (
    <div className="import">
      <h1>Import</h1>
      <p className="subtitle">Statements, receipts and rules</p>
      <div className="pair">
        <div>
          <ToReview household={household} session={session} onEdit={onEdit} />
          <div className="drop-zone">
            <Tray />
            <div>
              <h2>Drop statements, receipts or bills here</h2>
              <p className="subtitle">
                OFX or QFX from any bank (often called a Money, Quicken or Quickbooks download), CSV downloads, and receipt and bill files. Anything already imported is skipped, so importing a file twice is safe.
              </p>
            </div>
            <Button ref={choose} className="button prominent" onPress={onChoose}>Choose files…</Button>
          </div>
          {downloads && (
            <Tick
              label="Import bank files from Downloads when they match an account" isOn={household.preferences.importFromDownloads === true}
              onChange={(isOn) => session.send({ type: "change", ...setImportFromDownloads(isOn) })}
            >
              When a bank file you download belongs to one of your accounts, Financy adds its transactions for you. The file stays in Downloads; Financy never moves or deletes it. Your computer may ask you to let Financy read the Downloads folder.
            </Tick>
          )}
          {waiting.length > 0 && (
            <section aria-labelledby="whose">
              <h2 id="whose">Which account is this?</h2>
              <p className="subtitle">Nothing here answers to what the file calls it. Say it once, and its next file finds it.</p>
              <ul>
                {waiting.map((w) => (
                  <Whose
                    key={w.unknown.accountText} household={household} waiting={w}
                    onLeave={() => {
                      onLeave(w)
                      goOn()
                    }}
                    onSay={(to) => {
                      const why = onSay(w, to)
                      if (why === undefined) goOn()
                      return why
                    }}
                  />
                ))}
              </ul>
            </section>
          )}
          <Receipts household={household} session={session} today={today} onEdit={onEdit} />
          <SuggestedRules household={household} session={session} suggested={suggested} onLeave={onLeaveSuggestion} />
          <Rules household={household} session={session} />
        </div>
        <aside aria-label="Your accounts and recent imports">
          <Statements id="accounts" title="Your accounts" about="How far each account's statements go" all={freshness} onImport={onChoose} onPage={onPage} />
          <h2 id="imports">Recent imports</h2>
          {history.length === 0 && <p className="none">Nothing imported yet.</p>}
          <ul className="imports">{history.slice(0, recordsShown).map((r) => <Imported key={r.id} record={r} />)}</ul>
        </aside>
      </div>
    </div>
  )
}
