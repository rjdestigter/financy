# The Financy MCP server

`financy-mcp` lets an AI assistant work in the Financy desktop app: add receipts, bills and statements, set up new billers,
and, once you allow it, look at your money and change what's recorded. It ships inside the app and speaks MCP over stdio, so
it works with Claude and with any other app that can run a local MCP server (see "Connecting it"). Nothing in the tools or
their answers assumes which assistant is on the other end. The browser version has no assistants: a page can't be started by
another program.

It only relays. It's a script the app's own program runs as plain Node, so there's nothing else to install
(`web/electron/connector.ts`). Each tool call goes to the running app, which runs it against its own data. They meet at a
local socket, `finances.sock` in Financy's own `household` folder, which only you can open. On Windows it's a named pipe, and
the connector has to send a key that's kept in `assistants.key` in that folder. If the app isn't running, the connector opens
it in the background first. So:

- The assistant's answer is what actually happened, after it's saved, and a mistake comes back straight away, while you're
  still talking.
- Each change shows in the app's banner with Undo, like a change of your own. The banner names the app that made it ("Claude
  marked Telus as paid"), from the name that app gave when it connected, or says "An assistant" when it gave none. The name
  is a label only: Financy can't check it, so the two switches below apply to every assistant you connect, not to one of them.
- Nothing is written anywhere but the household's file, and a copy of a bill's or pay statement's PDF when one is given.
- No tool pays anything or moves money: they change only what the app has recorded.

## Staying current

An AI app starts the connector once and keeps it running, even after Financy is updated underneath it. So the connector holds
nothing that can go stale (`web/src/infrastructure/connector/server.ts`):

- **The tool list comes from the app.** `tools/list`, the instructions and the prompts are asked of the running app; only
  when it isn't running does the connector offer the list built into it, without opening the app for that. Tool calls go to
  the app by name, so a connector started before an update still runs tools added since.
- **The AI app is told when the list changes.** Every answer from Financy carries a fingerprint of its list, and the
  connector checks it every 30 seconds (`FINANCES_MCP_WATCH`, in seconds; 0 turns it off). When it differs from what was
  given, the connector says so once, and an app that follows MCP asks for the list again.
- **Versions.** Each request carries the relay version (2). An older connector still works, but its answers end with a note
  to restart the AI app. If the request format ever has to change, older ones are refused with that advice instead of
  half-working (`web/src/application/assistant/relay.ts`).

To load a new connector after all, quit and reopen the AI app, or turn the Financy connector off and on in it.

## Knowing an assistant is connected

Settings › AI assistants, and the setup's assistant screen, say which assistants are connected ("Claude is connected.").
That's worked out from the connector checking in when the AI app starts it and every 30 seconds after; one counts as connected
until it has been quiet for 75 seconds. With `FINANCES_MCP_WATCH=0` an assistant shows as connected only for a minute or so
after each thing it does.

## Tools

What each takes and answers, and what it refuses, is in its description, which is what an assistant reads:
`web/src/application/assistant/tools`. The lists here are the app's own words, from `web/src/contexts/assistance/tools.ts`.

Every tool refuses, changing nothing, a date that doesn't exist and an amount past a billion dollars. When what's meant isn't
clear (two items or transactions fit), nothing changes and the answer says what to add. Account numbers in names are left out
of every answer.

### Always there

These need no switch. The first ones only look, and show names, counts and dates, and the totals of receipts and bills you've
added. The others add what you handed over, and answer without your balances.

| Tool | It can |
|---|---|
| `get_finance_context` | See the names of your accounts, categories and items, and each biller's rates and last bill |
| `get_setup_status` | See what's set up and what's still missing |
| `list_receipts` | See every receipt you've added, its total and the purchase it matched |
| `list_items` | See the items in your catalogue and how many lines each is on |
| `find_regular_items` | Find what repeats in your statements, with amounts only when it may see your money |
| `add_receipt` | Add a receipt |
| `remove_receipt` | Remove a receipt |
| `add_bill` | Add a bill |
| `set_up_biller` | Set up a bill that comes regularly |
| `add_pay_statement` | Add a pay statement |
| `set_tax_details` | Add details for the tax estimate, like RRSP contributions |
| `add_statement` | Add a bank or card statement |
| `add_account` | Add an account |
| `schedule_regular_items` | Schedule the regular payments and income you pick |
| `set_up_mortgage` | Set up your mortgage from its statement |

### Reading (off until you turn it on)

These show an assistant your money, from the app's own forecast, so the figures are the ones on screen. They're always listed,
but each is refused, with a note of where the switch is, until you turn on **Settings › AI assistants › Let assistants see
balances, transactions and the budget**. What they return becomes part of your conversation with that assistant, so it goes
wherever that conversation goes, usually off your computer. They change nothing.

| Tool | It can |
|---|---|
| `get_balances` | See your accounts' balances |
| `get_calendar` | See what happened or is expected on any day, week or month |
| `get_budget` | See a month's budget |
| `get_transaction` | See one transaction in full |
| `get_retirement` | See your retirement plan and its forecast |
| `get_investments` | See your investments and how they've done |
| `check_trade` | Check an idea for buying or selling against your own limits, your bills ahead and your contribution room |
| `get_mortgage` | See your mortgage and when it's paid off |
| `get_pay` | See your pay, pay days and pay statements |
| `get_spending` | See where your money went, by category, payee and item |
| `get_bills` | See your bills line by line, with your use and its price |

### Changes (off until you turn them on)

These make one change each, the same as the app's own button or editor, until then refused in the same way. Their switch is
**Settings › AI assistants › Let assistants make changes you ask for**. The two are separate: either can be on without the
other. With reading off, an answer leaves out every figure the assistant didn't send itself.

| Tool | It can |
|---|---|
| `mark_paid` | Mark things as paid |
| `skip_occurrence` | Skip a payment once |
| `categorize_transaction` | File transactions under a category |
| `set_balance` | Set balances |
| `add_scheduled_item` | Add scheduled payments and income |
| `edit_scheduled_item` | Change scheduled payments and income |
| `record_transaction` | Record transactions |
| `edit_transaction` | Correct transactions |
| `update_transaction` | Change a transaction's description, category and lines |
| `delete_transaction` | Ask you to delete a transaction |
| `rename_item` | Rename items in your catalogue |
| `merge_items` | Merge two items into one |
| `delete_item` | Delete items no line uses |
| `add_written_as` | Add how an item is written on receipts |
| `remove_written_as` | Remove how an item is written on receipts |
| `add_payee_rule` | Add rules that file a payee's transactions |
| `set_budget_plan` | Change what you plan to spend |
| `cover_overspending` | Cover overspending from another category |
| `close_budget_month` | Close budget months |
| `record_raise` | Record a raise |
| `update_mortgage` | Change your mortgage |
| `manage_category` | Add, rename or move categories |

Each shows in the app's banner with Undo. Several in a row from the same assistant count as one run: while its banner is still
up and nothing else has changed the data, Undo takes back all of them.

`delete_transaction` deletes nothing itself. Financy asks you in its own window whether to delete the transaction it names. A
question no one answers goes after 15 minutes.

**Settings › AI assistants** lists what each assistant looked at and changed, never with amounts or names.

### When a switch is off, the app asks

A call refused for want of either switch also puts a question at the top of Financy's window: who asked and what for ("Claude
asked to see your balances"), what turning the switch on allows, and **Turn On** or **Not Now**
(`web/src/contexts/assistance/asking.ts`). The call itself is still refused, showing and changing nothing; its answer adds
that Financy is asking, so the assistant can tell you and try again once you've answered.

- **The question is the app's.** Only a click in Financy's own window answers it, and it's about every assistant, which it
  says. What it says the assistant wanted comes from the tool alone: nothing the assistant sent with the call is shown.
- **Once for each switch.** A newer call for the same switch takes the older one's place, so there are two questions at
  most. One that isn't answered goes after 15 minutes, and one about a switch turned on some other way goes at once.
- **Not Now** isn't asked again for an hour. A call refused in that time says so, and where the switch is.
- When Financy isn't the app in front, its Dock icon bounces once, or its button in the taskbar flashes.

## Ready-made prompts

The connector also offers prompts (MCP `prompts/list` and `prompts/get`): things to ask for by name, so nobody has to remember
a sentence. Picking one puts its text in the conversation as your own request, and you attach the documents it's about.

- **Set up Financy** (`set_up_financy`): works down `get_setup_status` with the statements, pay statements, bills and
  mortgage statement you attach, and asks which regular items to keep before scheduling any.
- **What's left to set up?** (`whats_left`): what's there and what's missing, with no amounts.
- **Add a bank or card statement**, **Add a pay statement**, **Add a bill**, **Add a receipt**: one document each.

They're in `web/src/application/assistant/catalogue.ts`. None turns on reading or changes: those stay the switches in Settings.

## Connecting it

In the app: **Settings › AI assistants › Connect an Assistant…**, or the same button in the setup. The sheet has three parts.

- **Claude's desktop app**, with one click. The sheet shows the entry it will add to Claude's settings file
  (`claude_desktop_config.json`) and the file's path, and nothing is written until you click **Add to Claude's Settings**.
  Then quit Claude and open it again. What the click does (`web/src/infrastructure/connector/claude-settings.ts`):
  - The entry goes in the file's `mcpServers` list, and no other character in the file changes. That's checked before
    anything is written: read back, the file has to hold exactly what it held plus the entry, or it's left alone.
  - A copy of the file as it was is kept beside it, as `claude_desktop_config.before-financy-<date>.json`. A second change
    on the same day keeps the first copy. Only whoever could read the old file can read the copy and the new one: a settings
    file can hold other servers' keys.
  - The new file takes the old one's place only if the old one still reads as it did. If it changed since the sheet showed
    it, so that the change would be a different one, nothing is written and the sheet shows the new one first.
  - An entry that starts Financy from somewhere else (an older copy, or the old Mac app) is pointed at this copy, keeping its
    name and anything else it carries.
  - A file that isn't sound JSON is left alone, and the sheet gives the entry to add by hand.
  - An app run from its disk image, or as an AppImage, is somewhere an assistant couldn't find it later, so the sheet asks
    you to install it first.
- **Claude Code**: the `claude mcp add` line for this copy, with a Copy button.
- **Another assistant**: the entry for its settings, with a Copy button.

The entry differs by system and by where the app is, so copy it from the sheet. With the app in a Mac's Applications folder:

```json
{
  "mcpServers": {
    "financy": {
      "command": "/Applications/Financy Desktop.app/Contents/MacOS/Financy Desktop",
      "args": ["/Applications/Financy Desktop.app/Contents/Resources/app.asar/dist/electron/financy-mcp.js"],
      "env": { "ELECTRON_RUN_AS_NODE": "1" }
    }
  }
}
```

An assistant that only runs in a browser, or only connects to MCP servers over the internet, can't use it: the connector has to
be started on the same computer.

A test copy of the app (`FINANCY_FOLDER`, see [CONTRIBUTING.md](../CONTRIBUTING.md)) has a socket of its own in `household` inside that folder: set
the same `FINANCY_FOLDER` in the connector's environment to reach it. Its Connect button works only on the file named in
`FINANCES_CLAUDE_CONFIG`, never on Claude's real settings.

## Statements an assistant read

`add_statement` is for the statements a bank only gives as a PDF or on paper. **The opening balance plus the rows has to equal
the closing balance to the cent**, or the whole statement is refused and nothing is added; the refusal says by how much it's
out. One that adds up goes in the way a dropped file does: filed by your payee rules and matched to scheduled items.

- **Which account.** The one with that name in the app, else the only account of that kind whose name or
  statement key ends in those four digits (the end of the number, not four digits inside a longer one). Two that
  fit is a refusal that names them, and so is a name two accounts share that the kind and digits don't settle. A
  name whose account ends in other digits goes by the digits, as the bank's file would, and is refused when they
  don't pick out one: "Visa" ending in 7788 is the Visa Infinite when the Visa ends in 5560. None is a new account, made
  with the statement's closing balance; the answer says so, and names the accounts that were there in case it
  should have been one of them. Only the last four digits are kept, whatever was sent.
- **The balance.** The closing balance becomes the account's balance as of the statement's last day, unless the
  app already has a balance from a later day, which is left alone. A card's or loan's balances are sent as what's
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
- It isn't behind either switch. Like a receipt or a bill, it adds what you handed over and shows nothing
  back but counts.

## A mortgage from its statement

`set_up_mortgage` makes the mortgage the Mortgage screen shows, from what an assistant read off the lender's yearly statement, a
renewal letter or the mortgage's page on the bank's website.

- **What it takes.** What's owed and the day that's as of, the yearly rate in percent, fixed or variable, the
  regular payment (the whole amount leaving the bank account) and the part of it that's property tax, how often
  it's paid (monthly, twice a month, every two weeks, weekly) and the date of one payment. Optional: the account
  it's paid from, how the payment reads on that account's statement, the original amount, the term and its dates.
- **The guard.** A payment that doesn't cover its own interest at that rate and balance is refused, changing
  nothing: a figure was misread, or the payment is made more often than was said. A rate under 0.25% or over 25%
  is refused too (0.0429 sent for 4.29%). The answer then gives the month it's paid off and the next payment's
  interest and principal, to hold against the statement. That's a weaker guard than a bank statement's, which
  has to add up to the cent: a mortgage statement has no such sum on it.
- **The balance's date.** Interest is counted from a payment day, so a balance as
  of the 30th is held as of the last payment up to then. That's right as long as nothing else was paid in
  between.
- **A newer balance in the app.** When the mortgage's account already shows a newer balance than the
  statement's, the newer one is what's owed. It's dated from a payment day the same way, and held to the same
  guard before anything is changed. It's a balance the app had, not one the assistant sent, so with reading
  off the answer leaves out what's owed, the payoff month and the payment's split, and says the person sees
  them on the Mortgage screen. The app's own banner still shows it to you.
- **Its accounts.** The mortgage's own account is the mortgage account with that name, or the only one, and is
  made when there's none. The payment comes out of the bank account named, or the only chequing account;
  with two and none named it asks. With no bank account yet, that account's statement goes in first.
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

`add_pay_statement` takes one pay statement from any province or territory, in English or French. Earnings less deductions must
equal the net pay. The first one links the pay to the scheduled income whose name is in the employer's, or the one named in
`deposit`. The answer says whether the pay calculator agrees with the statement and what the next pay should be. For a
Quebec statement only QPP and EI are compared: Quebec's own income tax and QPIP aren't worked out, and the answer says so.
