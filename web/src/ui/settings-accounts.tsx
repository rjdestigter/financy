import { Result } from "effect"
import { useMemo, useState } from "react"
import { Button, Checkbox } from "react-aria-components"
import {
  accountRows, type AccountRow, addAccount, addContribution, asksFor, balanceWords, contributionsTo, dayWords, deleteAccount, describeAccount, habitToStart, howPaid, kindsOfAccount, rateWords, registrations,
  cardNumbersIn, setBalance, setCardNumbers, setImportKey, workedOutRate
} from "../application/accounts.ts"
import { canRunLow } from "../application/alerts.ts"
import { whyAccountStays } from "../contexts/household/index.ts"
import { downloadPage } from "../contexts/importing/index.ts"
import { type Account, type AccountDetails, type AccountGroupId, type AccountKind, canBeRegistered, isCash, isDebt, type Registration } from "../contexts/ledger/index.ts"
import { type AccountId, Money, type Owner } from "../shared-kernel/index.ts"
import { dealNow, send } from "./dealing.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { Plus } from "./icons.tsx"
import { AmountInPlace, AmountOrNone, PercentInPlace, PercentOrNone, TextInPlace } from "./in-place.tsx"
import { MoneyText } from "./money.tsx"
import { useOpenScheduled } from "./open-scheduled.ts"
import { Picker } from "./picker.tsx"
import { useServices } from "./services.ts"
import type { OfSettings } from "./settings.tsx"
import { OpensInPlace } from "./settings-parts.tsx"
import { Stepper } from "./stepper.tsx"

/* Settings › Accounts: everything that's said of an account, one opened at a time. */

const none = "none"
interface OfAccount extends OfSettings { readonly row: AccountRow }

const Balance = ({ household, row: { account, shown }, session, today }: OfAccount) => {
  const { fresh } = useServices(), { hint, label } = balanceWords(account)
  const save = (typed: number) => send(session, setBalance(household, account.id, isDebt(account) ? Money.negate(Money.cents(typed)) : Money.cents(typed), today, today, fresh()))
  return account.waitingForBalance
    ? <AmountOrNone label={label} showsLabel value={undefined} placeholder="Not known yet" hint={hint} onSave={(typed) => typed === undefined ? undefined : save(typed)} />
    : <AmountInPlace label={label} value={shown} canBeCredit hint={hint} onSave={save} />
}

const Page = ({ household, onPage, row: { account } }: OfAccount) => {
  const page = downloadPage(household.importing.links.find((l) => l.account === account.id)?.downloadPage)
  return (
    <div>
      <span>Download page</span>
      <p>{page && <a className="link" href={page.url} target="_blank" rel="noopener noreferrer">{page.site}</a>} <Button className="link" onPress={() => onPage(account.id)}>{page ? "Change the page…" : "Add the page…"}</Button></p>
      <span className="hint">The page at your bank where you download its statements.</span>
    </div>
  )
}

const HowItsPaid = ({ account: { cardHabit }, edit }: { readonly account: Account; readonly edit: (d: AccountDetails) => string | undefined }) => (
  <>
    <Picker label="How you pay it" value={cardHabit?.kind ?? none} options={howPaid} onPick={(how) => void edit({ cardHabit: habitToStart(how) })} />
    {cardHabit?.kind === "payAsYouGo" && (
      <Stepper label="Paid after" value={cardHabit.lagDays} least={0} most={30} say={(n) => `${n} day${n === 1 ? "" : "s"}`} onChange={(lagDays) => edit({ cardHabit: { ...cardHabit, lagDays } })} />
    )}
    {cardHabit?.kind === "statementInFull" && (
      <>
        <Stepper label="Statement closes on the" value={cardHabit.statementDay} least={1} most={31} say={dayWords} onChange={(statementDay) => edit({ cardHabit: { ...cardHabit, statementDay } })} />
        <Stepper label="Payment due on the" value={cardHabit.dueDay} least={1} most={31} say={dayWords} onChange={(dueDay) => edit({ cardHabit: { ...cardHabit, dueDay } })} />
      </>
    )}
  </>
)

const Rates = ({ edit, row: { account, balance } }: { readonly row: AccountRow; readonly edit: (d: AccountDetails) => string | undefined }) => {
  const words = rateWords(account, balance), { rates } = account, isAsset = account.kind === "asset", what = isAsset ? "the value" : "returns"
  if (!words) return null
  const say = (scenario: "conservative" | "optimistic") => (rate: number | undefined) => {
    const { [scenario]: _, ...rest } = rates ?? {}
    return edit({ rates: { ...rest, ...(rate === undefined ? {} : { [scenario]: rate }) } })
  }
  return (
    <>
      <PercentInPlace {...words} value={rates?.expected ?? 0} onSave={(expected) => (expected < 0 && !isAsset ? "Type zero or more." : edit({ rates: { ...rates, expected } }))} />
      {rates && [rates.expected, rates.conservative, rates.optimistic].some((r) => r !== undefined) && account.kind !== "savings" && (
        <div className="scenario-rates">
          <PercentOrNone label={`Conservative (%): if ${isAsset ? "the value disappoints" : "returns disappoint"}`} value={rates.conservative} placeholder={workedOutRate(account, "conservative")} onSave={say("conservative")} />
          <PercentOrNone label={`Optimistic (%): if ${what} ${isAsset ? "does" : "do"} well`} value={rates.optimistic} placeholder={workedOutRate(account, "optimistic")} onSave={say("optimistic")} />
          <p className="hint">
            For the forecast's range on Plan. Left empty, they're the grey figures: {isAsset ? "2 points lower and 1 higher than expected" : "3 points lower and 2 higher than expected"}. Plan is where you choose which one the
            forecast uses.
          </p>
        </div>
      )}
    </>
  )
}

const Contributions = ({ household, row: { account }, session, today }: OfAccount) => {
  const { fresh } = useServices(), open = useOpenScheduled(), all = contributionsTo(household, account.id)
  return (
    <div className="contributions">
      <h3>Scheduled contributions</h3>
      <ul>{all.map(({ amount, item, says }) => <li key={item.id}><Button className="link" onPress={() => open(item.id)}>{item.name}</Button><span className="hint">{says}</span>{amount !== undefined && <MoneyText cents={amount} />}</li>)}</ul>
      <Button
        className="link with-icon"
        onPress={() => {
          const dealt = addContribution(household, account.id, today, fresh())
          dealNow(session, dealt)
          if (Result.isSuccess(dealt)) open(dealt.success.item)
        }}
      >
        <Plus />Add a scheduled contribution
      </Button>
    </div>
  )
}

const Editor = ({ onDeleted, ...of }: OfAccount & { readonly onDeleted: () => void }) => {
  const { household, row, session } = of, { account } = row, { fresh } = useServices(), { id } = account
  const edit = (details: AccountDetails) => send(session, describeAccount(household, id, details)), link = household.importing.links.find((l) => l.account === id), asks = asksFor(household, account)
  const partner = household.retirement?.partner, stays = whyAccountStays(household, id), payers = canRunLow(household).filter((a) => a.id !== id)
  return (
    <>
      <div className="fields">
        <TextInPlace label="Name" value={account.name} onSave={(name) => edit({ name })} />
        <Picker label="Kind" value={account.kind} options={kindsOfAccount} onPick={(kind) => dealNow(session, describeAccount(household, id, { kind: kind as AccountKind }))} />
        <Balance {...of} />
        {asks.importKey && (
          <TextInPlace
            label="Import key" value={link?.importKey ?? ""} placeholder="e.g. 1234" hint="Text in the export that identifies this account, like cheq-0 or the last 4 digits."
            onSave={(typed) => send(session, setImportKey(household, id, typed))}
          />
        )}
        {asks.downloadPage && <Page {...of} />}
        {asks.cardNumbers && (
          <TextInPlace
            label="Card numbers" value={(link?.cardNumbers ?? []).join(", ")} placeholder="e.g. 1004, 7019"
            // The same numbers written another way are nothing new.
            onSave={(typed) => (cardNumbersIn(typed).join() === (link?.cardNumbers ?? []).join() ? undefined : send(session, setCardNumbers(household, id, typed, fresh())))}
            hint="The last 4 digits of each card that pays from this account, separated by commas: a second card, or the number your phone's wallet shows. A receipt is matched only to the account its card is on."
          />
        )}
        {account.kind === "creditCard" && (
          <>
            <Picker
              label="Paid from" value={account.paidFrom ?? none} options={[{ id: none, name: "Not modelled" }, ...payers.map((a) => ({ id: a.id as string, name: a.name }))]}
              onPick={(from) => dealNow(session, describeAccount(household, id, { paidFrom: from === none ? undefined : from as AccountId }))}
            />
            <HowItsPaid account={account} edit={edit} />
          </>
        )}
        {canBeRegistered(account) && (
          <Picker
            label="Registration" value={account.registration ?? none} options={[{ id: none, name: "Not registered" }, ...registrations]}
            hint="How the retirement plan taxes what comes out: all of it from an RRSP, RRIF, LIF or FHSA, none from a TFSA. Nothing comes out of a LIRA until it's a LIF. Contribution room isn't worked out."
            onPick={(registration) => void edit({ registration: registration === none ? undefined : registration as Registration })}
          />
        )}
        {asks.whose && partner && (
          <Picker
            label="Whose" value={account.owner ?? "you"} onPick={(owner) => void edit({ owner: owner as Owner })}
            options={[{ id: "you", name: "Yours" }, { id: "partner", name: `${partner.name || "Your partner"}'s` }, ...(account.registration ? [] : [{ id: "joint", name: "Joint, half each" }])]}
            hint="Whose tax return what comes out of it goes on in the retirement plan. A joint one is split in half."
          />
        )}
        <Rates row={row} edit={edit} />
      </div>
      {canBeRegistered(account) && <Contributions {...of} />}
      <div className="buttons-row spread">
        {isCash(account) && <Checkbox className="checkbox" isSelected={account.includeInCash} onChange={(includeInCash) => void edit({ includeInCash })}><span className="box" aria-hidden="true" />Count in cash on hand</Checkbox>}
        <span className="deletes">
          {stays !== undefined && <span className="hint" id={`stays-${id}`}>{stays}</span>}
          <Button
            className="link warn" isDisabled={stays !== undefined} {...(stays === undefined ? {} : { "aria-describedby": `stays-${id}` })}
            onPress={() => {
              dealNow(session, deleteAccount(household, id))
              onDeleted()
            }}
          >
            Delete account
          </Button>
        </span>
      </div>
    </>
  )
}

export const AccountsEditor = (of: OfSettings & { readonly order: ReadonlyArray<AccountGroupId>; readonly opens: AccountId | undefined }) => {
  const { household, order, session, today } = of, { fresh } = useServices(), rows = useMemo(() => accountRows(household, today, order), [household, today, order]), [open, setOpen] = useState(of.opens)
  return (
    <>
      {rows.length === 0 && <p className="none">No accounts yet.</p>}
      <ul className="opening-rows">
        {rows.map((row) => {
          const { account: { id, name }, account, shown, tags } = row
          return (
            <OpensInPlace
              key={id} id={id} isOpen={open === id} onToggle={() => setOpen(open === id ? undefined : id)}
              editor={() => (
                <Editor
                  {...of} row={row}
                  onDeleted={() => {
                    setOpen(undefined)
                    whenFocusIsLost(() => document.getElementById("add-account"))
                  }}
                />
              )}
            >
              <span className="name">{name}</span>
              {tags.map((t) => <span key={t.text} className={t.isRate ? "chip accent" : "chip"}>{t.text}</span>)}
              <span className="today">{account.waitingForBalance ? <span className="hint">No balance yet</span> : <><MoneyText cents={shown} /><span className="hint">{isDebt(account) ? "owed today" : "today"}</span></>}</span>
            </OpensInPlace>
          )
        })}
      </ul>
      <Button
        id="add-account" className="link with-icon"
        onPress={() => {
          const dealt = addAccount(household, today, fresh())
          dealNow(session, dealt)
          if (Result.isSuccess(dealt)) setOpen(dealt.success.account)
        }}
      >
        <Plus />Add an account
      </Button>
    </>
  )
}
