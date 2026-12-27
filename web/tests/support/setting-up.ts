import { type BuildWith, type SetupDraft, build, emptyDraft } from "../../src/application/setup/draft.ts"
import type { AccountId, Moment } from "../../src/shared-kernel/index.ts"
import { Days } from "../../src/shared-kernel/index.ts"

export const day = (iso: string) => Days.fromIso(iso)!
export const today = day("2026-12-07")

let n = 0
export const uuid = () => `00000000-0000-4000-8000-${String(++n).padStart(12, "0")}`
export const fresh = () => ({ id: uuid, now: 1_765_000_000_000 as Moment })
const ids = new Map<string, AccountId>()
export const setUpWith: BuildWith = { today, fresh, idOf: (key) => ids.get(key) ?? (ids.set(key, uuid() as AccountId), ids.get(key)!) }

/** What these files make, as if they had been dropped in this order. */
export const draftWith = (...files: ReadonlyArray<readonly [name: string, text: string | undefined, more?: { readonly isApart?: boolean; readonly positiveIs?: "moneyIn" | "moneyOut" }]>): SetupDraft =>
  ({ ...emptyDraft("AB"), drops: files.map(([name, text, more], i) => ({ id: `${i}`, name, text, ...more })) })
export const made = (draft: SetupDraft, on = today) => build(draft, { ...setUpWith, today: on })

/** Six months of a chequing account: pay every second Friday, rent on the 1st, a phone bill on the 15th, hydro around the 12th for a different amount each time, and some shopping. */
export const halfAYear = (() => {
  const rows: Array<string> = []
  const add = (d: Days.Day, amount: string, name: string) => {
    rows.push(`<STMTTRN><TRNTYPE>${amount.startsWith("-") ? "DEBIT" : "CREDIT"}<DTPOSTED>${Days.toIso(d).replaceAll("-", "")}<TRNAMT>${amount}<FITID>${70_001 + rows.length}<NAME>${name}</STMTTRN>`)
  }
  const month = (m: number, d: number) => day(`2026-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`)
  for (let pay = day("2026-06-05"); pay <= day("2026-12-04"); pay = Days.addDays(pay, 14)) add(pay, "2480.12", "PAYROLL NORTHWIND LOGISTICS")
  for (let m = 6; m <= 12; m++) add(month(m, 1), "-1650.00", "RENT MAPLE COURT")
  for (let m = 6; m <= 11; m++) add(month(m, 15), "-92.00", "PRAIRIE MOBILE")
  for (const [i, amount] of ["-88.02", "-96.10", "-112.45", "-101.30", "-93.77", "-96.10"].entries()) add(month(6 + i, 12), amount, "CITY HYDRO")
  for (let i = 0; i < 30; i++) add(Days.addDays(day("2026-06-02"), (i * i * 5 + i * 3) % 180), `-${20 + (i * 37) % 90}.00`, "CORNER GROCER")
  return `OFXHEADER:100
DATA:OFXSGML

<OFX>
<BANKMSGSRSV1><STMTTRNRS><STMTRS>
<CURDEF>CAD
<BANKACCTFROM><BANKID>000100000<ACCTID>000-7781234<ACCTTYPE>CHECKING</BANKACCTFROM>
<BANKTRANLIST>
${rows.join("\n")}
</BANKTRANLIST>
<LEDGERBAL><BALAMT>3184.52<DTASOF>20261204</LEDGERBAL>
</STMTRS></STMTTRNRS></BANKMSGSRSV1>
</OFX>`
})()
export const bareChequing = `11/13/2026,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12
12/01/2026,RENT MAPLE COURT,1650.00,,1830.12
12/02/2026,TFR-TO 9990001,200.00,,1630.12
12/04/2026,STREAMING CO,16.99,,1613.13
12/04/2026,COFFEE SHOP,4.50,,1608.63`
/** The same layout for a card: the balance is what's owed. */
export const bareCard = `11/20/2026,PAYMENT - THANK YOU,,500.00,10.12
12/03/2026,FURNITURE BARN,1234.56,,1244.68
12/05/2026,IRON GYM,42.00,,1286.68`
export const purchasesPositive = `Date,Date Processed,Description,Amount
05 Dec 2026,06 Dec 2026,IRON GYM,42.00
03 Dec 2026,04 Dec 2026,FURNITURE BARN,"1,234.56"
20 Nov 2026,20 Nov 2026,PAYMENT RECEIVED - THANK YOU,-500.00
`
