import { useRef } from "react"
import { Button } from "react-aria-components"
import type { AccountFreshness } from "../application/freshness.ts"
import { setImportFromDownloads } from "../application/downloads.ts"
import type { Household } from "../contexts/household/index.ts"
import type { ImportRecord, SuggestedName } from "../contexts/importing/index.ts"
import { type AccountId, Days, type RowId } from "../shared-kernel/index.ts"
import { whenFocusIsLost } from "./focus.ts"
import { Check, Tray, Warning } from "./icons.tsx"
import { Tick } from "./in-place.tsx"
import { count, range } from "./import-words.ts"
import { ToReview } from "./review.tsx"
import { Receipts } from "./receipts.tsx"
import { Rules, SuggestedRules } from "./rules.tsx"
import { type Session, useServices } from "./services.ts"
import { Statements } from "./statements.tsx"
import type { ImportingHere } from "./use-importing.tsx"
import { WhichAccounts } from "./which-accounts.tsx"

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

export const ImportScreen = ({ freshness, household, importing, onEdit, onLeaveSuggestion, onPage, session, suggested, today }: ScreenProps) => {
  const { onChoose } = importing, { downloads } = useServices(), choose = useRef<HTMLButtonElement>(null), { history } = household.importing
  /** The one that was answered goes, and the keyboard with it. */
  const goOn = () => whenFocusIsLost(() => choose.current)
  return (
    <div className="import">
      <h1>Import</h1>
      <p className="subtitle">Statements, receipts and rules</p>
      <div className="pair">
        <div>
          <ToReview today={today} household={household} session={session} onEdit={onEdit} />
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
          <WhichAccounts household={household} importing={importing} onGone={goOn} />
          <Receipts next={choose} household={household} session={session} today={today} onEdit={onEdit} />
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
