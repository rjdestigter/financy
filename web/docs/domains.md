# Domains

The code uses these words and no others for the same thing. A **household** is the root: it's opened, saved, backed up and
undone as one, and each part of it belongs to one domain.

| Domain | Decides | Its words |
|---|---|---|
| **Ledger** | What the household has, owes, earned and spent | account, category, entry, posting, known balance, opening, adjustment, move, row, statement, typed in, told, filed, to review, review choice |
| **Scheduling** | What's expected, and when | scheduled item, flow, schedule, occurrence, nominal date, turn, skipped, moved |
| **Calendar** | Which days are business days | province, holiday, day off, bank and payroll calendar |
| **Mortgage** | What's owed on the home, and when it's paid off | term, principal, interest, extra payment, payoff schedule |
| **Forecast** | What each account will have, day by day | forecast item, late, went through, short day, low point, set aside |
| **Billing** | What a bill says, which payment it's for, and what the next one is likely to be | biller, meter, reading, template, template line, bill, bill file, charge, estimate, term, renewal |
| **Regularity** | What repeats in what's recorded and isn't scheduled yet | regular item, steady words, sure, spoken for, everyday spending |
| **Budgeting** | What a category is meant to take | plan, placement, section, pot, budget book, pace, cover, close, carried over, cushion, day-to-day spending |
| **Importing** | How a bank's file becomes entries | statement, file row, bank link, import key, layout, doubt, placement, fingerprint, payee rule, learned rule, suggested name, bank's words, import record, cycle, late, quiet, download page |
| **Purchases** | What was on a receipt, and which payment it is of | catalogue item, receipt |
| **Payroll** | What a job's pays come to, before and after they're paid, and the year's tax on them | job, main job, pay, payday, pay statement, regular pay, one-time pay, salary, raise, recorded raise, withholding, pension contribution, insurance, what if, tax step, year end |
| **Retirement** | What life after work is meant to be like, and the government's rules on it | retirement plan, stop age, life expectancy, CPP, OAS, pension, partner, supplement, clawback, room, home sale, comfortable amount, drawdown |
| **Investments** | How what's at Wealthsimple has done, what it paid and cost, and what's held | held account, holding, history, put in, growth, your return, time-weighted return, managed portfolio, mix, in one place, typed cost, at least, split, aim, made of, guideline, uncharted (without a guideline), trade (one in mind, never placed), thing, trade limits, most in one, won't buy, uninvested, tax figures, sign-in, sync, feed, linked, through payroll |
| **Assistance** | What an AI assistant may do, and has done | may read, may change, activity, switch, question, presence |
| **Activity** | What became of a household's records, change by change | activity entry, action, doer, record, difference, fact, told, aside |

Each has its rules in a folder of its own in `src/contexts`.

```mermaid
flowchart TD
  Household --> Ledger & Scheduling & Mortgage & Importing & Purchases & Billing & Budgeting & Payroll & Retirement & Investments & Assistance
  Importing --> Ledger
  Purchases --> Ledger
  Mortgage --> Scheduling & Ledger & Calendar
  Budgeting --> Ledger
  Payroll --> Scheduling & Calendar
  Retirement --> Calendar & Ledger
  Forecast --> Budgeting & Mortgage & Retirement & Scheduling & Ledger & Calendar
  Scheduling --> Calendar
  Billing --> Scheduling & Calendar
  Regularity["Regularity (keeps nothing)"] --> Ledger & Scheduling & Calendar
  V5["Version 5 file"] -- "translated (anti-corruption layer)" --> Household
```

Forecast isn't part of the household: it's worked out from it, and never saved. Nor is Activity, which is kept apart from it: see
[The activity](#the-activity).

Every domain may use the shared kernel. A domain uses another only through its `index.ts`.

## Words that are easy to mix up

- **Your return / Investments.** Both say how a period went. Your return is what the person's money earned, so it counts when
  it went in. Investments (time-weighted) is what was held did, whenever money went in.
- **Growth / gain.** Growth is an account's worth less everything put in, less what was taken out. Gain is a holding's worth less
  what was paid for it.
- **Fee / cost.** A fee is charged to an account, and the sync sees it. A cost is all of what holding something takes: the fees, and what
  a fund takes out of its own price, which someone types. One that isn't whole is "at least" so much, never less than it is.
- **Mix / made of.** The mix is what's held by kind, where a fund is a fund. What it's made of looks inside: a split says how much of
  something is in stocks and in bonds, typed by someone or, for an all-in-one fund, what the fund aims for.
- **Sync / import.** An import reads a file someone gives. A sync asks Wealthsimple itself: it reads what the accounts there are
  worth, and what has happened in them (the feed). Both bring rows in the same way, so nothing comes in twice.
- **Linked.** An account at Wealthsimple is linked to one here when it keeps that one up to date. Those that aren't linked are
  still shown on Investments, and still count for the year's tax figures.
- **Sign-in / household.** The sign-in is kept by the computer, never in the household's file. The household holds only a mark
  that says which sign-in is its own.
- **Through payroll.** An RRSP at Wealthsimple whose deposits come off someone's pay. The pay statements have those in the tax
  already, so they aren't counted again.
- **Nominal date / actual day.** The nominal date is what the schedule gives, and is the payment's identity. The actual day is
  where it lands after weekends and holidays.
- **Entry / row.** An entry is what happened. A row is one account's side of it, as that account's bank shows it. A move
  between two accounts is one entry and two rows.
- **Known balance / balance.** A known balance is one a statement or the person gave for the end of a day. A balance is always
  added up from postings.
- **Running / goes on.** A schedule goes on until its last payment is behind it, also before its first. An item is running when it's active, has begun and goes on: only those count in "each month".
- **Carried.** What was dealt with (recorded, skipped, moved) goes along to the new dates when an item's schedule changes.
- **Group.** Accounts are listed in five groups, by kind. An account is moved within its group; the order is the household's, while the order
  of the groups and screens is a preference of the computer.
- **Group / section.** A section is one someone made in the sidebar and put accounts in. It's a preference of the computer too: the account's kind still
  says which group it's in, which is what totals elsewhere, Settings and assistants go by.
- **File row / entry.** A file row is a line of a bank's file. It becomes an entry only when it's new: its fingerprint (account, day, amount, words, and which
  one of its like it is) says whether it's here already.
- **Doubt.** What a file leaves open, such as which way its amounts go. A doubt is asked or refused, never guessed.
- **Template / estimate / bill.** A template says how a biller's bills are made up. An estimate is what a payment is likely to be by it. A bill is one that
  came: its payment is what it charged, and the template is worked out from it again.
- **Breakdown / estimate line.** A breakdown is how a utility's bills are made up: its meters and its lines. Working one out for a payment gives an estimate,
  which holds until the bill comes. It follows the bills until someone types a price or a month's use of their own.
- **Use / delivery and fees / tax.** What a bill paid for. Use is what the person can change by using less; a line the breakdown doesn't have is with the fees.
- **Balance / as of.** What's owed on the mortgage, and the last payment day it's known to hold from. Interest runs from that day, so a balance read later is
  held as of the payment before it.
- **Extra payment / limit.** An extra payment goes to principal alone, on a schedule of its own. The limit is how much of them the lender lets someone pay in
  a year; without one, the usual fifth of the original amount is what they're held against.
- **Payday / pay date.** A payday is the day a job's schedule gives. The pay date is the day it's paid, after weekends and holidays, or the one printed on
  its statement.
- **Pay / pay statement.** A pay is what a payday brings, worked out ahead or as it was. A pay statement is the proof of one, and takes the place of the
  worked-out pay.
- **Regular / one-time pay.** Regular pay is what comes again and sets the salary. A bonus or back pay is one-time: it's taxed, and never becomes the salary.
- **Yearly raise / recorded raise.** A yearly raise is what's expected each year, in a month. A recorded raise is one that's known, from a day, and takes the
  place of the yearly ones until then.
- **Term.** What's paid once for longer than a month, such as a year's insurance. Its bill is paid when the term starts, not after the day on it.
- **Late / quiet.** An account is late when its statements are older than they usually get (its cycle, and a bit more). A card nothing is owing or
  scheduled on is quiet instead: an old statement can't change its forecast.
- **Set up / draft / looked at.** Setting up makes a household from its statements. Until it's opened there's only a draft: the files and what was
  answered. The household is worked out from it anew after each change. A regular item is looked at once the person has had it in front of them.
- **Unsorted / unclear.** Money in with no category counts nowhere, since it may be pay or a refund: it's unsorted. A month that only looks over without
  it is unclear, and isn't called over.
- **Step.** One change that can be taken back, with what was being tried before it. Each starts where the one before it ended, so they go back one
  by one to exactly how it was. What the app does by itself is put before all of them, and stays.
- **Place / page.** A page is a screen, and for Cash flow whose it is. A place is a page with what was picked on it, such as a day. Back goes through
  places. How a page was set and scrolled is kept with the page, so it's found the same whichever way someone gets there.
- **Alike.** A payee's other transactions that are filed where one of them was, before someone filed that one elsewhere. Changing them too, and a rule
  for the ones to come, is offered and never done by itself.
- **Shortcut.** Somewhere to go that Find's words name: a category, an account, a month, a screen, a section of Settings or a scheduled item.
- **Usual category.** Where a payee's money went before, or else where money that way went lately. It's listed first, and not picked.
- **What follows.** What a change brings with it by itself, one with it and undone with it: receipts meet their payments, and a scheduled item with no
  category takes the one its payment was just filed under.
- **Everyday account.** The chequing account with the most transactions. It's the one the first forecast is about, and that cards are taken to be paid from.
- **Section / placement.** A category's section (day to day, set aside, bills and fixed) follows from its plan and payments. A placement is
  the person's own choice of one, and wins.
- **Plan / estimate.** A plan is what a category is meant to take in a month. A scheduled item can be a spending estimate, a guess at everyday
  spending: the forecast spends the plans in its place, and only what the plans don't cover of it as well.
- **Budget plan / retirement plan.** A budget plan is a category's month. The retirement plan is the household's one plan for life after work, and is
  what the Plan screen is about.
- **Play / question.** Playing the plan runs the forecast until money has to move and no scheduled transfer moves it. That's a question: which account
  gives or gets it. An answer is a scheduled transfer the app made, so there's no second list of answers.
- **As needed / fixed.** A transfer made as needed is as large as brings the everyday account to its comfortable amount. A fixed one is what was typed.
- **Gap.** A stretch of the plan in which an account that nothing asks about has too little, or more than it needs, and no transfer sees to it.
- **Trying / keeping.** A change that's tried on the plan is looked at in the household as it would be. It's saved once it's kept; putting it back leaves
  what else happened meanwhile.
- **Archive / merge / delete.** Archiving puts a category away from menus and the budget; what's filed under it stays. Merging files everything under
  another one, plans and rules included. Only what nothing uses can be deleted.
- **Holiday / day off.** A holiday belongs to a province. Whether banks close and whether pay is deposited on it is a day off for each of the two, and what
  the province usually has isn't written down until someone changes it.
- **Group / section of Settings.** A group is one page of Settings, and a section is a part of it that a link elsewhere can lead to.
- **Cover / close.** Covering moves room between categories, or from next month, while a month goes on. Closing decides once where a finished
  month's leftover goes.
- **Move / transfer.** A move is money that changed accounts. A transfer is a scheduled item that will make one.

## How a change is made

A command goes to its domain, which decides: `decide(state, command)` gives the events that carry it out, or a refusal in
words the person can read. `evolve(state, event)` is the state after one. Neither reads a clock nor makes an id; those come
in with the command. The household is replaced whole, so undoing is putting the one before back.

## The activity

Every change is an action with a name and its details (`HouseholdCommand`), and `change` is the one place where a household
and an action make the next household. That's what Redux calls a reducer. The activity stands beside it as middleware does:
`recordActivity` in `src/application/activity` sees the household before, the action and the household after, and writes an
entry with each record that's different, as it was and as it is. So an entry can be turned round or played again later.

The household's file is what counts, not the activity: it's kept apart, on one computer, for 12 months, and Financy works
the same without it. A part that's new in the household needs its line in `household-records.ts`; a test says so when it hasn't.
