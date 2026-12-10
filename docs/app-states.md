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
| `oldPlan` | The demo with an older automatic retirement plan, which the app turns into one forecast when it opens it | Plan |
| `playToShort` | The demo's plan played over, up to its first question about coming up short | Plan |
| `quebec` | The demo household in Quebec, where the Pay and Plan screens say which rules aren't built | Pay |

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
   `$3,184.52` or `−$1,286.44` (the minus is U+2212), and dates as the app writes them. Money and month names
   follow the Mac's language, as on screen, so list the states on the Mac you check on. A label that starts with an
   account's name (`Rewards Visa, Today`) is on that account: pick it in the screen's account picker. A fact that
   isn't on screen, or shows a different value, is a difference to report. Say which state, screen and fact it was.

Report what you compared and what you couldn't. A state checked on some of its screens isn't checked.

The facts only cover what the engine works out. A state doesn't say how a screen looks, which is up to each version.
Compare the look with screenshots of the same state when that matters.

## Adding a state

Add it to `AppStates` in `Sources/FinanceCore/AppStates.swift`, and to `AppStates.all`. Then:

- Build it only from made-up data: the demo (`Demo.make(today:)`) or data built in the state. Never from a real
  data file.
- Give it facts only the state shows, written as the screen writes them. Every state with data already gets the
  shared ones: each cash account's and card's balance today (Cash flow), the main chequing account's lowest balance
  ahead (Overview), and when the mortgage is paid off (Mortgage).
- Add a row to the table above. `AppStateChecks.documented` fails until you do.
- Keep its name once it's in use: agents, scripts and notes refer to states by name.
