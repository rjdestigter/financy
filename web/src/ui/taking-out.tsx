import { Button } from "react-aria-components"
import { copyName, csvName, transactionsCsv } from "../application/transactions-csv.ts"
import type { Household } from "../contexts/household/index.ts"
import { download } from "./kept-copies.tsx"
import { type Session, useServices } from "./services.ts"

/* Leaving with everything: Financy's own file, or the transactions as a spreadsheet. */

export const useCopyOut = (household: Household): (() => void) => {
  const { today, writeFile } = useServices()
  return () => download(writeFile(household), copyName(today()))
}

export const TakeOut = ({ household, session }: { readonly household: Household; readonly session: Session }) => {
  const { today } = useServices(), saveCopy = useCopyOut(household)
  const exportTransactions = () => {
    const { text, transactions } = transactionsCsv(household), name = csvName(today())
    download(new Blob([text], { type: "text/csv;charset=utf-8" }), name)
    // Where it goes, and whether it does, is between the person and their browser or computer.
    session.send({ type: "tell", notice: { kind: "news", text: `Made a spreadsheet of ${transactions === 1 ? "1 transaction" : `${transactions.toLocaleString("en-CA")} transactions`}: ${name}.` } })
  }
  return (
    <dl className="take-out">
      <dt><Button className="button" onPress={exportTransactions}>Export transactions…</Button></dt>
      <dd>Every transaction in every account, as a spreadsheet (CSV) that Numbers, Excel or Google Sheets opens. A split one has a row for each part.</dd>
      <dt><Button className="button" onPress={saveCopy}>Save a copy of everything…</Button></dt>
      <dd>Financy's own file, exactly as it is: accounts, transactions, budget, plan and settings. Financy can open it again.</dd>
    </dl>
  )
}
