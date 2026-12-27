import { Result } from "effect"
import { isImported, leftOver } from "../../../contexts/ledger/index.ts"
import { totalOf } from "../../../contexts/purchases/index.ts"
import { needed, text } from "../arguments.ts"
import { otherSide, transactionBy } from "../finding.ts"
import { type Asked, dollars, shows, tool } from "../tool.ts"
import { accountName, iso, paidWith, pathOf } from "../words.ts"

/* One recorded transaction, in full. */

const transaction = ({ id }: { readonly id: string }, { household: h }: Asked) => Result.gen(function*() {
  const { row, told: { typed } } = yield* transactionBy(h, id), { lines = [] } = typed, other = otherSide(h, row), items = h.purchases.catalogue ?? []
  const receipt = h.purchases.receipts?.find((r) => r.transactionID === row.row)?.receipt
  return yield* shows({
    id: row.row, account: accountName(h, row.account), amount: dollars(row.amount), date: iso(row.day), description: row.payee, note: row.memo,
    from: isImported(row.posting) ? "statement" : "typed in", isTransfer: row.isMove, category: row.category && pathOf(h, row.category),
    otherSide: other && { id: other.row, account: accountName(h, other.account) },
    lines: lines.map(({ amount, category, line }, i) => ({
      line: i + 1, name: line.name, amount: dollars(amount), category: category && pathOf(h, category), quantity: line.quantity, unit: line.unit || undefined,
      item: line.item && items.find((x) => x.id === line.item)?.name, billLine: line.billLine === undefined ? undefined : true
    })),
    notCoveredByLines: lines.length > 0 ? dollars(leftOver(typed)) : undefined,
    receipt: receipt && { store: receipt.store, date: iso(receipt.date), time: receipt.time, total: dollars(totalOf(receipt)), ...paidWith(receipt) }
  })
})

export const seeingATransaction = { get_transaction: tool("One recorded transaction in full, by its id (from get_calendar, list_receipts, get_finance_context's matched receipts, add_receipt or record_transaction): its account, amount, date, description, note, category, where it came from (a statement or typed in), every line (number, name, category, quantity, unit, amount, catalogue item) and the receipt linked to it, if any.", {
  id: needed(text("The transaction's id."))
}, transaction) }
