# Receipt file format, version 1

A receipt is one JSON file, UTF-8, ending in `.json` (`.receipt.json` reads well). The app reads it from
Import (drop or choose the file), or Claude adds one through the Financy MCP server (`docs/mcp.md`).
See `example-receipt.json`.

## Fields

| Field | Required | Meaning |
|---|---|---|
| `format` | yes | Always `"finances-receipt"`. This is how the app tells a receipt from a statement. |
| `version` | yes | `1`. |
| `store` | yes | The store as printed, e.g. `"Costco Wholesale #101 Springfield"`. Words of 3+ letters help find the card transaction. |
| `date` | yes | `"yyyy-mm-dd"`, the day of the purchase. |
| `time` | no | `"hh:mm"`, 24-hour. |
| `lines` | yes | What was bought, in printed order. See below. |
| `taxes` | no | `[{ "name": "GST", "amount": 1.00 }]`. |
| `subtotal` | no | As printed; not checked. |
| `total` | yes | What was paid, in dollars. Negative for a refund. |
| `payment` | no | `{ "method": "Visa", "last4": "4021" }`. `last4` picks the account: one whose import key ends in those digits or that lists them under Settings › Accounts › Card numbers (an account can have several: a second card, the number a phone wallet prints). Without `last4`, a `method` naming a kind of card picks accounts named for it, `Debit` picks bank accounts, and `Cash` matches no statement. |
| `source` | no | Where it came from, e.g. a photo's file name. |
| `note` | no | Anything else. |

Each line:

| Field | Required | Meaning |
|---|---|---|
| `text` | yes | Exactly as printed, e.g. `"KS MLK 2% 4L"`. Kept as an alias of the catalogue item. |
| `name` | no | What it is in plain words, e.g. `"Milk 2% 4L"`. Finds the catalogue item, or adds it. Keep names stable between receipts so the same product gets one item: brand only when it matters, size when it changes the price. |
| `quantity`, `unit` | no | e.g. `2` and `"jug"`, or `1.36` and `"kg"`. Gives the price per unit. |
| `unitPrice` | no | As printed; for reading only. |
| `amount` | yes | The line's total in dollars. A discount or coupon is its own line with a negative amount, right after what it applies to; it never becomes a catalogue item. |
| `category` | no | A category name (`"Groceries"`) or path (`"Food › Groceries"`, `>` works too). Without one, the item's category is used. |

## Rules

- **Amounts are dollars**, as numbers with up to two decimals.
- **Lines plus taxes must equal the total**, to the cent, or the file is refused. Deposits, bag fees and
  environmental fees are lines too.
- **Amounts follow the purchase**: positive for what you paid for; negative only for discounts and coupons. On a
  refund receipt (`total` negative), give the lines as they're printed, negative.

## What the app does with it

1. Finds the transaction it was paid with: the same amount, dated from the day before the receipt to five days
   after, not already split by another receipt, in an account the receipt's card can be in (see `payment`), with the
   store's name in the description or on the receipt's card. A card number no account has matches nothing: the
   receipt waits until the number is added to an account. A row on the receipt's card comes first, then one with the
   store's name, then the nearest date. Without either, it only matches when there's a single candidate. A
   transaction whose lines came from a receipt since removed can be matched again.
2. Gives that transaction the receipt's lines (taxes last, under the transaction's category), and a category if it
   had none: the one most of the receipt is under.
3. If nothing matches yet, the receipt waits on the Import screen and is matched when the statement is imported,
   or you can record it as a transaction yourself (for cash), in an account its card is on.
4. Reading the same receipt again replaces the earlier copy: the same store, date and total, and the same `time` when
   both have one, or else the same lines as printed (so a corrected amount replaces). Another purchase from the store
   that day for the same total, at another time or with other lines, is a receipt of its own.
