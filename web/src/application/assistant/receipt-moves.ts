import type { Household } from "../../contexts/household/index.ts"
import { register } from "../../contexts/ledger/index.ts"
import { totalOf } from "../../contexts/purchases/index.ts"
import { Days, Money } from "../../shared-kernel/index.ts"
import { mayRead } from "./tool.ts"
import { rowWords } from "./words.ts"

/** What became of receipts that were there before a change and still are: one has its transaction now, or waits again. Never unsaid. */
export const receiptMoves = (before: Household, after: Household): string | undefined => {
  const rows = new Map(register(after.ledger).map((r) => [r.row, r])), was = new Map((before.purchases.receipts ?? []).map((s) => [s.id, s.transactionID]))
  const moves = (after.purchases.receipts ?? []).flatMap((s) => {
    const { id, receipt, transactionID: now } = s
    if (!was.has(id) || was.get(id) === now) return []
    const what = `Receipt ${receipt.store}, ${Money.formatMoney(totalOf(receipt))} on ${Days.mediumDate(receipt.date)}`, row = now === undefined ? undefined : rows.get(now)
    if (!row) return [`${what}: was matched, now waiting again (its transaction is gone).`]
    // What the transaction says of itself is only for an assistant that may read them.
    return [`${what}: ${was.get(id) === undefined ? "was waiting" : "was matched to another transaction"}, now matched to ${
      mayRead({ household: after }) ? rowWords(after, row) : "a transaction"} (transaction id ${row.row}).`]
  })
  return moves.length === 0 ? undefined : moves.join("\n")
}
