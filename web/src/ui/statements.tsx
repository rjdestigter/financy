import { Result } from "effect"
import { useState } from "react"
import { Button, FieldError, Input, Label, Text, TextField, VisuallyHidden } from "react-aria-components"
import { type AccountFreshness, quietReason, setDownloadPage } from "../application/freshness.ts"
import type { Household } from "../contexts/household/index.ts"
import { downloadPage, readDownloadPage } from "../contexts/importing/index.ts"
import { findAccount } from "../contexts/ledger/index.ts"
import type { AccountId } from "../shared-kernel/index.ts"
import { Sheet } from "./amount-and-day.tsx"
import type { Choice } from "./place.tsx"
import type { Session } from "./services.ts"

/* How far each account's statements go, and the page at the bank where the next one is. */

/** An amber dot beside an account whose statements are out of date. */
export const LateDot = () => <span className="late-dot" role="img" aria-label="Out of date" />

const newTab = { target: "_blank", rel: "noopener noreferrer" } as const

const lateHelp = (cycle: number): string => `Its statements usually come every ${cycle} days. Download the latest one from your bank and import it.`

/** An account's page, in its menu. */
export const pageChoices = (kept: string | undefined, onChange: () => void): ReadonlyArray<Choice> => {
  const page = downloadPage(kept)
  return page ? [{ name: `Download from ${page.site}`, onDo: () => void window.open(page.url, newTab.target, "noopener,noreferrer") }, { name: "Change the download page…", onDo: onChange }]
    : [{ name: "Add the download page…", onDo: onChange }]
}

export const Statements = ({ about, all, id, onImport, onPage, title }: {
  readonly id: string; readonly title: string; readonly about?: string; readonly all: ReadonlyArray<AccountFreshness>
  /** Brings some in, offered when one is out of date. */
  readonly onImport: () => void
  /** Says where an account's are downloaded. */
  readonly onPage: (account: AccountId) => void
}) => all.length === 0 ? null : (
  <section className="statements" aria-labelledby={id}>
    <div className="section-title">
      <div><h2 id={id}>{title}</h2>{about && <p className="subtitle">{about}</p>}</div>
      {all.some((f) => f.isLate) && <Button className="link" onPress={onImport}>Import statements</Button>}
    </div>
    <ul className="rows">
      {all.map(({ account, cycle, isLate, isQuiet, name, page, says, through }) => (
        <li key={account} title={isLate ? lateHelp(cycle) : undefined}>
          <span className="name">{name}</span>
          <span className={isLate ? "says warn" : through === undefined ? "says faint" : "says"}>{isLate && <LateDot />}{says}</span>
          {isLate && <VisuallyHidden>{lateHelp(cycle)}</VisuallyHidden>}
          {isQuiet && <p className="hint">{quietReason}</p>}
          {isLate && (page
            ? <a className="link" href={page.url} {...newTab} aria-label={`Download from ${page.site}, for ${name}, in your browser`}>Download from {page.site}</a>
            : <Button className="link" aria-label={`Add the download page of ${name}…`} onPress={() => onPage(account)}>Add the download page…</Button>)}
        </li>
      ))}
    </ul>
  </section>
)

/** Asks for the page at the bank where an account's statements are downloaded. */
export const DownloadPage = ({ account, household, onClose, session }: { readonly account: AccountId; readonly household: Household; readonly session: Session; readonly onClose: () => void }) => {
  const kept = household.importing.links.find((l) => l.account === account)?.downloadPage
  const [typed, setTyped] = useState(kept ?? ""), name = findAccount(household.ledger, account)?.name ?? "the account"
  const isEmpty = typed.trim() === "", read = readDownloadPage(typed), problem = isEmpty || Result.isSuccess(read) ? undefined : read.failure
  return (
    <Sheet
      title={`Download page for ${name}`} subtitle={`Paste the address of the page at your bank where you download ${name}'s statements. When they're out of date, one click opens it.`}
      action="Save" canSave={isEmpty ? kept !== undefined : problem === undefined} onClose={onClose}
      onSave={() => {
        const dealt = setDownloadPage(household, account, typed)
        if (Result.isFailure(dealt)) return
        if (dealt.success) session.send({ type: "change", ...dealt.success })
        onClose()
      }}
    >
      <TextField value={typed} onChange={setTyped} isInvalid={problem !== undefined} type="url" autoFocus>
        <Label>Page</Label>
        <Input className="input" placeholder="https://" />
        <Text slot="description" className="hint">Financy only opens this page in your browser. It never signs in or downloads anything itself.</Text>
        <FieldError className="field-error">{problem}</FieldError>
      </TextField>
    </Sheet>
  )
}
