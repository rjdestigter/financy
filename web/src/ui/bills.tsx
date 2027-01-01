import { useSelector } from "@xstate/react"
import { Result } from "effect"
import { useState } from "react"
import { Button, Menu, MenuItem, MenuTrigger, Popover, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import { attachDocument, deleteBill, setUpBreakdown } from "../application/bills/changing.ts"
import { billersHere, type BillerHere, billFigures, linesOf, periodOf, priceChangesOf, readingWords, withoutBreakdown } from "../application/bills/history.ts"
import { type Bill, billHistory, type BillParts } from "../contexts/billing/index.ts"
import { fileNameOf, keptAs } from "../application/documents.ts"
import { refuse } from "../application/dealing.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Day, Days, type PartId, type ScheduledItemId } from "../shared-kernel/index.ts"
import { BillMixChart, UsageChart } from "./bill-charts.tsx"
import { EstimateSection } from "./bill-estimate.tsx"
import { BillSheet } from "./bill-sheet.tsx"
import { dotColour } from "./category-colour.ts"
import { dealNow } from "./dealing.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { Bolt, Chevron, Clip, Down, Up } from "./icons.tsx"
import { MoneyText } from "./money.tsx"
import { OpenDocument, tellNow } from "./open-document.tsx"
import { type Session, useServices } from "./services.ts"
import { useSheet } from "./use-sheet.ts"
import { useKept } from "./kept.ts"

/* Bills: what a utility's bills are really made of, how prices and use move, and what the next one is likely to be. */

interface Of { readonly household: Household; readonly session: Session; readonly today: Day }

const SetUp = ({ household, onSetUp, session, today }: Of & { readonly onSetUp: (item: ScheduledItemId) => void }) => {
  const { fresh } = useServices(), all = withoutBreakdown(household)
  return (
    <MenuTrigger>
      <Button className="link" isDisabled={all.length === 0}>Set up another bill</Button>
      <Popover className="popover list">
        <Menu aria-label="Set up another bill">
          {all.map((i) => (
            <MenuItem
              key={i.id} id={i.id} textValue={i.name} onAction={() => {
                dealNow(session, setUpBreakdown(household, i, today, fresh()))
                onSetUp(i.id)
              }}
            >
              {i.name}
            </MenuItem>
          ))}
        </Menu>
      </Popover>
    </MenuTrigger>
  )
}

const Attach = ({ of, session, bill }: Pick<Of, "session"> & { readonly of: BillerHere; readonly bill: Bill }) => {
  const { documents } = useServices(), had = bill.document !== undefined, date = Days.mediumDate(bill.date)
  if (!documents) return null
  const attach = async () => {
    const { opened } = session.getSnapshot().context, from = await documents.choose()
    if (from === undefined) return
    const at = keptAs(from, of.item.name, bill.date), copy = Result.isFailure(at) ? { problem: at.failure.message } : await documents.keep(from, at.success.as)
    if ("problem" in copy) return tellNow(session, `Couldn't attach it: ${copy.problem}`)
    // Picking and copying take a while, and an assistant can have changed the bill since.
    const now = session.getSnapshot().context, isSame = now.household !== undefined && now.opened === opened
    dealNow(session, isSame ? attachDocument(now.household, of.item.id, bill.id, copy.as, fileNameOf(from)) : refuse("Another copy of the household was opened meanwhile, so nothing was attached."))
  }
  return <Button className="link" aria-label={`${had ? "Replace" : "Attach"} the PDF of the ${date} bill`} onPress={() => void attach()}>{had ? "Replace the PDF…" : "Attach the PDF…"}</Button>
}

const BillLines = ({ household, of, onEdit, session, parts: { bill } }: Omit<Of, "today"> & { readonly of: BillerHere; readonly parts: BillParts; readonly onEdit: (bill: Bill) => void }) => {
  const { meters } = of.biller.template, read = bill.readings.flatMap((r) => {
    const meter = meters.find((m) => m.id === r.meterID)
    return meter ? [`${readingWords(r.amount)} ${meter.unit}`] : []
  })
  const date = Days.mediumDate(bill.date)
  return (
    <div className="bill-opened" id={`bill-${bill.id}`}>
      {read.length > 0 && <p className="hint readings">Readings: {read.join(" · ")}</p>}
      <ul>
        {linesOf(household, of, bill).map(({ colour, line, quantity }) => (
          <li key={line.id}><span className="dot" style={{ background: dotColour(colour) }} /><span className="name">{line.name}</span>{quantity !== undefined && <span className="hint">{quantity}</span>}<MoneyText cents={line.amount} quiet /></li>
        ))}
      </ul>
      <div className="links">
        {bill.note !== "" && <span className="hint">{bill.note}</span>}
        <OpenDocument session={session} document={bill.document} text="Open the bill" label={`Open the ${date} bill`} missing={(name) => `The copy of this bill is missing (${name}). Attach it again.`} />
        <Attach of={of} session={session} bill={bill} />
        <Button className="link" aria-label={`Edit the ${date} bill`} onPress={() => onEdit(bill)}>Edit this bill</Button>
        <Button className="link warn" aria-label={`Delete the ${date} bill`} onPress={() => {
          dealNow(session, deleteBill(household, of, bill))
          // On with the newest one that's left.
          whenFocusIsLost(() => document.querySelector<HTMLElement>(".bill-table tbody button") ?? document.querySelector("main"))
        }}>Delete</Button>
      </div>
    </div>
  )
}

const BillTable = ({ of, onEdit, ...rest }: Omit<Of, "today"> & { readonly of: BillerHere; readonly onEdit: (bill: Bill) => void }) => {
  const [open, setOpen] = useState<PartId>(), { bills } = billHistory(of.biller), { meters } = of.biller.template
  return (
    <section aria-labelledby="all-bills">
      <h2 id="all-bills">Bills</h2>
      <p className="subtitle">{bills.length === 0 ? "None added yet" : `${bills.length} ${bills.length === 1 ? "bill" : "bills"}, newest first`}</p>
      {bills.length > 0 && (
        <div className="bill-table">
          <table className={`meters-${Math.min(meters.length, 4)}`}>
            <thead>
              <tr>
                <th scope="col">Statement</th>{meters.map((m) => <th key={m.id} scope="col" className="reading">{m.unit}</th>)}
                <th scope="col" className="part">Use</th><th scope="col" className="part">Delivery & fees</th><th scope="col" className="part">Tax</th><th scope="col">Total</th>
              </tr>
            </thead>
            {bills.toReversed().map((b) => {
              const isOpen = open === b.bill.id, period = periodOf(b.bill)
              return (
                <tbody key={b.bill.id}>
                  <tr className="bill">
                    <th scope="row">
                      <Button className="plain" aria-expanded={isOpen} aria-controls={`bill-${b.bill.id}`} onPress={() => setOpen(isOpen ? undefined : b.bill.id)}>
                        <span className="name">{Days.mediumDate(b.bill.date)}{b.bill.document !== undefined && <Clip label="Has a copy of the bill" />}</span>{period !== undefined && <span className="hint">{period}</span>}
                      </Button>
                    </th>
                    {meters.map((m) => {
                      const used = b.meters.find((u) => u.meter === m.id)?.used
                      return <td key={m.id} className="reading">{used === undefined ? "—" : readingWords(used)}</td>
                    })}
                    <td className="part"><MoneyText cents={b.use} quiet /></td><td className="part"><MoneyText cents={b.fees} quiet /></td><td className="part"><MoneyText cents={b.tax} quiet /></td>
                    <td className="total"><MoneyText cents={b.total} /><i aria-hidden="true" className={isOpen ? "turned" : ""}><Chevron /></i></td>
                  </tr>
                  {isOpen && <tr><td colSpan={5 + meters.length}><BillLines {...rest} of={of} parts={b} onEdit={onEdit} /></td></tr>}
                </tbody>
              )
            })}
          </table>
        </div>
      )}
    </section>
  )
}

interface Editing { readonly bill?: Bill }

const Bills = (here: Of) => {
  const { household, session, today } = here, billers = billersHere(household), [picked, setPicked] = useKept<ScheduledItemId | undefined>("bills.biller", undefined), [sheet, setSheet] = useSheet<Editing>(session)
  const of = billers.find((b) => b.item.id === picked) ?? billers[0]
  if (!of) {
    return (
      <>
        <h1>Bills</h1>
        <div className="card no-job">
          <Bolt /><h2>No bill breakdowns yet</h2>
          <p>Give a scheduled bill like electricity or water a breakdown, and its forecast follows your use by season and its prices.</p>
          <SetUp {...here} onSetUp={setPicked} />
        </div>
      </>
    )
  }
  const { meters, recent } = billHistory(of.biller), changes = priceChangesOf(of), used = meters.filter((m) => m.points.length > 0)
  return (
    <div className="bills">
      <header className="page-header"><div><h1>Bills</h1><p className="subtitle">{of.item.name}</p></div></header>
      <div className="bills-top">
        <ToggleButtonGroup className="segments" aria-label="Bill" selectionMode="single" disallowEmptySelection selectedKeys={[of.item.id]} onSelectionChange={([id]) => setPicked(id as ScheduledItemId)}>
          {billers.map(({ item }) => <ToggleButton key={item.id} id={item.id}>{item.name}</ToggleButton>)}
        </ToggleButtonGroup>
        <SetUp {...here} onSetUp={setPicked} />
        <Button className="button prominent" onPress={() => setSheet({})}>Add a bill…</Button>
      </div>
      <dl className="stats sum">{billFigures(household, of, today).map((f) => <div key={f.label}><dt className="label">{f.label}</dt><dd className="figure">{f.value}</dd><dd className="label">{f.note}</dd></div>)}</dl>
      {changes.length > 0 && (
        <ul className="price-changes" aria-label="Price changes">
          {changes.map((c) => <li key={c.what + c.by} className={c.isUp ? "up" : "down"}>{c.isUp ? <Up /> : <Down />}<span>{c.what}</span><span className="hint">{c.by}</span></li>)}
        </ul>
      )}
      {recent.length > 0 && (
        <section aria-labelledby="paid-for">
          <h2 id="paid-for">What each bill paid for</h2>
          <p className="subtitle">Use, delivery and fees, and tax, bill by bill</p>
          <BillMixChart bills={recent} />
        </section>
      )}
      {used.length > 0 && (
        <section aria-labelledby="used">
          <h2 id="used">How much you used</h2>
          <p className="subtitle">With the price per unit of the usage charges</p>
          <div className="usages">{used.map((m) => <UsageChart key={m.meter.id} use={m} />)}</div>
        </section>
      )}
      <BillTable key={`bills ${of.item.id}`} household={household} session={session} of={of} onEdit={(bill) => setSheet({ bill })} />
      <EstimateSection key={`estimate ${of.item.id}`} {...here} of={of} />
      {sheet && <BillSheet key={sheet.bill?.id ?? "new"} {...here} bill={sheet.bill} of={of} onClose={() => setSheet(undefined)} />}
    </div>
  )
}

/** What's half typed is for the household that's open: another one starts afresh. */
export const BillsScreen = (here: Of) => <Bills key={useSelector(here.session, (s) => s.context.opened)} {...here} />
