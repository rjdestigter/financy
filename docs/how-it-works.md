# How Financy works

Notes for people working on the code: where each part lives, how the data is kept, and how the forecast, pay and
retirement plan are worked out. To build the app and run its checks, see [CONTRIBUTING.md](../CONTRIBUTING.md).
Paths are from the repository's top folder.

## Layout

- `Sources/FinanceCore`: the engine, with no UI.
  - `Day`: calendar dates with no time zones.
  - `Holidays`: each province's and territory's holidays (`Province`, picked in Settings), tracked separately
    for banks and payroll.
  - `ScheduleEngine`: recurring dates, including moves off weekends and holidays.
  - `Mortgage`: interest accrued daily with semi-annual compounding, charged on each payment date.
  - `Projection`: daily balances for every account. Credit cards are paid according to each card's habit setting.
    Savings earn interest, investments their expected return, and assets (a home, a car) change by their
    expected yearly rate, which can be negative. Mortgage payments stop at payoff (the property
    tax carries on) and loan payments stop once the loan is repaid, so the Plan screen and the 5, 10 and 20 year ranges in Cash flow stay sensible.
  - `BalancesToday`: an account's balance today, as the screens and the assistant's tools show it (`AppData.balanceToday`), and cash on hand, what's owed on cards and net worth, added up from it.
  - `Snapshot` (`SnapshotEngine`, `PeriodSnapshot`): a day, week or month at a glance, for the Calendar screen. Every
    account's balance at the start and end: days before today are worked back from the last known balance through the
    recorded transactions (unknown before an account's history starts; approximate for investments and assets, whose
    value also moves on its own; the mortgage follows its schedule). Today and later come from the forecast (the
    regular one for the next year, then the 20-year one). It lists what happened or is expected (a transfer typed in
    by hand shows once), money in and out (not counting transfers or investment growth), spending by top-level
    category, each day's cash on hand, and any cash account dipping below its alert or zero.
  - `CashFlowLedger`: one account on the Cash flow screen: its rows (what's recorded, then what's expected, with skipped
    items listed but not counted), each month's totals, and the totals at the top.
    `ledgerPast(in:…filter:)` lists what's recorded in one account or all of them, kept to a `LedgerFilter` (category,
    payee, money in or out). Across accounts a transfer is one row, on the side the money left: its two sides are the
    ones typed in together, or those `RegularItems.pairs` finds. A category keeps only its own lines of a split
    transaction, so a month adds up to what Where it went says. The forecast takes no filter.
  - `Import`: reads OFX and QFX statements from any bank (`OFX`), and CSV exports. It skips duplicates, applies payee rules and matches transactions to scheduled items.
    A file with no headings that names no account goes to the account that already has some of its rows or, when none
    has, to the only one such files have come into with no days in common (`AppData.accountForUnnamed`). When it could
    be for two, it's refused; the setup makes it an account of its own, which can be changed there.
  - `StatementPlacement`: whose a bank file's rows are when it doesn't name its account: more of an account that's already
    here, or another account at the same bank. The first-run setup (`SetupDraft`) goes by it.
  - `ManualEdit`: the transaction sheet's rules: what it opens with (`Manual.opened`) and what saving it changes
    (`Manual.save`). An imported transaction changes only in how it's filed. One typed in is recorded again, with the time
    it was first recorded, and a loan payment keeps its category while it still goes to the same account.
  - `PayeeRules`: the Import screen's **File all like this…** and **Re-apply to uncategorized**, which file what's waiting for a category by payee rule.
    A rule matches part of a description, or all of it (`PayeeRule.whole`, "is exactly" on Import): rules made from a
    payee's bank words, learned or suggested, match all of it. An older app drops the field, and reads them as part.
  - `Categories`: the category tree (up to three levels, `parentID`), with add, move, merge, archive and delete, and
    the migration from version 1's group names. The app files mortgage payments and interest by `role`, not by name.
  - `Budget`: monthly planned, spent and still-scheduled amounts. A category's planned amount is its own budget plus
    the budgets of the categories inside it.
    A category bills are filed under (Enmax › Electricity, say) is planned from the bills paid that month instead:
    the bill once it's in, otherwise the estimate (`AppData.billPlan`). A payment you skipped isn't in it.
    Mortgage › Interest, Principal and Property tax are planned the same way, from each month's payment (`AppData.mortgagePlan`).
    Each category sits in one of three sections (`BudgetKind`, worked out by `AppData.budgetKind` unless you move it):
    bills and fixed costs (planned from bills, the mortgage, your pay, or regular scheduled payments that make up three
    quarters or more of its plan, or any at all with no plan), set aside (irregular categories), or day to day. A past
    month judges that on the plan in place then (`standingPlan`), so a later plan doesn't move it; this month and later
    judge it on today's plan. A plan for one month alone doesn't count. A kept section (`Category.budgetKind`, set by
    moving it or by `setBasePlan` below) is one setting for every month, so it can still move a past month (#178).
    A plan set on a day-to-day category keeps it
    there, though what's scheduled in it now makes up most of the plan (`AppData.setBasePlan`). Settings › Categories'
    **Monthly budget** sets it the same way, from this month on (`AppData.setMonthlyBudget`). The Budget screen's
    **Add a category** adds one with its plan as one change (`AppData.addCategory(_:under:plan:from:)`), through
    `setBasePlan` from that month on, and refuses an empty name or one already in that group (`newCategoryProblem`). Scheduled transfers from chequing into savings
    or investments are set aside too, whatever they're filed under. What's coming in, less fixed costs and what's set
    aside, is yours to spend (`BudgetMonth.yoursToSpend`); what's left of it after day-to-day spending, including
    spending and scheduled payments with no category yet, is the Budget screen's big number.
  - `BudgetBook` and `BudgetInsights`: covering overspending and closing a month move money between plans, months and
    pots as adjustments that add up to nothing (`AppData.cover`, `AppData.closeMonth`). A closed month stays on plan:
    whatever changes in it after it closed, a late purchase or refund, moves on to the month after it, and on through
    closed months to the first one still open (`BudgetMonth.sinceClosing`, worked out each time, never saved). The closed
    month's record stays as it was, and its hero says what changed since and that it went to the month after (#229). Closing
    sends "next month" money to the first month after it that isn't closed, and the Close sheet names that month, so a
    month closed after a later one still reaches a month you can spend from (`AppData.firstOpenMonth`, #230).
    A pot's balance is everything
    set aside in an irregular category since it started, less what's been spent from it, and it says when it won't
    reach its next scheduled payment, counting one due today or overdue (#207). A set-aside category with nothing
    inside it holds a pot even with no plan and nothing spent, at $0, so it shows to be planned (#384).
    The Budget screen is one list, a section for each kind, in this order: Day to day, Not in your budget, Set aside,
    Bills and fixed (#384). "Yours to spend" and what's left belong to Day to day alone, and no row adds the sections
    up. Bills and fixed lists categories (`BudgetEngine.fixedRows`), a heading you moved there too, each with what's
    paid and what's to come: together the larger of its plan and its payments, so the rows add up to `BudgetMonth.fixed`. A
    bill that came in over its estimate is flagged on the row of the category it's filed under
    (`BillOverrun.categoryID`). Set aside lists transfers into savings, then each pot with this month's plan and its
    balance. `BudgetEngine.pace` compares day-to-day
    spending with an even pace through the month, `history` and `suggestions` plan from past full months, never the
    month today is in (#208), and `unfiled` offers last time's category for a payee.
    A plan for one month only is kept in `Category.monthPlans`. **Clear my budget…** on the Budget is
    `AppData.clearDayToDayPlans`: every day-to-day category with a plan this month or later (`dayToDayPlans`) is set
    to nothing from this month on, months planned on their own included (`replacePlans`, which `BudgetEngine.apply`
    uses too), so the forecast goes back to the spending estimates. Past months keep their plans through
    `planHistory`. A category that a regular payment would move to Bills and fixed once its plan is nothing stays day
    to day, as `setBasePlan` keeps it. Nothing else changes: not categories, transactions, scheduled items, bills,
    set-asides or `Settings.budgetAccountID`, nor the budget book, whose adjustments add up to nothing across months
    and some belong to closed months, so a plan covering moved money into this month keeps that much. It's one change,
    so the banner's Undo puts every plan back. Before you clear, the Budget says what the forecast will spend
    instead (`BudgetEngine.afterClearing`, on a cleared copy): what covering left on the plans, the estimates the
    plans stood in for, or nothing, when no estimate with no category or a day-to-day one is running.
    A day-to-day category with no plan of its own this month (`BudgetNode.isPlanned`: no plan from this month or
    before, no month planned on its own, nothing moved in by covering) and none above it to share is "not in your
    budget". There's no flag for it: `BudgetMonth.envelopes` holds every plan, `inBudget` the ones the list shows, and
    `notInBudget` the categories in the rest, which the Budget lists in a section of their own, the ones with nothing
    this month behind a link. Their spending still
    counts against what's left, as spending with no category does. A month planned at $0 on purpose keeps its row,
    and doesn't share the plan above it. **Remove from budget** in the plan popover is
    `AppData.removeFromBudget`, which is `replacePlans` to nothing from that month on, as Build and Clear my budget
    plan, so after a clear every day-to-day category is under Not in your budget. **Add to budget** and **Give it its
    own plan** set a plan through `setPlan`. The popover's line about the forecast compares the plans with
    `BudgetEngine.spendingEstimate`, the estimates they stand in for.
  - `BudgetForecast`: once this month has day-to-day plans, the forecast spends them in place of the repeating
    spending estimates on Scheduled (`BudgetEngine.estimatesReplaced` works out which, and `Projection.budgetSpending`
    says which it stands in for): repeating ones running today, with no category or a day-to-day one. One-time
    estimates, ones on a few set dates, ones that start later and ones filed under Bills or Set aside stay in the
    forecast. So does a bill whose amount varies (`RecurringRule.amountVaries`), which is a bill and
    not an estimate. Any repeating expense still forecast on top of the plans that looks like day-to-day spending (an
    estimate, or with no category or a day-to-day one) is listed in `BudgetSpending.countedOnTop` with the tests it
    fails (`CountedOnTop`: not an estimate, filed under a category that isn't day to day, starts later), and Scheduled
    says why on its row. One filed under a day-to-day plan is spent out of that plan, so it's listed only when it comes
    to more than the plan by itself. A bill with no category whose lines are all filed under bills isn't listed, nor
    is one that has ended with a last payment still to come. `AppData.letBudgetPlan` makes the change that lets the plans replace it;
    `RecurringRule.keptWithBudget` is "Keep both", which stops it being listed. It spends
    what each plan has left this month, then each later month's plan less what's scheduled in its categories, a week
    at a time and dated the first day of each week, as "Budget: day to day", so it isn't taken for an estimate with a
    name like the demo's "Day-to-day spending". It comes out of the account chosen under **Spend from** on the Budget
    (`Settings.budgetAccountID`). Until one is chosen, or once the chosen one is deleted,
    `BudgetEngine.spendingAccount` picks: the account on the largest estimate the plans replace, otherwise the first
    chequing account. So deleting or pausing that estimate moves Financy's pick, but never an account you chose.
    While a month's plans come to less than the estimates they replace, a month, the forecast also spends the
    difference, on its own "Not planned yet" line, less what's spent or scheduled day to day outside the plans that month, so the
    month comes to the estimate (each estimate valued on the first of the month, grown as it's set to rise, and not
    counting transfers into savings). Lowering or pausing the estimate is how you say the plans are the whole story. A
    later month with no plan of its own spends the estimates themselves, as it will once it comes and still has none;
    one planned at nothing on purpose (`Category.monthPlans`) spends nothing. When the Budget says you're ahead of
    pace, the rest of this month is spent at your pace instead, if that's more. Plans a year out and more rise with
    inflation. `BudgetEngine.cashCheck` compares chequing's lowest point with its
    low-balance alert and works out how much less to plan this month to stay above it (planning less can't take off
    what's not planned yet, so then it says that instead), and `planEffect` shows what a plan you're typing does to
    the lowest point.
  - `MortgageSplitter`: each regular mortgage payment, once it's recorded (marked paid, recorded automatically or imported),
    is split into Interest, Principal and Property tax lines (`AppData.splitMortgagePayments`). The split comes from
    the bank's own numbers when the mortgage statement shows the balance before and after the payment. Otherwise
    it comes from the Mortgage screen's schedule for later payments, or is worked back from the last known balance
    for earlier ones. The mortgage account's side of a payment isn't counted in the budget, and nor is the receiving
    side of a transfer you type in.
  - `Payroll` (pay statements): each statement is kept on its job (`AppData.payroll` for the main one,
    `AppData.otherJobs` for the rest; `AppData.jobs` is all of them) with its PDF, and its deposit is split
    into gross pay (Salary) and what came off it (Payroll deductions › Income tax, CPP, EI, RRSP, Benefit premiums).
    `PayrollEngine` works out future pays the CRA way (T4127 option 1, for the household's province) with
    each year's tables (`PayrollTables`, 2026 and 2027, with each province's in `ProvincialTables`): CPP, CPP2 and EI until their yearly maximums, then income tax with credits that
    hold once they're reached. The employer's RRSP match is a taxable benefit and an RRSP contribution, so it comes off
    taxable income. A statement's year-to-date figures set where the year stands. A statement between pay
    days (a bonus on its own, back pay) counts in the year and the budget (`allPays(of:through:)`), but isn't one of
    the scheduled pays (`pays(of:through:)`). The salary and RRSP rates come from the newest statement's regular pay:
    a line named as a bonus or back pay, in English or French, is one-time (`PayItem.isOneTimePay`) and isn't forecast
    again, and so is a negative earning (unpaid leave): it lowers that statement's gross, not the salary. Any other
    name is regular pay. Checked against the 20 statements
    of 2026: tax, CPP, CPP2 and EI to the cent on 16, within a cent on the rest. A coming pay on the Pay screen
    opens as a projected pay stub (`AppData.payWorking(of:scheduled:)`, a `ForecastWorking`, found by the day the pay is scheduled for): the same pass as
    `pays(of:through:)` with each line's working kept (`StatutoryWorking`), so it's always the row's pay. It's told plainly
    (`AppData.payStory(of:scheduled:)`, a `PayStory`): what changed from the pay before, line by line so it adds up to the cent; where each
    dollar goes; the year's taxable income as steps of tax a dollar, sampled from the same formula so the steps' tax is the year's; and the
    year's pays, with when CPP, CPP2 and EI finish. The steps zoom and say each step's range, rate and tax, and a
    what-if (`PayStory.whatIf`) shows what more RRSP or a raise would do to the year: more RRSP off taxable income at
    the same credits, a raise with the CPP, CPP2 and EI it brings (`yearCPPAndEI`, up to each maximum) and the credits
    for them, and the RRSP and match it puts in at the pay's rates. The worksheet with every line's sum is behind "Show the math"; CPP, CPP2 and EI each get
    theirs in plain words (`PayStory.contribution`): what counts, CPP's base and enhanced parts, the pay that takes only
    what was left of a maximum and the ones after it that take none, and the year against its maximum, statements and
    forecasts apart. A raise you know of is
    recorded on Pay (`PayrollProfile.recordRaise(from:gross:)`, a `SalaryStep` after the newest statement, listed by `raises`): pays from
    its day get its gross, the expected yearly raise waits until it and goes on from it, and a statement from on or after its day takes
    over (`replacedRaise` says so when it's at another pay). The pay deposit's recurring item
    follows the forecast in the projection and matching, and the payroll categories are planned from it on the
    Budget screen. `taxEstimate(year:)` gives the year's tax against what's withheld, for the Pay screen, across every
    job: each employer withholds and takes CPP and EI as if it were your only job, so the estimate shows what's owing
    and refunds CPP, CPP2 and EI paid past the year's maximums. A job without statements is worked out from its gross
    a pay (`SalaryStep`, in today's dollars) and pays a year; a statement filed for it takes over, the way it does for
    the main job. A job that starts later pays the gross you set when it starts, with raises only after that, and
    the Pay screen shows its taxes from the year it starts. Statements go to the job whose employer or deposit item
    they name (`filePayStatement`).
    A split transaction counts each line (`LineItem`) under its own category; what the lines don't cover stays under
    the transaction's category (`Transaction.allocations`). `BudgetEngine.entries` lists what's behind a budget row,
    and `fixedPayments` puts those of the fixed categories together, one row for each payment.
  - `Bills`: utility bills. A recurring item can have a bill template: meters (kWh, GJ, m³) with typical use for
    each month, and lines worked out per unit, per day, both, the same each bill, or as a tax on the other lines,
    optionally ending on a date (a promotion). The bills you receive are kept on the item. The payment a bill is
    due on uses the bill's exact amount and lines; later payments are estimated from the template. While the
    template follows its bills, every new bill refits it: the latest bill's prices, a least-squares fit for
    daily-plus-usage charges, and use averaged by the month it's paid (gaps filled from the months either side).
    A statement payment that matches a received bill takes its lines. A bill added after its payment was recorded
    updates that payment: its lines, and its amount too when the app recorded it from the estimate. The Bills screen shows the history and
    price changes, and lets you edit the template.
  - `Catalog`: the things you buy. Each item has a name, a category, a unit and the other ways it's written on
    receipts; a line on a split transaction links to an item (`LineItem.itemID`) when its name matches, ignoring
    case and punctuation. That gives each item a purchase history and a price per unit over time. A line that brings
    money back is a return (`Purchase.isReturn`): it isn't counted as a purchase or a price, and it comes off what
    was spent. Items can be merged (one product under two names) or deleted (their lines stay).
  - `ItemList`: which items the Items screen lists, and in what order. Search and category (or No category) both have to
    match; the order is most recently bought, most spent in the period, or biggest price change, where a drop ranks
    with a rise of the same size and items bought only once are last.
  - `Receipts`: reads receipt files (`docs/receipt-format.md`, example in `docs/example-receipt.json`). A receipt's
    products join the catalogue at once (discounts and taxes don't). It's matched to the card or bank transaction
    with the same amount, from the day before to five days after; the store's name or the card's last four digits
    settle a tie. A matched transaction is split into the receipt's lines. A receipt with no transaction yet waits
    and is matched when the statement is imported, or can be recorded as paid in cash.
  - `BillFiles`: reads bill files (`docs/bill-format.md`) and files each on its recurring item, linking lines to
    the template by name.
  - `Assistant`: the tools an AI assistant uses (receipts, bills, setting up a biller), run by the app against its own
    data, and `BillDocuments`, the copies of bills' PDFs in Documents/ beside the data file.
  - `AssistantRead`: the tools that show an assistant balances, a day or week, and the budget. Off until you turn
    on Settings → AI assistants (`Settings.claudeReads`); they answer from the app's own forecast and change nothing.
  - `AssistantAct`: the chores an assistant can do (mark as paid, skip, file under a category, set a balance), each
    through `Manual`, the same code as the app's own buttons. Off until you turn on Settings → AI assistants
    (`Settings.claudeActs`).
  - `AssistantAsk`: which switch a refused tool needed, and the app's question about it (`AssistantAsking`): the
    person is asked in Financy's window whether to turn it on, once for each switch, and not again for an hour after
    Not Now.
  - `AssistantStatement`: `add_statement`, a bank or card statement an assistant read from a PDF. Refused unless the
    opening balance plus its rows equals the closing balance; then it goes through `Importer.apply` like a dropped
    file, and neither it nor a later download of the same account adds a transaction twice.
  - `AssistantAccount`: `add_account`, an empty account for one with no statement to hand. Without a balance it
    waits for its first statement or download to give it one (`Account.waitingForBalance`).
  - `AssistantRegular`: `find_regular_items` and `schedule_regular_items`, the setup's "What repeats" step for an
    assistant: what repeats in the statements, then the ones the person keeps made into scheduled items.
  - `AssistantMortgage`: `set_up_mortgage`, the mortgage from its statement: what's owed, the rate, the payment
    and when it's made. Refused when the payment wouldn't cover its own interest. It replaces a scheduled item
    that was the same payment and ties the payments already in the statements to the mortgage.
  - `SetupChecklist`: what the first-run setup lists when an assistant is doing the setup (`SetupAssistant` is its
    screen): each part of the household as done, waiting for the person's OK, or not there yet, in words for the
    person. `SetupStatus` covers the same ground in words for the assistant.
  - `AssistantPrompts`: the ready-made prompts the connector offers by name ("Set up Financy", "Add a pay
    statement"): what to ask an assistant for, in step with the tools they name.
  - `AssistantConnect`: adds the entry that starts financy-mcp to an AI app's settings file (Claude's desktop app),
    in the file's own layout and changing nothing else, after the app has shown it. `ConnectView` is its sheet.
  - `AssistantSocket`: the local socket (finances.sock beside the data file) the app listens on for financy-mcp.
    `AssistantRelay` is what goes over it: the app's tool list (with a fingerprint, so the connector can tell
    the AI app when it changes) and tool calls, each carrying the relay version and the AI app's name.
    `AssistantClient` tidies that name for the banner ("Claude marked…", or "An assistant…" when none is given).
  - `AssistantActivity`: the saved history of what assistants looked at and changed (`AppData.assistantActivity`):
    who, which tool and when, with no words of its own, so no amount or name is kept. The latest 200 are kept, and
    looks within five minutes are one entry. `Store` keeps it out of `data`, so Undo never takes it back.
  - `Inbox`: the folder beside the data file that older connectors used; the app still imports from it.
  - `FieldNumber`: numbers in the app's fields, shown in the Mac's number format and read back in it (`45,90` in French
    Canada). Files keep their own format whatever the Mac's, so the importers don't use it.
  - `DataUndo`: the way back for an Undo that puts all the data back (`Store.notify(_:undoingTo:)`), and whether it's
    still safe: the banner offers it only until something else changes the data.
  - `Seed`: the empty file a new profile starts from.
- `Sources/Financy`: the SwiftUI app, one file per screen. `DesignSystem.swift` holds the colours (light and
  dark), type scale, spacing and shared pieces such as rows, fields and money text; screens use only those.
- `Sources/FinancyMCP`: `financy-mcp`, the MCP server that relays an AI assistant's tool calls (Claude's, or any other MCP app's) to the app, opening it if needed
  (`docs/mcp.md`). The build script copies it into the app.
- `Tests/EngineChecks`: the checks, as a runnable program, because Swift Testing's macros aren't in the Command Line Tools.

## Data

Everything is saved in one file, `~/Library/Application Support/Finances/finances.json`, and the previous
version is kept as `finances.backup.json`. Nothing connects to a bank, except Wealthsimple once you sign in (below).

A data file the app can't read, or one a newer Financy saved (a `version` above `AppData.currentVersion`), is
refused (`DataFileRefusal`). The app shows why in place of its screens (`RefusedFileView`) and never saves over that
file or its backup until it's opened again: `DataFile` remembers the refusal for the run (`RefusedFiles`), whichever
way a save comes. The Inbox, the Wealthsimple sync and recording due items don't start, and an assistant's tool calls
are answered with the reason.

A data file saved somewhere else since the app read or wrote it (another Mac, or a phone, on a shared folder) isn't
saved over either. `DataFile` keeps the bytes it last read or wrote and reads the file again before each save; when they
differ, what it was given goes to a new file beside it, `finances (copy 2026-12-07 19.42).json` (numbered when that's
taken, never written over a file), and `save` throws `ChangedElsewhere`. The file and its backup stay as they were. The
app then opens the file, drops Undo (it would put the old data back over those changes) and says where the copy is.
When nothing is waiting to be saved, it opens the file again by itself once it's changed, when the app comes to the
front and every few seconds while it's there. A `DataFile` that hasn't read the file (Export a Copy) saves as before.

How balances work: each account has a known balance as of a date (from a statement with a running balance, or
set by hand with Update balance). The recorded balance today is that plus every transaction dated after it, plus any entry
typed in after the balance was set and dated up to a week before it (older ones were already in that balance). The
screens and the assistant's tools show the forecast's balance at the end of today, which also counts what's still
expected today; an account the forecast doesn't cover shows the recorded balance (`AppData.balanceToday`). When a statement arrives, its row replaces a matching typed-in entry
(same account and amount, within a week), keeping how you filed it. A recurring item can be set to record itself:
on launch and when the date changes, each occurrence that's due is recorded once as scheduled (`Manual.recordDue`). After a while away
that's everything due since the app was last open (`AppData.autoRecordedThrough`), each on its own date, as if it had
been opened every day. It doesn't go further back, because an item may have been paused or on another schedule then.
Manual changes live in `Manual.swift` and `ManualEdit.swift` in `Sources/FinanceCore`, and their sheets in
`Sources/Financy/ManualViews.swift`.

A transaction says which scheduled payment it stands for by the item and its scheduled date, and a skipped payment is
saved by its date. A schedule can put two payments on one date: "twice a month" on the 30th and the last day does in
a month of 30 days. They're two payments, alike in everything, so each transaction or skip with that date counts for
one of them. Every part of the app that asks whether a payment is matched or skipped asks one reader, `Settlements`.
What's saved about it (`ruleID`, `fulfills`, `skipped`, `autoRecorded`) changes only through the few functions at the
end of `Models.swift`, which the compiler holds to.

Because it's by date, changing an item's dates goes through `AppData.changeSchedule`, which moves the payments already
recorded, skipped or recorded by the app for a date the new schedule doesn't have (or has fewer payments on) to its
free payment in the same period: this month's rent paid on the 1st is still this month's rent once it's due on the 5th,
so it isn't expected again. Each payment moves on its own, so two on one date go to the month's first and second.
Only recent ones move (the forecast's week of late payments and one period before it, a whole month for one paid by
the month), and only onto a payment nothing stands for yet. The Scheduled editor says what moved, with Undo.

One payment can also be moved to another day, just that once: Cash flow's "Move this one…", or `edit_scheduled_item`'s
`moveOne`. It's saved as its scheduled date and the day picked (`RecurringRule.moved`), so the scheduled date stays what
a transaction or a skip stands for. `RecurringRule.occurrences` puts it on the day picked, with no move off a weekend,
for the forecast, recording, the budget's bills and matching; a bank row matches on the nearer of the two days. It
can't go into the past, or onto or past the item's payment before or after it (`AppData.moveRange`), nor be on a date
with two of the item's payments, which it couldn't tell apart. A skip takes the move back, and new dates carry it to
the payment in the same period. An older app drops it, and the payment is back on its scheduled date.

A card payment can be moved the same way, from Cash flow. It's saved on the card (`Account.movedCardPayments`) by what
it pays, not by its own day, which slides as charges post: a statement's payment by the statement's closing day, and a
pay-as-you-go payment by the scheduled item and date of the charge it covers. Once that charge is on the card, its
amount comes out of "Pays off today's balance" and is paid on the day picked. The amount is worked out as on its usual
day; only the day moves. It can't go into the past, before the charge or the statement's close, past the statement's
due date (a late one, onto the day the next statement closes), or onto or past the payment before or after it for the
same item or statement, as that one falls with its own move. A move is dropped once its day has gone by, or when the
card's habit changes so it no longer fits. An older app drops the field.

The days off change an item's dates too, when it's paid on the last business day: once the 31st is a day off, the
last business day is the 30th, and pay recorded for the 31st would stand for a date the item no longer has. So every
change to the days off (the province, in Settings or in the first-run setup, and a holiday's "Banks closed" and "No
payroll" boxes) goes through `AppData.changeDaysOff`. It moves each such item's payments as `changeSchedule` does,
comparing its dates under the old days off and the new ones, and only those that stood for one of its old dates. Other
items keep theirs: a day off moves their payment, not the date it stands for. Settings says what moved, with Undo.

Deleting scheduled items goes through `AppData.deleteRules` (`DeleteItems.swift`), from the editor or several picked
at once. The transactions matched to them stay, with their amounts, dates and categories, but lose the link (`ruleID`
and `fulfills`), so they're open again: offered as a regular item, and free for another item to match. The banner
says what was deleted, with Undo. Pausing or ending an item isn't deleting it, and keeps its links.

## Profiles

The **Profile** menu keeps separate sets of finances. Each profile has its own data file, documents, assistant socket and Wealthsimple sign-in (its own Keychain item). The app opens one profile at a time; switching saves, quits and reopens on the other one.

- **Personal** is your own profile. It stays in `~/Library/Application Support/Finances/`. The others are in `Profiles/<id>/` inside that folder. `profiles.json` lists them and says which one opens.
- **New Profile…** opens on the first-run setup (below), with the usual categories and none of your data.
- **New Demo Profile** makes up a Calgary household (`Demo.swift`): about two years of activity, pay statements, a mortgage, bills, investments and holdings. The same date always gives the same data. **Rebuild Demo Data…** makes it again up to today.
- **Export a Copy…** saves the open profile as a JSON file. **Open a Data File as a Profile…** makes a new profile from such a file. To share the demo, export it from the Demo profile and send the file, or send the app: anyone can choose New Demo Profile.
- **Delete This Profile…** moves the profile's folder to the Trash and removes its Wealthsimple sign-in. Personal can't be deleted.
- financy-mcp talks to whichever profile is open.

## Wealthsimple

Settings › Accounts › Wealthsimple signs in (you type your email, password and two-step code, or approve it in the
Wealthsimple app) with a read-only scope, `invest.read trade.read tax.read`. The password goes to Wealthsimple only; the session's
tokens are kept in the Keychain (item "local.finances.app.wealthsimple"). The protocol is ported from
[ws-api](https://github.com/gboudreau/ws-api-python) (`Sources/FinanceCore/WealthsimpleClient.swift`); it's
Wealthsimple's private web API, so it can change without notice. Only Wealthsimple hosts are called.

A sync (Sync now, or at launch when it's been four hours) reads every account, closed ones too, and the year's activity:
- linked app accounts take Wealthsimple's value as their balance (a card or line of credit that's owing is below zero);
  a closed, empty account is left out of the list and its balance, but its activity still counts below;
- activity in linked accounts from the "bring in activity from" day becomes transactions, deduplicated by
  Wealthsimple's id (`ext|ws:<id>`); bank transfers and moves between accounts are transfers, interest and dividends
  go under Income › Interest & dividends, and buying and selling is left out;
- across all accounts, the calendar year's RRSP deposits (not ones through payroll) and interest and dividends outside
  registered accounts go to the Pay screen's tax estimate (`AppData.applyWealthsimple`, `Sources/FinanceCore/Wealthsimple.swift`).
  Dividends are counted as ordinary income (the dividend tax credit isn't modelled) and only CAD activity is counted.
  Until the end of April the sync reads activity from January 1 of last year, so last year's figures take in what
  happened after its last sync of December (`WealthsimpleSync.activityStart`).

The Investments screen (`Sources/Financy/InvestmentsView.swift`, `Sources/FinanceCore/Investments.swift`) uses the same
sync, which also reads each account's weekly value and net deposits (`FetchAccountHistoricalFinancials`) and its holdings
(`FetchIdentityPositions`). Period returns ("Your return") are simple Dietz: growth over the period less money moved in or
out, against the starting value plus half the net flow. The "Investments" column is how the investments did over the last
12 months leaving out what was put in: each week's return, chained (time-weighted, `InvestmentMath.timeWeighted`), so a
deposit week is no change and when money went in sways it far less. It's a weekly estimate: money moved during a week counts as
if at mid-week, and a week that can't be estimated that way (a loss beyond what was in it) leaves no figure. Managed portfolios don't list their holdings through this API, so they appear as one
line each, named from the funds whose dividends they paid. TFSA room is entered by hand (from CRA My Account); TFSA
contributions count money in from outside your TFSAs.

## Notes

- To try something without touching your data, run a copy on another data file and date:
  `open -n build/Financy.app --env FINANCES_DATA=/tmp/test.json --env FINANCES_TODAY=2026-12-07`
  (add `--env FINANCES_SCREEN=cashFlow --env FINANCES_ACCOUNT=EQ` to open on a screen and account, and
  `--env FINANCES_IMPORT=/path/a.json:/path/b.csv` to import files at launch)

- A data file that doesn't exist yet opens on the first-run setup: the welcome screen is a drop zone for bank
  downloads, then the accounts they make, the pay and bills found repeating in them, and the first six weeks'
  forecast, where each card is asked how it's paid (`SetupDraft.CardPayment`) and the province can be changed.
  Nothing is kept until "Open Financy", which also starts Overview's Next steps (`NextSteps`). In a test copy,
  `--env FINANCES_SETUP=skip` goes straight to the app, `--env FINANCES_SETUP=accounts` (or `regular`, `forecast`,
  `assistant`) opens on that step, and `FINANCES_IMPORT` files are dropped into the setup.
- "Let an AI assistant set it up" on the welcome screen is the other way in: connect an assistant, hand it the
  statements and PDFs, and a list fills in as it works. What an assistant adds is kept straight away, with Undo,
  and the setup's steps follow the data as it changes (`SetupModel.watch`), so "What repeats" shows only what
  isn't scheduled yet and "Open Financy" schedules nothing twice.

- In this SDK, SwiftUI's `@State` is a macro, and the Command Line Tools don't include its plugin.
  `scripts/unmacro_state.py` rewrites `@State var x = v` into a plain `State<T>` property.
  Run it on any new view file before building.
- Not built yet: reading PDF statements in the app itself (an AI assistant can read one and add it with
  `add_statement`, `docs/mcp.md`), reports, and spotting new recurring items after the setup (the setup finds them,
  and so can an assistant, with `find_regular_items`). Bills are read from their PDFs by an AI assistant through
  the MCP server, not by the app itself.
- One rule for what a payment will be (`RecurringRule.expectedPayment`): the forecast, statement matching and the
  Recurring screen all use it, so a bill's payment is the bill, else its estimate, everywhere.
- **Rises each year** (`RecurringRule.rises`, `AmountRise`): a recurring item's amount, or its bill estimate line by
  line, grows each January 1 after the day it was set, with inflation (the retirement plan's, 2.1% unless changed) or
  a rate of its own, in Cash flow, Budget and Plan. A bill that's arrived keeps its own amount, and
  changing the amount makes it today's dollars again.
- A statement's copy of a payment replaces the one recorded for it (by you, or by the app automatically): by the
  same amount within a week, or by being matched to the same scheduled payment even when the amount differs.

## Retirement

The Plan screen answers one question: does your money last, counting every account? It's read from one forecast, and the
forecast is literal:

- Every scheduled item runs by its own dates, on Plan as on Scheduled. Nothing is replaced when you stop working, and
  no job is the main one.
- **Nothing moves by itself.** Every move between accounts is a scheduled transfer. Most are **as needed**
  (`RecurringRule.asNeeded`): into the everyday account, one tops it up each month to the **comfortable amount**
  (`AutoMoves.cushion`) for the month ahead; out of it, one takes what's above that. They only shape the forecast:
  nothing moves real money.
- `planGaps` (`ScheduledMoves.swift`) flags accounts that go short and cash piling up in the everyday account (above
  twice the comfortable amount plus $10,000), and `draftTransfer` makes the transfer that fixes one.
- The whole app reads one projection run to the end of the plan (`Store.longRangeMonths`), so Calendar, Cash flow,
  and Plan agree. (The old Long term screen is gone: its net worth chart and debts are on Plan, in
  `NetWorthChart.swift` and `PlanRail`; pick 5, 10 or 20 years above the chart. The sidebar calls the screen "Plan";
  the code still says retirement.)
- The home sale has a date (`HomeSale.date`; `RetirementPlan.saleDay`). An item ends with the sale only when it's in
  `HomeSale.stops` and its own end isn't earlier.
- An expense with no end runs for life and is flagged (`openEndedExpenses`) unless `RecurringRule.runsForLife`.
- CPP comes from the Service Canada figures at 60, 65 and 70 (`cppMonthlyAt60`, `cppAt65` a year, `cppMonthlyAt70`),
  interpolated by start age.
- The helpers: `roomToSpend` (most you can spend, as an "Extra spending" rule) and `endJobs(byAge:)` (earliest your
  jobs can end).
- **Starting a plan** (`startPlan` in `PlanStart.swift`, the "Start My Plan" button) ends work the day before the
  birthday you stop at, and saving with no end date with it. It sets the comfortable amount to about two months of what
  you spend now, and sets up a few as-needed transfers (`suggestTransfers`): what's above the comfortable amount
  goes to savings, and the everyday account is topped up from one account at a time. **Start over** (`clearPlan`)
  clears the plan with every transfer the app made. Both offer Undo, and both remove through `deleteRules`, so
  payments tied to a transfer that goes are let go. The app tells its own transfers by their note
  (`isAppMadeTransfer`, `AppData.appMadeDetails`): one you set up yourself stays, made as needed or not, and so does
  one of the app's whose note you changed. Without a plan, an as-needed transfer moves nothing.
- **A plan from before 0.1** gets what it's missing when the app opens it (`completePlan`): the comfortable amount and
  the home sale's date. Its scheduled items are left as they are, and no transfers are added. `oneForecast` and
  `AutoMoves.scheduled` are always written as true: without them, version 0.4 would convert a newer file.
- The Recurring screen is called **Scheduled** in the app (the code still says recurring). One-time items
  (`Recurrence.once`) get their own group, and the + menu adds repeating or one-time items and transfers.
- The screen is `RetirementPlanView` (chart and timeline, with `PlanRail` beside them) and `OneForecastView.swift`.

- **The answer** is at the top: "Your money lasts past 92" with what's left, or "Your money runs out at 81", and the
  same for the other two sets of returns. **Find the Most I Can Spend** and **Find the Earliest I Can Stop Work** work
  an answer out and set it for you to try.
- **Your timeline** has every income and expense as a bar across your ages: jobs, other income, workplace pensions,
  CPP (60 to 70), OAS (65 to 70), the home sale, and expenses, the mortgage and loans. Transfers are on the river in
  Play your plan instead. Drag the end of a bar (it snaps to whole ages), or pick a bar and use its steppers or exact
  date.
- **Trying a change**: a change here is saved straight away, and a bar at the bottom of the window shows before and
  after with **Keep It** and **Put It Back** (which restores the plan and your recurring items as they were).
- **The accounts money can come from** (`moveCandidates`), in the order the app suggests them: other chequing, savings,
  investments outside a plan, RRSPs (and RRIFs, LIFs and FHSAs), then TFSAs. A LIRA is locked in, so it isn't
  suggested, and nothing scheduled takes money out of it except a move to a LIF or another LIRA; Scheduled says so.
  Change it to a LIF in Settings once it's been moved to one. Money leaving an RRSP, RRIF, LIF or FHSA is a
  withdrawal wherever it goes (`MoneyOut.way`), unless that's another account of those kinds: it's all income, with tax
  held back by the bank; from 65, one from an RRSP, RRIF or LIF counts as pension income too. A transfer brings what's
  left after tax. A bill, card or mortgage payment is made in full, with the tax taken on top.
  Extra goes to a savings account or investments outside a plan; a registered account isn't suggested because
  contribution room isn't tracked.
- **A RRIF's yearly minimum** (`RetirementRules.rrifFactor`, `RetirementPlan.firstMinimumYear`) comes out whether you
  need it or not: what's in the account on January 1 times the CRA's prescribed factor for your age then
  (1 ÷ (90 − age) to 70; 5.28% at 71 rising to 20% from 95). It applies to a RRIF or LIF from next year, and to an
  RRSP from the year you turn 72, since it has to become a RRIF by the end of the year you turn 71. It's paid a
  twelfth a month on the plan's day (`AutoMoves.day`), counting your own transfers out of the account, into the
  everyday account. Nothing is held back on it, only on what's taken above it, so an as-needed transfer is only
  grossed up for tax past what the minimum still owes. Fixed transfers are counted on their own day, once that year's
  minimum is known, and all of a year's count toward its minimum, even those after the forecast ends.
- **A LIF's yearly maximum** (`RetirementRules.lifMaximumFactor`): no more than what's in it on January 1 (today, for
  this year) times what a payment for each year to 90 would be at 6%, all of it from 89, comes out in a year, by any
  route and to anywhere: as-needed, whole-balance and fixed transfers are cut to it. That's the formula most
  provinces and the federal rules use while long-term rates are below 6%. Not worked out: the greater maximum some
  allow when last year's returns were higher, and the first year's cut to the months left.
- **One thing can go wrong**: everything you can spend (a LIRA left out) adds up to less than zero at the end of a day,
  after the day's minimum and GIS are in. That's when the money runs out, and the only warning, with the age. An
  account running empty isn't one.
- **An investment stops at zero** (and so does an RRSP kept as savings): a transfer moves what's left, later ones move
  nothing, and the shortfall shows in the account that needed the money. A bill, card or mortgage payment it can't
  cover in full comes out of the everyday account instead; with no bank account to pay it, it's left unpaid and the day
  counts as short. Chequing and other savings can go below zero.

A job with no last day is counted for life, which makes any plan last, so the screen says so and offers to end it.

There's one engine, the day-by-day balance pass in `Projection.swift`. Whatever it takes out of an account, it asks
`MoneyOut` for, which applies the yearly minimum and maximum and the tax held back; looking a month ahead asks a copy.
The plan stops on `RetirementPlan.endDay`, the birthday after the age you plan to (or after today's age once you've
reached it): Play, the gaps, the suggested transfers, "money lasts" and the headline's "runs out" all stop there.
Every year on the screen is read from the same forecast as Cash flow, run on to the age you plan to, and turned into
today's dollars at the plan's inflation (`RetirementPlan.inflationFactor`):

- **Jobs and other income** run until their own end dates. A job's pay counts as work at its gross. Its own tax
  came off each pay, so in the April settlement it only sets the bracket the rest falls in.
- **Pay that's only a deposit** (found in a statement, with no job on the Pay screen) is take-home, so it's treated
  the same way: no tax is shown or billed for it, and it only sets the bracket. An income item counts as pay when
  it's filed under Salary, comes weekly, every few weeks or twice a month, or its name says pay, payroll, salary or
  wages (`AppData.isTakeHomePay`). Starting a plan ends such pay with no end date the day before the birthday you
  stop working at; any other income with no end date is flagged on Plan, to be ended or kept for life.
- **CPP, OAS and pensions** are paid by age.
- **A partner** (`RetirementPlan.partner`, `Partner`): a spouse or common-law partner with their own birth date, CPP
  at 65 from their statement (none if it's left empty), CPP and OAS start ages, years in Canada and pensions, each
  paid by their own age. Accounts (`Account.owner`) and income items (`RecurringRule.owner`) say whose they are: what
  comes out of them goes on that person's return, half on each for a joint account outside a plan, and an RRSP's
  yearly minimum follows its owner's age. Each year is two returns, each with its own credits and OAS clawback
  (`RetirementRules.householdTax`). A registered account is one person's, so a joint mark left on one counts as
  yours (`Account.holder`). Pension income (a workplace pension at any age, but not other income entered beside it,
  such as rent or a part-time job: `RetirementIncome.pension`; RRSP, RRIF and LIF withdrawals from 65) can be split, up to half of either's moving to the other's return, and the forecast moves as much as
  lowers the two together (`RetirementPlan.splitPension`, on unless it's turned off). The plan still runs to your
  age, and the spending is the household's.
- **GIS and the province's seniors' benefit** (`SeniorsSupplements`) are paid monthly with OAS, to whoever gets
  OAS, by the year before's income: income for tax less OAS, and less part of any pay (a couple's together). The
  first year, whose year before isn't in the forecast, goes by its own scheduled income. GIS follows the Old Age
  Security Act's base and top-up, at the October to December 2026 rates, for a single person, a couple both getting
  OAS, and one whose partner doesn't. The province's own: the Alberta Seniors Benefit, Ontario's GAINS and
  Saskatchewan's Seniors Income Plan. None of them is taxed. Not built: other provinces' and territories' benefits,
  and the Allowance for a partner aged 60 to 64.
- **Tax**: an RRSP withdrawal is sized so that what you need arrives after the bank's withholding (10, 20 or 30%), a
  quarter of a withdrawal from investments outside a plan is taxed (for the growth in them), and a TFSA or bank
  account isn't. Each year's tax counts all of it (pay, other income, withdrawals, CPP, OAS, pensions), with the age
  amount, pension credit and OAS clawback; the rest of the year's tax (or a refund) is settled on April 30. What's
  settled is the tax beyond a job's pay: any gap between this estimate and what payroll took off isn't billed. In
  a year before you retire, other income is left as entered too, so an RRSP withdrawal while you're still working
  is billed only the tax it adds. From the year you retire, other income is taxed in full.
- Savings grow at each account's rate in the chosen scenario the whole way. The conservative and optimistic cases
  change only investment returns and what your home is worth (`AccountKind.hasScenarioRates`); a savings account
  earns its own rate in every scenario.

"What this does, year by year" shows what follows from the timeline and your transfers: what you spend, what comes in, tax,
what's taken from savings and from which accounts, and all your money: yours and your partner's together. Not
modelled: TFSA or RRSP contribution room.

"What this is based on" lists every input, where it comes from and where to change it. The government amounts and
rules of thumb (CPP maximum, OAS, clawback threshold, CPP-estimate assumptions) can be changed there; tax brackets and
credits are the built-in tables for this year and your province. `swift run EngineChecks retirement` prints the demo's numbers, and
`swift run EngineChecks audit <data file>` what the engine sees in a real file.
`FINANCES_WRITE_DEMO=<path> swift run EngineChecks` writes the made-up demo household to a data file, for a test copy.
Add `FINANCES_PROVINCE=QC` (any two-letter code) to have that household live in another province.

### Your job, raises and payroll RRSP

Pay can hold several jobs: **Add a job** picks the income item the pay comes in by, the employer, the gross a pay and
how many pays a year; a switcher at the top moves between them. Each has a **Your job** section. Its **last day** is
the pay item's end date: pay stops after it. **Raise each year**
grows forecast pays from a month you choose (January by default), starting after your last statement; "Match
inflation" sets it to the plan's inflation. **RRSP from each pay goes to** puts each pay's RRSP contributions, yours
and your employer's, into that account on pay day until your last day, so you don't need a recurring item for them
(Retirement flags one that would count them twice).

Recurring lists what the forecast makes from Pay and Retirement (payroll RRSP, CPP, OAS, pensions, a
home sale and rent) at the bottom, read-only, with a link to where each is set.

### Selling your home

Under **Selling your home** on Retirement: the home account, the age (sold on that birthday), selling costs (5%),
the account the money goes into, the recurring items that stop with it (utilities, insurance) and monthly rent in
today's dollars. In the forecast the home is sold for its forecast value, less costs and whatever is left on the
mortgage; the mortgage and its payments stop, the rest goes into the account (tax-free, as a principal residence),
and rent starts the month after, paid from the everyday account and rising with inflation.

## Play your plan

Plan opens with "Play your plan" (`Sources/Financy/PlayPlan.swift`): every bank and investment account as one
stacked river over your life, in today's dollars. The forecast plays forward and stops at the first moment money
has to move that no transfer covers, and asks one question (`Sources/FinanceCore/PlanPlay.swift`):

- **Short**: the everyday account goes below zero. Each answer is an account to top it up from, shown with how
  long it lasts and what it takes (with the tax held back, from an RRSP). The first top-up is told apart from the
  rest: it also brings the everyday account back up to the comfortable amount, so it's the large one. "A month"
  is the rest of the first year over all eleven months, not only the months something moved. It can still be
  more than the headline's need, because extra in a good month is still moved out by the transfer that takes
  extra, and comes back in a lean one.
- **Extra**: cash piles up in the everyday account. Each answer is where it goes each month.
- **A lump**: one month's extra is far larger than usual (a home sale). Each answer is where it goes, and extra
  after it goes there too.

Each answer becomes one as-needed transfer (`RecurringRule.asNeeded`). An account a whole-balance transfer has
emptied isn't offered as an answer from that day on. A new top-up takes over from the one before it, which ends the day before. Questions are worked out
from the forecast every time, earliest first, so an answer can't open a gap before it. Pointing at an answer
draws the years that follow on the river. "Answer the Rest for Me" answers what's left by a plain rule (when
short, the account with the most in it). "Change" on a transfer takes it and the later app-made ones away, and
gives the transfers they took over from back the ends they had (`RecurringRule.tookOver`), so its question comes
up again. "Start Over" takes away every transfer the app made. Every change is a trial with
Put It Back, which restores every scheduled item as it was.

An as-needed transfer into the everyday account tops it up each month to the comfortable amount for the month
ahead, while the source has money; out of it, it moves what's above that amount (`Projection.swift`). The month ahead
is worked out the way each day itself will be, so it counts everything due in or out by then, whole-balance transfers,
a RRIF's minimum and GIS included, but not other as-needed transfers.

You can also move money yourself, once: a set amount in today's dollars, or **everything in an account**
(`RecurringRule.wholeBalance`), which moves whatever is there on the day so two accounts become one. Between two
RRSPs no tax is held back; out of an RRSP to anywhere else it is, with or without a plan. The month's growth so far goes with
it, so the account is left at exactly zero.
