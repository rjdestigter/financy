# The Financy MCP server

`financy-mcp` lets an AI assistant work in the Financy app: add receipts and utility bills, and set up new
billers. It's built with the app and ships inside it, at `Financy.app/Contents/MacOS/financy-mcp`, and speaks MCP
over stdio, so it works with Claude and with any other app that can run a local MCP server (see "Connecting it").
Nothing in the tools or their answers assumes which assistant is on the other end.

It only relays. Each tool call goes to the running app over a local socket beside the data file
(`~/Library/Application Support/Finances/finances.sock`, which only your user can open), and the app runs it
against its own data. If the app isn't running, the server opens it in the background first. So:

- The assistant's answer is what actually happened ("matched COSTCO WHOLESALE on Dec 5 and split into 5 lines"), and a
  mistake comes back straight away, while you're still talking.
- Each change shows in the app's banner with Undo, like a change of your own. The banner names the app that made
  it ("Claude marked Telus as paid"), from the name that app gave when it connected (`AssistantClient`), or says
  "An assistant" when it gave none. The name is a label only: the app can't check it, so the two switches below
  apply to every assistant you connect, not to one of them.
- Nothing is written anywhere but your data file (and a copy of a bill's PDF when one is given). The assistant sees
  only what the tools return: no balances or transactions, unless you turn on the reading tools below.
- No tool pays anything or moves money: they change only what the app has recorded.

## Staying current

An AI app starts the server once and keeps it running, even after Financy is updated underneath it. So the server
holds nothing that can go stale (`AssistantRelay` in `Sources/FinanceCore/AssistantSocket.swift`):

- **The tool list comes from the app.** `tools/list` and the instructions are asked of the running app; only when
  it isn't running does the server offer the list built into it (and it doesn't open the app for that). Tool calls
  go to the app by name, so a server started before an update still runs tools added since.
- **The AI app is told when the list changes.** Every answer from Financy carries a fingerprint of its tool list,
  and the server checks it every 30 seconds while the AI app is idle (`FINANCES_MCP_WATCH`, in seconds; 0 turns it
  off). When it differs from what was given, the server sends `notifications/tools/list_changed` once, and an app
  that follows MCP asks for the list again.
- **Versions.** Each request carries the relay version (2). A server from before versions were sent still works,
  but its answers end with a note to restart the AI app. If the request format ever has to change, the app raises
  `AssistantRelay.oldest` and older servers are refused with that advice instead of half-working.
- **The old Inbox.** Servers from before the app answered directly put receipts and bills in `Inbox` beside the
  data file. The app still imports anything there when it opens, when it comes to the front and every 5 seconds
  while it's open, and moves each file to `Inbox/Done` or `Inbox/Failed` with a note (`name.txt`). Statements
  and receipt or bill files dropped there by hand are imported the same way.

## Knowing an assistant is connected

Settings → AI assistants, and the last step of the first-run setup, say which assistants are connected ("Claude is
connected."). That's worked out from the server checking in: it asks the app for its tool list when the AI app
starts it and every 30 seconds after, giving the AI app's name each time, and the app counts one as connected
until it has been quiet for 75 seconds (`AssistantPresence`). So it means the AI app is open with the Financy
connector running, and it lapses a little over a minute after that app is quit. Like the name in the banner, it's
what the server says: the app can't check it. With `FINANCES_MCP_WATCH=0` an assistant shows as connected only for
a minute or so after each thing it does.

To load a new server after all (for example to pick up a change to the server itself), quit and reopen the AI app, or
turn the Financy connector off and on in it.

## Tools

Every tool refuses, changing nothing, a date that doesn't exist (2026-11-31: "`date` should be a date like
2026-12-15") and an amount past a billion dollars (`Money.cents(checking:)`), which a receipt or bill file dropped on
the app can't have either. A category is found by its path or a name only one category has, among the ones in
use: an archived one is like one the app doesn't have.

- `get_finance_context`: today's date, the province (and whether pay and tax are worked out with its own rules
  yet), categories, catalogue items, billers with their meters, template lines and
  rates, how often each is paid (`frequency`) and when next (`nextDue`), account names and kinds with the last four
  digits of their cards (`cardNumbers`), receipts waiting for their statement (with the payment's last four and, when
  their card is the reason, `waitingBecause`), and the latest receipts matched, each with its transaction's id, account
  and payment last four, for `get_transaction` and `update_transaction`.
- `get_setup_status`: what's set up and what's missing, for an assistant helping someone get started: the
  province, accounts, bank statements and regular items (the four a forecast is made from), then pay statements,
  utility bills, a mortgage, the budget (whether day-to-day spending has a plan yet, and that Build my budget makes
  one from the statements), investments and the retirement plan. Each part says where it stands and
  how what's missing gets added: a tool, or something you do in the app. It gives names, counts and dates only,
  never a balance or an amount, so it needs neither switch below (`SetupStatus` in
  `Sources/FinanceCore/AssistantSetup.swift`).
- `add_receipt`: a receipt (`docs/receipt-format.md`). Lines plus taxes must equal the total. The card's last four
  digits pick the account (`AppData.receiptCard`): only a transaction in an account that has that card number is
  matched, and a number no account has leaves it waiting, saying so. A line always gets the `name` given; when its
  printed text is linked to an item of another name, `itemNames` says what happens to the catalogue: `auto` (the
  default) renames the item if no other transaction's line uses it and makes a new one otherwise, `rename` renames it,
  `newItem` makes a new one. The answer gives the status (matched, with the transaction's id and account, or waiting
  and why), what happened to the catalogue, and for a receipt read again how its transaction's lines changed, line by
  line. A receipt read again that an older version matched in an account its card isn't on lets go of that
  transaction, taking off the lines it gave it, and is matched again.
- `add_bill`: a bill from a biller already set up (`docs/bill-format.md`), optionally with the path of its PDF,
  which the app keeps a copy of. Returns the next estimate and any rate changes. When the bill's payment is already
  recorded for another amount, it says so, and gives that amount only when reading is on. A bill for a biller paid
  for a term (below) whose `from`…`to` is a whole term moves the payment to the day the term starts, and this payment
  and the ones after it follow; one for part of a term doesn't.
- `set_up_biller`: a new biller: the recurring payment (account, day of the month, category), how each line is
  charged (per unit, per day, both, the same each bill, or tax), and its first bill, from which the rates are
  worked out. `frequency` is `monthly` (the default), or `quarterly`, `semiannual` or `yearly` for a bill paid for a
  term, such as insurance; those take `paymentDate`, the first payment, instead of `paymentDay`. On such a biller a
  bill for a whole term is paid by the payment nearest the start of its term, within half a term (otherwise, the
  first on or after its date); a line the same each bill is the same each term, taken from the latest term, and a bill for part of a
  term is scaled to a whole one (`Sources/FinanceCore/BillTerms.swift`).
- `list_receipts` and `remove_receipt`. Two receipts alike in store, date and total are told apart by `time`.
  `list_receipts` gives each one's `status`, payment method and last four, and a matched one's `transactionId` and
  `account`. `remove_receipt` frees its transaction, so a receipt can be matched to it again; with `clear_lines` it
  also takes off the lines that receipt gave it, leaving it under its one category. Its answer gives the
  transaction's id.
- `list_items`: the item catalogue, each item with its category, unit, `writtenAs` and how many lines use it
  (`uses`), no amounts, so it needs neither switch.
- Any tool's answer ends by saying which receipts it moved: one that was waiting and is now matched (with the
  transaction's id), or one whose transaction went and is waiting again (`AppData.receiptMoves`), so a receipt never
  changes status unseen.
- `add_statement`: a bank or credit card statement the assistant read, usually a PDF: the account (its name,
  whether it's chequing, savings, a credit card or a loan, and the last four digits of its number), the dates it
  covers, the opening and closing balance, and every row with its date, description and amount (money in above
  zero, money out below). **The opening balance plus the rows has to equal the closing balance to the cent**, or
  the whole statement is refused and nothing is added; the refusal says by how much it's out. A statement that
  adds up goes in the way a dropped file does (`Importer.apply`): filed by your payee rules, matched to scheduled
  items, listed on the Import screen as "read by" the assistant. See "Statements an assistant read" below.
- `add_account`: one empty account, for one there's no statement to hand yet, such as a card the app knows only
  from its payments out of chequing: its name, its kind (chequing, savings, a credit card or a loan, as
  `add_statement` takes them), and optionally the last four digits of its number and its balance as of a day. No
  transaction is made. An account with that name, or of that kind ending in those digits, is named back and nothing
  changes. More than four digits is refused, so a whole card number is never kept. With a balance it's the
  account's own, as Update balance sets one (a card's or loan's is what's owed). With none, it shows zero and waits
  (`Account.waitingForBalance`): its first statement, or the first balance a dropped download gives, is its
  balance, whatever day that's as of. A balance set before then, with Update balance or `set_balance` (zero
  included), ends the wait, and the first-run setup never takes it for the empty account a new profile starts
  with. Later statements and downloads find it by its name or last four digits, like
  an account `add_statement` made. It isn't behind either switch, like `add_statement`: it adds something new and
  changes nothing that's there, and the banner's Undo takes it back. `get_setup_status` points to it while there
  are no accounts, and `add_statement` with no rows points to it when the account isn't in the app yet
  (`Sources/FinanceCore/AssistantAccount.swift`).
- `find_regular_items`: what repeats in the transactions and isn't scheduled yet (pay, rent, subscriptions, bills,
  regular transfers), from the same finder as the first-run setup's "What repeats" step (`RegularItems.find`).
  For each: a name, whether it's income, a bill or payment, or a transfer, the account, how often, how many times
  it was seen and when last, and whether that's enough to be sure (three times or more). Money moved out of an
  investment or a loan into a bank account is a transfer from there, once both statements are in. A code a card
  statement joins to the merchant's name ("STREAMBOX*K7Q2WZ4R1") is left out, so each charge is the same payee.
  It changes nothing.
  **It gives payees' names and how often, with neither switch on; amounts only when reading is on.** The `id`
  it gives each is made from the oldest transaction the item was found in (`AppData.foundID`), not the finder's
  own id, which can carry an amount: nothing can be read from it, and an item keeps it when another like it is
  scheduled.
- `schedule_regular_items`: makes found items into scheduled items: the ones named (by the id
  `find_regular_items` gave, or a name only one of them has), or every sure one with `everySureOne`. Each is tied
  to the transactions it was found in, so they aren't expected again (`AppData.schedule`). Once scheduled an item
  is no longer found, so it can't be scheduled twice. The answer names what was scheduled and how often, never
  how much. It isn't behind either switch, like `set_up_biller`; the banner's Undo takes it back, and each item
  can be changed or removed on the Scheduled screen. The assistant is told to show you the list and schedule
  only what you keep (`Sources/FinanceCore/AssistantRegular.swift`).
- `set_up_mortgage`: the mortgage, from its statement: what's owed and as of when, the rate, the regular payment
  and when it's made. Refused when the payment wouldn't cover its own interest. See "A mortgage from its
  statement" below.

### Reading (off until you turn it on)

Ten tools show an assistant your money. They're always listed, but each is refused, with a note of where the
switch is, until you turn on **Settings → AI assistants → Let assistants see balances, transactions and the budget**
(kept with the profile's data as `Settings.claudeReads`; the name is from when Claude was the only assistant). What
they return becomes part of your conversation with that assistant, so it goes wherever that conversation goes,
usually off your Mac. They change nothing. Settings and the privacy page list what each assistant looked at and
changed (`AssistantActivity`), never amounts or names.

- `get_balances`: every account's balance today, cash on hand, what's owed on cards and net worth; for each cash
  account its alert and its lowest point in the look-ahead window (the figure on Overview).
- `get_calendar`: a day, a week or any stretch up to 93 days, past or future (`from`, `through`), as the Calendar
  screen shows it: balances going in and coming out, everything recorded or expected, money in and out, spending by
  category, each day's cash, and days a cash account drops below its alert. Later than the usual forecast, it uses
  the 20-year one.
- `get_budget`: a month (`month`, yyyy-mm) as the Budget screen shows it: what's coming in, bills and fixed costs,
  what's set aside (savings transfers and pots for irregular costs), what's yours to spend day to day and how much of
  it is left, how spending is pacing, and what's budgeted, spent, still to come and left for each category, with the
  section the screen shows it in. Bills paid for a term are listed in `termBills`, each with its next due date, full
  amount and that amount spread over the months of the term (`monthlySetAside`); the forecast takes the full amount
  on the due date. It also says whether the cash flow forecast spends the budget's plan or the
  spending estimate.

- `get_transaction`: one recorded transaction by its `id`: account, amount, date, description, note, category,
  whether it came from a statement or was typed in, every line (number, name, category, quantity, unit, amount,
  catalogue item) and the receipt linked to it (`Sources/FinanceCore/AssistantTransaction.swift`).
- `get_retirement`: the retirement plan as the Retirement screen shows it, from the same forecast
  (`Sources/FinanceCore/AssistantRetirement.swift`): whether the money lasts to the age the plan runs to with the
  chosen returns and the other two (`onTrack`), what the plan is based on (age, when work ends, CPP, OAS, pensions,
  the accounts saved for retirement, the everyday account, selling the home, a partner) and each year to the end of
  the plan: spending, what comes in, tax, what's taken from savings and from which accounts, and all the money left.
  In today's dollars, except what goes in and out of each account until work ends, what each holds then as
  scheduled, and the home sale's price, costs and proceeds, which are as scheduled. No plan yet: it says so.
- `get_investments`: the investments as the Investments screen shows them, from the same engine
  (`Sources/FinanceCore/AssistantInvestments.swift`): the screen's summary (`total`), and for each linked Wealthsimple
  account and all of them together,
  what it's worth, what was put in, the growth, the return this year and over 12 months counting when money went in
  or out (`yourReturnPercent`) and leaving it out (`investmentsReturnPercent`), and fees a year; the Holdings mix,
  every holding with its units, worth, share and gain, managed portfolios and cash; and the note on a lot in one place
  (`aLotInOnePlace`, null when there's none). Percentages are rounded as the screen prints them. Nothing linked: it
  says so.
- `get_mortgage`: the mortgage as the Mortgage screen shows it, from the same forecast's schedule
  (`Sources/FinanceCore/AssistantMortgageRead.swift`): what's owed today and on the last balance, the rate, the term
  and renewal, the regular payment with its property tax part and how often it's made, the next 12 payments split into
  interest and principal, the payoff date with extras and with regular payments alone, the interest the extras save,
  what's owed at each year end, each extra payment (one-time or repeating: when, how much, those made and those to
  come) and next year's extras against the prepayment limit. No mortgage: it says so.
- `get_pay`: each job's pay as the Pay screen shows it, from the same coming pays and statements
  (`Sources/FinanceCore/AssistantPayRead.swift`): when pay comes and into which account, the gross a pay and a year,
  the next 10 pays with income tax, CPP or QPP, EI, other deductions and net, the newest statement line by line with
  its gross, what's taken off and net, what was deposited this year, and raises (recorded, expected each year, and
  the next one the forecast has). No job, or a job without statements: it says so.
- `get_spending`: where the money went, as the Where it went screen shows it, from the same count
  (`Sources/FinanceCore/AssistantSpending.swift`), for a month (`month`, yyyy-mm; this one when left out), a `year`,
  or a run of days (`from`, `through`), and for every account or one (`account`): money in, money out and what was
  left over, spending by category with the categories inside each, by payee and by catalogue item, and where money in
  came from. Each but the items is set against the period before (`compareWith`: `previous`, `yearEarlier` for the
  same month or dates a year earlier, or `nothing`). With `category`, that category's last 12 months too. The 50
  largest payees and items are listed; `leftOut` counts and adds up the rest. A period still to come, dates the wrong
  way round or an account it doesn't have is refused. Nothing recorded: it says so.
- `get_bills`: the bills as the Bills screen shows them, from the same figures
  (`Sources/FinanceCore/AssistantBills.swift`, `BillHistory.swift`). Without `biller`, every biller with a bill
  breakdown in short: what it meters, the last bill, the average of the last 12, the share that paid for use, the next
  payment (and whether it's estimated or a bill received) and the latest price changes. With `biller`, also its bills newest first
  (dates, total, lines, use on each meter and price per unit) and how the next one is estimated. The 13 newest are
  listed; `leftOut` counts and adds up the rest, and `through` reaches older ones. Where `get_calendar` says what's due
  on which day, this says what a bill was made of and what changed. A bill's note isn't given, and a run of six digits
  or more in a name comes back as "…", so an account or customer number stays in the app. A biller it doesn't have is
  refused, naming those it has. No billers: it says so.

They answer from the app's own forecast (`AssistantForecast`), so the figures are the ones on screen. Each
movement in `get_calendar` has an `id`, which the tools below take.

### Chores (off until you turn them on)

These tools make one change each, the same as the app's own button or editor (`Manual`, Scheduled's New item
and editor, the Budget's plan editor). Like the reading tools they're
always listed, but each is refused, changing nothing, until you turn on **Settings → AI assistants → Let assistants
make changes you ask for** (`Settings.claudeActs`). The two switches are separate: either can be on without the other.
Adding receipts, bills and pay statements needs neither.

While the first-run setup is on screen, Settings can't be reached, so the setup offers the same two switches under
"What your assistant may do", on its assistant screen. Both still start off. A refusal during
setup points there instead of to Settings.

They work with reading on or off: you name the thing ("I paid Telus"), and the answer says only what happened to
it. When what's meant isn't clear
(two items match, two transactions that day), nothing changes and the answer says what to add.

- `mark_paid`: records something expected (a bill, a card payment, a transfer, pay coming in) as having happened:
  "Mark as paid". By `id`, or by `name` (its next occurrence, an overdue one first) and optionally `due`. `amount`
  and `date` only when they differed from what was expected. Not interest or growth, and not the payroll RRSP
  contribution, which comes with the pay: the answer says to mark the pay itself.
- `skip_occurrence`: skips one occurrence of a recurring item, or puts it back with `restore`. Not an overdue one,
  not what the app works out itself (card payments, the mortgage), and not the payroll RRSP contribution.
- `categorize_transaction`: files a recorded transaction under a category, by `id` or by `payee`, `date` and, if
  needed, `amount`. One split into lines, or a move between accounts, is left alone. An imported one's payee also
  gets a rule for that whole description, last in the list, unless a rule already files it or **Make a rule when I pick a category for a payee**
  is off on Import (`AppData.learnRules`). Others waiting with exactly the same description are filed with it. The
  answer says when, and Undo takes it all back.
- `set_balance`: what an account shows now, like "Update balance". A debt is given as the amount owed.
- `add_scheduled_item`: a repeating payment, income or transfer (`kind`) with a fixed `amount`, `account`, a
  `category` (a payment's or income's; a transfer takes none) or a transfer's `toAccount`, `frequency` (weekly,
  biweekly, monthly, quarterly, semiannual, yearly, or twiceMonthly on `startDate`'s day and `secondDay`, 1–31 or
  `last`), `startDate`, and optionally `endDate`, `shift` (keep, before or after: what's done with a date on a
  weekend or holiday) with `calendar` (bank or payroll holidays), and `matchText`, the words that match its bank
  transactions on import (the name, without). Left out, `shift` and `calendar` are the Scheduled screen's defaults:
  the date is kept, and bank holidays count. The answer gives the next date, moved where the shift puts it. Refused
  when an item with that name is already scheduled, the category is income for a payment or the other way round, a
  transfer goes to its own account or has a category, `secondDay` is `startDate`'s day, or `calendar` is given for
  dates that are kept (`Sources/FinanceCore/AssistantSchedule.swift`, `AssistantScheduleWhen.swift`).
- `set_budget_plan`: a spending category's plan, as the Budget's plan editor sets it (`setPlan`, `setBudgetKind`):
  `amount` a month from `month` (yyyy-mm, this month without it) on, or for that month alone with `onlyThisMonth`;
  `showUnder` (dayToDay, setAside, fixed, or auto for where Financy puts it) moves it on the Budget. The answer says
  which months the plan covers and, like the editor, when Cash flow still spends the spending estimate, whose amount
  it gives only with reading on. Refused for an archived or income category, one planned by pay, the mortgage or its
  bills, a negative amount, and a month that's closed or past (`Sources/FinanceCore/AssistantBudget.swift`).
- `cover_overspending`: covers a day-to-day category that's over its plan, as the Budget's Cover it does (`cover`):
  `from` another category with room this month, or `nextMonth` (the same category's plan next month). By default it
  moves what it's over by, or what the source has left if that's less (`BudgetMonth.coverAmount`); that worked-out
  amount is in the answer only with reading on. Refused when the category isn't over, the source has nothing left or
  is the same, `amount` is more than either allows, the category isn't a day-to-day plan or isn't on the Budget, its
  plan comes from bills, pay or the mortgage (covering wouldn't change it), or the month is over or closed
  (`Sources/FinanceCore/AssistantBudget.swift`).
- `edit_scheduled_item`: changes a scheduled item by `name`, as the Scheduled screen's editor does: `newName`,
  `amount` (outright, or from `amountFrom` as a dated step; a yearly rise counts again from then), `frequency` with
  `startDate` (and `secondDay` for twiceMonthly), `startDate` alone, `secondDay` alone on an item already twice a
  month (the day it started on stays), `shift` and `calendar` as add_scheduled_item takes them, `endDate` (or `none`), `account`, a transfer's
  `toAccount`, `category`, `estimate`, `active` (false pauses it) and `matchText` (replaces its words). New dates and
  a new shift go through `changeSchedule`, so a payment
  already made this period stays paid, and the answer says what moved and the next date. Refused for what the app
  works out (card payments, the mortgage, the retirement plan), the amount of a job's pay, of an item worked out from
  its bills, of an as-needed or whole-balance transfer, or one set by month of the year; an income category on a
  payment or the other way round; a transfer to its own account; an end before the start. Nothing is deleted, and
  one-time items and new transfers aren't added here, nor is a payment turned into a transfer or income
  (`Sources/FinanceCore/AssistantEditSchedule.swift`).
- `record_raise`: a raise at a job that no pay statement shows yet, the Pay screen's "Record a raise": `from` (the day
  the new pay starts) with one of `gross` a pay, `annualSalary` (divided by the job's pays a year) or `percent` more
  than the pay before (below zero for a cut). `job` names the employer when there's more than one. A raise already
  recorded from that day is replaced, and the answer says so. `yearly` (percent, 0 for none) and `month` (1–12) set
  the raise expected each year (at most 20%), alone or in the same call. With reading off, a `percent` raise's answer
  leaves out the gross a pay, which would give away the pay before, and a `month` alone doesn't say the rate. Refused: a day a statement already covers, a gross of zero
  or more than $10 million a pay, the gross of a bonus on a statement from that day, and removing a raise
  (`Sources/FinanceCore/AssistantRaise.swift`).
- `record_transaction`: money that has already moved and isn't in a statement yet, as **Record a transaction…**
  saves it (`Manual.save`): `kind` (spending, income or transfer), `amount`, `account`, `toAccount` for a transfer,
  `date` (today if left out), `payee`, `note`, `category`, and `lines` for a split. When it fits something scheduled,
  it's matched as the sheet matches it: the answer names the item and says it's off the forecast. Refused for a date
  after today, the mortgage's account, an archived category, a transfer to the same account or with a category,
  lines adding up to more than the amount, and the same amount already recorded on that account that day unless
  `again` is true; that refusal names the one already there only with reading on
  (`Sources/FinanceCore/AssistantRecord.swift`).
- `close_budget_month`: closes a finished `month` (yyyy-mm, last month if left out) as the Budget's **Close** sheet does,
  from the same choices (`AppData.closeChoices`) and with `AppData.closeMonth`. `to` is `nextMonth`, a pot's name, or
  `Cushion`; "next month" is the first one after it that isn't closed. The app works out the leftover and the
  assistant never sends it; the answer gives it only with reading on. Without `to`, nothing changes and the answer
  lists the choices. Refused for a month that isn't over or is already closed, one that finished on plan, and a pot for
  an overspent month or any other choice the sheet wouldn't offer (`Sources/FinanceCore/AssistantClose.swift`).
- `update_mortgage`: changes the mortgage `set_up_mortgage` made, as the Mortgage screen does (`setMortgageBalance`,
  `setMortgagePayment`, `saveMortgageExtra`): after a renewal, `rate` with the `balance` and `asOf` it starts from (the
  app holds one rate), `termName` and `renewalDate`; a new `payment` from `paymentFrom` (the next payment day if left
  out; a payment a holiday moves earlier starts on the day it's made), with `propertyTax`; `prepaymentLimit`; and an
  `extra` schedule by name, added or changed in the fields given (`enabled` false switches it off). A balance is held
  as of the payment day before it and its account shows the same; the same balance again changes nothing. Recorded
  mortgage payments are split again afterwards. Refused for no mortgage, a rate without its balance, an `asOf` after
  today or older than the balance the app has, a rate outside 0.25–25%, a payment still to be made that doesn't cover
  its interest, a `paymentFrom` before the balance's date, an extra's start moved past the end it keeps, changing how
  often it's paid or the account it comes from, and deleting an extra. With reading off, the interest is told only
  when the assistant sent the balance, and a payment the app holds isn't named
  (`Sources/FinanceCore/AssistantMortgageUpdate.swift`).
- `edit_transaction`: fixes a recorded transaction, as **Edit…** saves it (`Manual.opened`, `Manual.save`), picked out
  like `categorize_transaction`. One typed in can take `newAmount`, `newDate` and `newAccount`, and is recorded again,
  so the answer gives its new id; one from a statement keeps the bank's amount, date and account. Either can take
  `newPayee`, `note`, and `transfer` true or false (for a typed-in one, `toAccount` where money that went out went, or
  `fromAccount` where money that came in came from). The category stays with
  `categorize_transaction`. Refused for nothing or more than one matching, a date after today, an amount of zero or
  less, a transfer to the same account, and making a transfer of one split into lines. With reading off the answer
  gives only the new values, not what it was (`Sources/FinanceCore/AssistantEdit.swift`).
- `update_transaction`: changes a recorded transaction by `id`: `description`, `note`, `category`, and its lines,
  all of them (`lines`) or some by number (`editLines`: rename, recategorize, quantity, unit, amount, or the catalogue
  `item` it links to). Lines whose amounts change must add up to the transaction's amount to the cent, or nothing
  changes. `account` and `date` only for one typed in, which is recorded again with a new id, and its receipt goes
  with it. The answer says what changed line by line, and keeps the id when it can.
- `delete_transaction`: deletes nothing itself. Financy asks you in its own window, above the screen like the switch
  questions (`AssistantConfirm`), whether to delete the transaction it names; **Delete** deletes it with Undo in the
  banner, **Keep** leaves it. A question no one answers goes after 15 minutes. A receipt matched to it waits again.
- `rename_item` (with `renameLines`, its lines take the new name), `merge_items`, `delete_item` (refused while lines
  use it, unless `reassignTo` names an item for them), `add_written_as` (taking the writing from another item, if one
  has it) and `remove_written_as` keep the item catalogue tidy, as the Items screen does
  (`Sources/FinanceCore/AssistantCatalog.swift`).
- `add_payee_rule`: the rule Import's **File all like this** makes (`AppData.addPayeeRule`): `contains`, one or more
  pieces of text of at least three letters, any of which matches ignoring capitals; `category`, or `transfer` true;
  and optionally `account`. It goes ahead of the other rules and files at once what's waiting for a category that it
  fits; the answer gives how many, without their payees. Refused for both `category` and `transfer` or neither, a
  category or account the app doesn't have, and a rule with the same text and account already there, whose filing
  the answer gives. No tool removes a rule (`Sources/FinanceCore/AssistantPayeeRule.swift`).
- `manage_category`: changes the category tree as Settings › Categories does. `action` `add` makes `category` (a
  name) inside `under`, or at the top level when `under` is left out or empty, with no plan
  (`AppData.addCategory`, as the Budget's add). `rename` gives `category` (a path) the new `name`. `move` puts
  `category`, with everything inside it, inside `under` or at the top level (`AppData.moveCategory`). What's filed
  under it stays with it. The screen's name check (`newCategoryProblem`) applies to all three; a rename or move leaves
  the category itself out (`renameCategoryProblem`, `moveCategoryProblem`). Refused for a category the app doesn't
  have or has archived, a name two share (give the path), a name already in that group, a name with › in it, more
  than three levels, a category moved inside itself or to where it already is, and a rename to the name it has.
  `merge` is refused with "Merging stays in Settings › Categories. Nothing was changed.", and archiving and deleting
  likewise (`Sources/FinanceCore/AssistantCategory.swift`).

Each shows in the app's banner with Undo. Several in a row from the same assistant count as one run: while its banner is
still up and nothing else has changed the data, Undo takes back all of them, and the banner says how many. Once
something else has changed the data, the banner stays but its Undo goes, so it can't take that back too.

### When a switch is off, the app asks

A call refused for want of either switch also puts a question at the top of Financy's window, in the banner's
place: who asked and what for ("Claude asked to see your balances"), what turning the switch on allows, and
**Turn On** or **Not Now** (`AssistantAsking` in `Sources/FinanceCore/AssistantAsk.swift`, shown by
`AssistantAsks`). The call itself is still refused, showing and changing nothing; its answer adds that Financy is
asking, so the assistant can tell you and try again once you've answered.

- **The question is the app's.** Only a click in Financy's own window answers it, and Turn On sets the same switch
  as Settings, for every assistant, which the question says. What it says the assistant wanted comes from the tool
  alone: nothing the assistant sent with the call is shown.
- **Once for each switch.** A newer call for the same switch takes the place of the one being asked about, where
  it is, so there are two questions at most and the other one doesn't move. One that isn't answered goes after 15 minutes, and one about a switch turned on
  some other way (Settings, the setup) goes at once.
- **Not Now** isn't asked again for an hour. A call refused in that time says you chose Not Now, and where the
  switch is.
- **Turn On** waits a second after the question appears or moves (when one above it is answered) before it can be
  clicked, so a click meant for what was there before can't turn the switch on. Once clicked, the banner says it's on, with Undo, which turns it off again.
- When Financy isn't the app in front, its Dock icon bounces once.

## Ready-made prompts

The server also offers prompts (MCP `prompts/list` and `prompts/get`): things to ask for by name, so nobody has to
remember a sentence. An AI app that supports them lists them where it lists what its connectors offer. Picking
one puts its text in the conversation as your own request, and you attach the documents it's about.

- **Set up Financy** (`set_up_financy`): works down `get_setup_status` with the statements, pay statements,
  bills and mortgage statement you attach, and asks which regular items to keep before scheduling any.
- **What's left to set up?** (`whats_left`): what's there and what's missing, with no amounts.
- **Add a bank or card statement**, **Add a pay statement**, **Add a bill**, **Add a receipt**: one document each.

They come from the running app with the tool list (`AssistantTools.prompts` in
`Sources/FinanceCore/AssistantPrompts.swift`) and are part of the same fingerprint, so a server an AI app
started before an update offers the new ones and says when they change. Each says what to do and in what order,
and leaves how to the tools' own descriptions: a prompt names only tools that exist, which a check holds it to.
None takes arguments, and none turns on reading or changes: those stay the switches in Settings.

## Connecting it

In the app: **Settings → AI assistants → Connect an Assistant…**, or the same button on the last step of the
first-run setup. The sheet has three parts.

- **Claude's desktop app**, with one click. The sheet shows the entry it will add to Claude's settings file
  (`~/Library/Application Support/Claude/claude_desktop_config.json`) and the file's path, and nothing is written
  until you click **Add to Claude's Settings**. Then quit Claude and open it again. What the click does
  (`AssistantConnect` in `Sources/FinanceCore/AssistantConnect.swift`):
  - The entry goes in at the head of the file's `mcpServers` list, in the file's own layout (its indent and line
    ends). No other character in the file changes, and that's checked before anything is written: read back,
    the file has to hold exactly what it held plus the entry, or it's left alone.
  - A copy of the file as it was is kept beside it, as `claude_desktop_config.before-financy-<date>.json`. A
    second change on the same day keeps the first copy. The copy and the new file can be read only by whoever
    could read the old one, from the moment they exist: a settings file can hold other servers' keys.
  - The file is Claude's, and Claude or an editor can save it at any moment. The new file is written beside the
    old one and takes its place only if the old one still reads as it did; otherwise the change is worked out
    again from what was saved. If the file has changed since the sheet showed it so that the change would be a
    different one (another name, another entry), nothing is written and the sheet shows the new one first. The
    sheet shows the entry under the name it will really get, `financy-2` when another server is already called
    `financy`.
  - An entry that starts Financy from somewhere else (an older copy, or the app under its old name, Finances) is
    pointed at this copy: its command changes, and its name and anything else it carries stay.
  - When an entry already starts this copy, the sheet says so and offers nothing to click.
  - A file that isn't sound JSON (a stray comma, a comment) is left alone, and the sheet gives the entry to add
    by hand. If Claude's folder isn't on the Mac, nothing is made there.
  - An app run from its disk image, or from where macOS first opens a download, is somewhere an assistant
    couldn't find it later, so the sheet asks you to move it to Applications first.
- **Claude Code**: the `claude mcp add` line for this copy, with a Copy button.
- **Another assistant**: the connector's path, with a Copy button.

The line at the foot of the sheet says when an assistant is connected (see above).

By hand, with the app in `/Applications` (`scripts/build-app.sh --install`):

Claude desktop app: Settings → Developer → Edit Config, then add to `claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "financy": { "command": "/Applications/Financy.app/Contents/MacOS/financy-mcp" }
  }
}
```

Claude Code:

```bash
claude mcp add financy --scope user -- /Applications/Financy.app/Contents/MacOS/financy-mcp
```

Any other app that can run a local (stdio) MCP server: give it the same command,
`/Applications/Financy.app/Contents/MacOS/financy-mcp`, with no arguments. Many read the same `mcpServers` block
as above from their own config file. An assistant that only runs in a browser, or only connects to MCP servers over
the internet, can't use it: the server has to be started on this Mac.

Set `FINANCES_DATA` (and `FINANCES_TODAY`) in the server's environment to work on a test copy; the server opens a
separate copy of the app on that file. A test copy never changes Claude's real settings file: its Connect button
works only on the file named in `FINANCES_CLAUDE_CONFIG`, and says so when that isn't set.

## Trying it by hand

```bash
echo '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_receipts","arguments":{}}}' | /Applications/Financy.app/Contents/MacOS/financy-mcp
```

## Statements an assistant read

`add_statement` is for the statements a bank only gives as a PDF or on paper. `ReadStatement` and
`AppData.addStatement` in `Sources/FinanceCore/AssistantStatement.swift`.

- **Which account.** The one with that name in the app, else the only account of that kind whose name or
  statement key ends in those four digits (the end of the number, not four digits inside a longer one). Two that
  fit is a refusal that names them, and so is a name two accounts share that the kind and digits don't settle. A
  name whose account ends in other digits goes by the digits, as the bank's file would, and is refused when they
  don't pick out one: "Visa" ending in 7788 is the Visa Infinite when the Visa ends in 5560. None is a new account, made
  with the statement's closing balance; the answer says so, and names the accounts that were there in case it
  should have been one of them. Only the last four digits are kept, whatever was sent.
- **The balance.** The closing balance becomes the account's balance as of the statement's last day, unless the
  app already has a balance from a later day, which is left alone. The account a new profile starts with, while
  nothing has used it, has no balance of its own: the first statement for it gives it one. A card's or loan's balances are sent as what's
  owed, the way the statement prints them.
- **Nothing twice.** A row is the same transaction as one already in the account when the date and amount are
  the same; the description isn't compared, because a PDF and a download word it differently. Two alike on a day
  count as two. So the same statement sent again adds nothing, one that overlaps the last adds only what's new,
  and it works in both directions: the bank's file dropped in after a statement was read skips the rows the
  assistant already added. The limit: a bank that dates a purchase one way on the PDF (the day you bought) and
  another in its download (the day it posted) will show that purchase twice. Delete the extra one, and
  use one source for that account from then on.
- **Entries you typed in.** The statement's row replaces one you typed in for the same amount within a week, as
  a dropped file's does. When the closing balance is the account's balance, that row no longer counts on top of
  it; an entry the statement doesn't mention still does.
- **Undo.** The banner's Undo takes back the whole statement: its transactions, the account if one was made, and
  the balance.
- It isn't behind either switch below. Like a receipt or a bill, it adds what you handed over and shows nothing
  back but counts.

## A mortgage from its statement

`set_up_mortgage` makes the mortgage the Mortgage screen shows, from what an assistant read off the lender's
yearly statement, a renewal letter or the mortgage's page on the bank's website. `ReadMortgage` and
`AppData.setUpMortgage` in `Sources/FinanceCore/AssistantMortgage.swift`. It is the only way to make one: the
Mortgage screen changes a mortgage that's there, and has nothing yet for starting one by hand.

- **What it takes.** What's owed and the day that's as of, the yearly rate in percent, fixed or variable, the
  regular payment (the whole amount leaving the bank account) and the part of it that's property tax, how often
  it's paid (monthly, twice a month, every two weeks, weekly) and the date of one payment. Optional: the account
  it's paid from, how the payment reads on that account's statement, the original amount, the term and its dates.
- **The guard.** A payment that doesn't cover its own interest at that rate and balance is refused, changing
  nothing: a figure was misread, or the payment is made more often than was said. A rate under 0.25% or over 25%
  is refused too (0.0429 sent for 4.29%). The answer then gives the month it's paid off and the next payment's
  interest and principal, to hold against the statement. That's a weaker guard than a bank statement's, which
  has to add up to the cent: a mortgage statement has no such sum on it.
- **The balance's date.** Interest is counted from a payment day (`MortgageConfig.balanceDate`), so a balance as
  of the 30th is held as of the last payment up to then. That's right as long as nothing else was paid in
  between.
- **A newer balance in the app.** When the mortgage's account already shows a newer balance than the
  statement's, the newer one is what's owed. It's dated from a payment day the same way, and held to the same
  guard before anything is changed. It's a balance the app had, not one the assistant sent, so with reading
  off the answer leaves out what's owed, the payoff month and the payment's split, and says the person sees
  them on the Mortgage screen. The app's own banner still shows it to you.
- **Its accounts.** The mortgage's own account is the mortgage account with that name, or the only one, and is
  made when there's none. The payment comes out of the bank account named, or the only chequing account;
  with two and none named it asks. During the first-run setup the empty account a new profile starts with
  doesn't count: the bank account's statement goes in first.
- **Not counted twice.** A scheduled item for the same amount, as often, from the same account is the mortgage
  payment found in the statements earlier: it's removed, and the mortgage's own payment takes its place
  (the answer and the banner name it). When the item and the tool both say how the payment reads on the
  statement, the wording has to agree, so rent of the same amount stays. Payments already in the statements for exactly that amount, near a day
  one was due, are tied to the mortgage and split into interest, principal and property tax, so
  `find_regular_items` no longer offers them. Without the payment's wording to go by, only one within three
  days of its date is taken.
- **One mortgage.** The app holds one. With one set up already the tool says so and changes nothing. A car loan
  or line of credit is an account like any other: `add_statement`, and its payment is found with the rest.
- **Undo.** The banner's Undo takes back all of it: the mortgage, its account if one was made, the scheduled
  item it replaced, and the ties.
- It isn't behind either switch. It adds what you handed over; what it says back is worked out from those
  figures, plus the names of the accounts and of any scheduled item it replaced. The one balance of the app's
  own it can meet, a newer one on the mortgage's account, is said back only when reading is on.

## Pay statements

- `add_pay_statement`: one pay statement from any province or territory, in English or French (employer, pay date,
  every item with its kind and amount, net pay, and the PDF). Earnings less deductions must equal the net pay.
  An earning printed negative (unpaid leave) keeps its sign and counts as one-time pay, so the salary ahead stays;
  a statement whose earnings come to nothing or less is refused.
  A Quebec statement's lines each have a kind: its two income taxes (federal and Quebec's) are both `incomeTax`,
  QPP is `cpp`, and QPIP is `qpip`, which is filed with EI and carried into the pays ahead at what it was. The first one links the pay to the recurring income item whose
  name is in the employer's (or the one named in `deposit`). The answer says whether the pay calculator agrees with the
  statement and what the next pay should be. The calculator starts from the year so far as the forecast has it (the
  statement's own year-to-date figures, or the pays before it), so a pay past the CPP and EI maximums agrees.
  The calculator has every province's and territory's tax but
  Quebec's (`Province.payChecks`): on a Quebec statement it compares nothing, and says so instead of calling the
  statement's figures wrong.
- `set_tax_details`: other income for the year, RRSP contributions outside payroll and the RRSP limit, for the Pay
  screen's year-end estimate.
