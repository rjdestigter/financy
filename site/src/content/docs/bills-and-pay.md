---
title: Bills, pay and spending
description: Utility bills line by line, pay statements, what you buy, and importing statements.
---

## Bills

![The Bills screen: what each bill paid for, and how much was used](../../assets/screens/bills.jpg)

Utility bills line by line: energy, delivery, fees and tax.

- What each bill paid for, bill by bill.
- How much you used, and the price per unit over time.
- An estimate of the next bill, worked out from your own usage and prices.

Bills are added from their PDF through an [AI assistant](../ai-assistants/), as a small bill file (see
[bill files](https://github.com/rjdestigter/financy/blob/main/docs/bill-format.md)), or typed in with **Add a bill…**,
whose lines start as the estimate. **Set up another bill** gives another scheduled bill a breakdown of its own.

## Pay

![The Pay screen: the next pay, deductions, and a table of the pays to come](../../assets/screens/pay.jpg)

Each pay statement, and the pays still to come.

- Forecast pays with CPP, EI and income tax worked out the CRA's way.
- The year's tax set against what's been withheld.
- Your job's last day, yearly raises, and RRSP contributions taken from pay.

:::note
Pay and income tax follow your own province's or territory's rules, except Quebec's, which aren't built yet. The
Pay screen uses Alberta's there, and says so. See [Where it works](../where-it-works/).
:::

## Items

![The Items screen: grocery items with their latest price and how it changed](../../assets/screens/items.jpg)

What you buy, from your receipts, with a price history for each item and how its price has changed. Receipts are
added through an assistant from a photo, or as a receipt file (see
[receipt files](https://github.com/rjdestigter/financy/blob/main/docs/receipt-format.md)).

## Import

![The Import screen: a drop area and the payee rules with their categories](../../assets/screens/import.jpg)

Drop in statements, receipts or bills at any time.

- OFX and QFX statements from any bank, and CSV statements. Financy works out a CSV file's columns and remembers
  the layout for that account.
- Transactions already in Financy are skipped, so importing the same file twice adds nothing.
- Rules file transactions by payee. You can edit them, add your own, and apply them again to what's uncategorized.
- Each transaction is matched to what was scheduled.
