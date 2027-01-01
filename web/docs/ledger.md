# The ledger

**The one rule:** an entry's postings add up to zero. A file with one that doesn't is refused.

| A posting goes to | Meaning |
|---|---|
| `account` | Money into (+) or out of (−) one of the household's accounts. Carries what the bank said, and which payment it settles |
| `category` | Spending (+) or income (−) |
| `unfiled` | The other side isn't known yet |
| `transit` | A move whose other side isn't in the file |
| `equity` | What was there before, or made up a difference |

So $20.00 at a store on a card is −20.00 `account` and +20.00 `category`. Split over three categories, it has three category
postings, each with its line. A move to savings is two `account` postings in one entry; each side may clear on its own day.

## Balances

A balance is the sum of an account's postings through a day. Nothing else works one out, and none is saved.

People also know balances: a statement says $2,000.00 on 10 December. That can disagree with the entries, so:

- Every account has one **opening** entry: what it held before its first row.
- Setting a balance adds an **adjustment** on that day for the difference. Earlier balances don't change. Later adjustments
  go, since they were measured from the balance this one replaces.
- A row typed in later but dated before the known balance is taken to be in it already, so the balance stays: the opening or
  that day's adjustment makes room for it. The exception is one dated up to 7 days before and typed in after the balance was
  set, because statements lag. That one counts.

`tests/ledger.test.ts` checks this against the rule in the specification, for random rows and balances in random order.

## The order within a day

A bank posts one day's transactions in an order of its own, and the balance after each only agrees in that order. An
account's rows of a day come in this one:

1. where someone put them. The side of the entry in that account says so, as its `place`, with the day it's for. So a move
   can have another place in its other account, and a row that gets another day goes back to where it would be;
   An import does this too, for a day where a row it brings in was recorded already: the file says where the bank has it;
2. the rest as recorded, with what no statement has shown yet after what one has, unless someone put it earlier.

The day's end is the same in any order, so no other balance depends on it.

## From a version 5 file

Version 5 has one signed transaction per account and a balance with a date. It's translated once, on opening:

- A transaction becomes an entry with its account posting, and a posting for each line and for what the lines leave over.
- The opening is the known balance less the rows already in it. So **every account has the balance version 5 gives it on every
  day from its known one**, checked for each day of the sample household.
- Two sides of a transfer become one entry when they're linked, or when the amounts are opposite, within 3 days, and neither
  has another candidate. Otherwise each stays alone, in transit. No balance depends on which.
- Everything else keeps its value under its own domain's words. The checks turn the result back into version 5 and compare it
  with the original, field by field.

**Not kept:** a link to a category that isn't there any more (it reads as not filed), a settled date with no item, and keys
version 5 doesn't have.
