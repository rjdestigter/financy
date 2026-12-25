# App states

A list of named states the app can be opened in, each with what its screens must show. They're for checking a
version of the app against the engine: this app after a change, or another app built on the same engine. People
and AI agents use them the same way.

Each state is a made-up data file (or none at all), a day to open it on, and a screen. Its **facts** are labelled
values the app must show in that state, such as a balance, a date or a notice. The engine works them out the way
the app does when it opens a file (`AppData.bringUpToDate`, then anything due is recorded). That makes them the
same for every version that's right.

The states are defined in `Sources/FinanceCore/AppStates.swift`. A check (`AppStateChecks`) makes sure each state is
what it says, comes back the same after it's saved and opened, opens on screens the app has, and is listed below.

## The states

| State | What it is | Opens on |
|---|---|---|
| `firstRun` | First launch: no data file, so the app opens on the setup | The setup |
| `demo` | The demo household: about two years of activity, a mortgage, pay, bills and investments, in Alberta | Overview |
| `playToShort` | The demo's plan played over, up to its first question about coming up short | Plan |
| `quebec` | The demo household in Quebec, where the Pay and Plan screens say which rules aren't built | Pay |
| `toReview` | The demo just after an import: two weeks of purchases wait on Overview's "to review" card and Import's queue, those from payees without a rule for a category, the rest for a look at how a rule filed them | Import |

Every state is on 2026-12-07 (`AppStates.today`), so its facts don't move from one day to the next.

## Checking an app against a state

1. List the states with their launch settings and facts, as JSON:

   ```bash
   swift run EngineChecks states
   ```

2. Write the state's data file. A state without one (`firstRun`) needs a path where no file exists; nothing is
   deleted for you.

   ```bash
   FINANCES_WRITE_STATE=demo FINANCES_WRITE_DEMO=/tmp/financy-demo.json FINANCES_TODAY=2026-12-07 swift run EngineChecks
   ```

3. Open the app with the state's `launch` settings:

   ```bash
   open -n build/Financy.app --env FINANCES_DATA=/tmp/financy-demo.json --env FINANCES_TODAY=2026-12-07 --env FINANCES_SCREEN=overview
   ```

4. Go to each fact's screen and check that the value is shown next to its label, written the same way: money as
   `$3,184.52` or `−$3,606.88` (the minus is U+2212), and dates as the app writes them. Money and month names
   follow the Mac's language, as on screen, so list the states on the Mac you check on. A label that starts with an
   account's name (`Rewards Visa, Today`) is on that account: pick it in the screen's account picker. A fact that
   isn't on screen, or shows a different value, is a difference to report. Say which state, screen and fact it was.

Report what you compared and what you couldn't. A state checked on some of its screens isn't checked.

The facts only cover what the engine works out. A state doesn't say how a screen looks, which is up to each version.
Compare the look with screenshots of the same state when that matters.

## A picture of a screen

A test copy can draw its main window into a PNG by itself. It draws offscreen, so it works with the screen locked or
the window behind others, and nothing on screen is captured. Set `FINANCES_SNAPSHOT` to the picture's path, with
`FINANCES_DATA` (the app ignores it without one), and `FINANCES_SNAPSHOT_QUIT=1` to quit once it's written:

```bash
open -g -n build/Financy.app --env FINANCES_DATA=/tmp/financy-demo.json --env FINANCES_TODAY=2026-12-07 \
  --env FINANCES_SETUP=skip --env FINANCES_BACKGROUND=1 --env FINANCES_SCREEN=budget \
  --env FINANCES_SNAPSHOT=/tmp/budget.png --env FINANCES_SNAPSHOT_QUIT=1
```

- The window is set to its default size, 1360 × 900 points, and drawn at 2x: the picture is 2720 × 1800 pixels. The
  size isn't kept, so the app opens as it did next time.
- `--env FINANCES_SNAPSHOT_SIZE=1080x1600` sets another size in points: the smallest window is 1080 wide, and a
  taller one shows more of a long screen, up to the screen's height. `--env FINANCES_SNAPSHOT_SCROLL=800` scrolls the
  screen 800 points down first, for what's below that.
- `--env FINANCES_SNAPSHOT_SIDEBAR=320` holds the sidebar at that width (230 to 320), for the screen as narrow as a
  sidebar dragged wide leaves it.
- `--env FINANCES_SCREEN_ORDER=budget,bills,overview` puts those screens first in the sidebar, the rest after in their
  usual order, and `--env FINANCES_SCREENS_HIDDEN=items,importRules` hides those (ids as `FINANCES_SCREEN` names them).
  A test copy starts from these rather than the Mac's own order, and never saves a change to it.
- It's drawn 2 seconds after the window is up, once the screen named by `FINANCES_SCREEN` has drawn its charts.
- `--env FINANCES_MONTH=2026-09` opens the Budget on that month rather than this one, for a picture of a past month
  (with `FINANCES_DATA` only, like the rest).
- `--env FINANCES_BUDGET=payday` opens the Budget on Until payday rather than Month, when a pay is coming this month.
- `--env FINANCES_RULE="Gym membership"` opens Scheduled (`FINANCES_SCREEN=recurring`) on the item of that name
  rather than the first one.
- `--env "FINANCES_RENAME=Real Canadian Superstore=Superstore"` renames the newest imported transaction with the first
  name to the second, as the transaction sheet saves it, so Import shows the rule it suggests (with `FINANCES_DATA`).
- `--env FINANCES_ELSEWHERE=/tmp/other.json` saves that file's bytes over the copy's data file just after it's read,
  as a phone on the same shared file would, so the copy's next save (`FINANCES_RENAME`) finds it changed somewhere
  else and shows the notice (with `FINANCES_DATA`).
- `--env FINANCES_ENTRY=Costco` opens the transaction sheet on the newest transaction with that payee, as a click on
  it would (with `FINANCES_DATA`). With `FINANCES_ELSEWHERE` and `FINANCES_RENAME`, the sheet is open when the save
  finds the file changed.
- `--env FINANCES_FIND=36` opens the search for a transaction (⌘F) with that typed in, over whatever screen is open
  (with `FINANCES_DATA`). It's drawn in the window, so the picture shows it.
- `--env FINANCES_GROUPS=cards,cash` puts the sidebar's account groups in that order (`cash`, `investments`,
  `assets`, `cards`, `loans`; any left out go back after the group they follow in the usual order), and
  `--env FINANCES_FOLDED=investments,loans` folds those to their heading. A test copy starts from these and never
  saves the Mac's own arrangement.
- `--env FINANCES_SETTINGS=holidays` opens Settings on that section, in its group (`FINANCES_SCREEN=settings`; the ids
  are `SettingsPlace`'s in `Sources/FinanceCore/SettingsGroup.swift`). A test copy starts on Accounts without it, and
  never saves which group was open.
- `--env FINANCES_RULES=open` shows Import's rules list unfolded (`FINANCES_SCREEN=importRules`, with `FINANCES_DATA`).
- `--env FINANCES_ACCOUNT_GUIDE=open` shows the Investments Room section's "Which account first?" explainer unfolded
  (`FINANCES_SCREEN=investments`, with `FINANCES_DATA`).
- `--env FINANCES_ITEMS=top` lists Items by what was spent on each this month, most first, rather than by when each
  was last bought (`FINANCES_SCREEN=items`, with `FINANCES_DATA`). `FINANCES_ITEMS=price` puts the biggest price change
  first instead, up or down.
- `--env FINANCES_ITEMS_CATEGORY=Groceries` lists only the items in that category, by name, as picking it in the
  category menu would; `none` lists the ones with no category (`FINANCES_SCREEN=items`, with `FINANCES_DATA`).
  `FINANCES_ITEMS_SEARCH=milk` types that in the search.
- `--env FINANCES_WHERE_BY=payee` shows Where it went's spending by payee rather than by category
  (`FINANCES_SCREEN=whereItWent`, with `FINANCES_DATA`).
- `--env FINANCES_WHERE_ACCOUNT="Rewards Visa"` shows Where it went for that one account, by name, as picking it in
  the account menu would (`FINANCES_SCREEN=whereItWent`, with `FINANCES_DATA`).
- `--env FINANCES_WHERE_SPAN=last30` shows Where it went over the last 30 days; `last90` and `yearToDate` work the
  same way, and `2025-12-20...2026-01-05` shows those dates as if chosen (`FINANCES_SCREEN=whereItWent`, with
  `FINANCES_DATA`).
- `--env FINANCES_ACCOUNT="Rewards Visa"` opens Cash flow on that account, and `FINANCES_ACCOUNT=all` on All accounts.
  `FINANCES_LEDGER_CATEGORY=Groceries` (or `none`), `FINANCES_LEDGER_PAYEE=costco` and `FINANCES_LEDGER_MONEY=in` or
  `out` start it on those filters, and `FINANCES_LEDGER_MONTHS=3` goes that many months back, `0` to the first
  transaction (`FINANCES_SCREEN=cashFlow`, with `FINANCES_DATA`).
- `--env FINANCES_WHERE=Groceries` opens Where it went's list for the category of that name, as a click on it would
  (`FINANCES_SCREEN=whereItWent`, with `FINANCES_DATA`). `--env FINANCES_SNAPSHOT_SHEET=1` draws that sheet, or any
  other sheet open over the window, in place of the window.
- It's the window's content: the sidebar and the screen, without the title bar. Menus aren't in it, nor sheets without
  `FINANCES_SNAPSHOT_SHEET=1`.
- `--env "FINANCES_KEYS=down shift+down c type:take return"` presses those keys in the copy first, one every 0.4 s
  after the window has been up 1.5 s, and the picture waits for the last. Each is a key (`down`, `up`, `return`,
  `escape`, `tab`, `space` or a letter) with `cmd+` or `shift+` in front if wanted; `type:abc` types the letters. They
  go to the window's own shortcuts and then to what has its focus, as a real key does, but never to the menu bar.
- If no window comes up within 30 seconds, it writes why to standard error, and quits if asked to.
- `--env FINANCES_MENU_PREVIEW=1` draws the menu bar's safe-to-spend menu over the window's top right corner, for a
  picture of it: the menu bar itself can't be drawn. A test copy puts nothing in the menu bar unless
  `--env FINANCES_MENU_BAR=1` asks for it, and never changes the Mac's own setting for it.

The code is `Sources/Financy/Snapshot.swift`.

## A test copy with profiles

A test copy on `FINANCES_DATA` has no profiles, so nothing that belongs to a household (the Profile menu, where its
file is kept) shows in it. `FINANCES_PROFILES=<folder>` instead gives the copy a profiles folder of its own in place of
the one in Application Support: write a `profiles.json` and a `finances.json` there first. It's still a test copy: it
leaves your settings, sign-ins and Wealthsimple alone, and opens again as the same test copy when it switches profile
or moves a file.

```bash
printf '{"current":"default","profiles":[{"id":"default","name":"Personal"}]}' > /tmp/p/profiles.json
cp /tmp/financy-demo.json /tmp/p/finances.json
open -g -n build/Financy.app --env FINANCES_PROFILES=/tmp/p --env FINANCES_TODAY=2026-12-07 --env FINANCES_SCREEN=settings
```

Add `"fileFolder":"<folder>"` to the profile for a file kept in a folder you picked, or point it at a folder that
isn't there for the screen that says so. Keep the folder's path short: the assistant socket goes in it, and a socket's
path can't be longer than 103 characters.

## Adding a state

Add it to `AppStates` in `Sources/FinanceCore/AppStates.swift`, and to `AppStates.all`. Then:

- Build it only from made-up data: the demo (`Demo.make(today:)`) or data built in the state. Never from a real
  data file.
- Give it facts only the state shows, written as the screen writes them. Every state with data already gets the
  shared ones: each cash account's and card's balance today (Cash flow), the main chequing account's lowest balance
  ahead (Overview), and when the mortgage is paid off (Mortgage).
- Add a row to the table above. `AppStateChecks.documented` fails until you do.
- Keep its name once it's in use: agents, scripts and notes refer to states by name.
