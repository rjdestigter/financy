# Contributing to Financy

Bug reports and changes are welcome. This covers how to build the app, how to check a change, the rules for
what goes in the repository, and the yearly job of updating the tax tables.
[docs/how-it-works.md](docs/how-it-works.md) describes the code itself.

Financy is released under the [MIT licence](LICENCE), and a change you send is accepted under the same licence.
For anything larger than a small fix, open an issue first so the approach can be agreed before you spend time on it.

## Reporting a bug

Say what you did, what you expected and what happened, with your province and the version (Settings › About
Financy).

**Don't attach your data file or a real statement.** They hold your finances. Describe the problem with made-up
figures instead, or reproduce it in the demo household (Profile › New Demo Profile), which is the same for
everyone on a given day.

## Build and run

You need macOS 15 or later and Apple's Command Line Tools (`xcode-select --install`). Xcode works too but isn't
needed.

```bash
scripts/build-app.sh --open      # builds build/Financy.app and opens it
scripts/build-app.sh --install   # …or copies it to /Applications (where an AI app starts the connector from) and opens it
scripts/make-dmg.sh              # builds build/Financy-<version>.dmg for Apple silicon and Intel, for a release
```

Two things follow from building without Xcode:

- SwiftUI's `@State` is a macro, and the Command Line Tools don't include its plugin. Views here declare state as
  a plain `State<T>` property instead. `scripts/unmacro_state.py` rewrites `@State var x = v` into that form: run
  it on a new view file before building.
- Swift Testing's macros are missing too, so the checks are an ordinary program (below).

## Trying a change without touching your own data

Run a copy of the app on another data file and date:

```bash
open -n build/Financy.app --env FINANCES_DATA=/tmp/test.json --env FINANCES_TODAY=2026-12-07
```

- A data file that doesn't exist yet opens on the first-run setup. `--env FINANCES_SETUP=skip` goes straight to
  the app; `accounts`, `regular`, `forecast`, `sharper` or `assistant` opens on that step.
- `--env FINANCES_SCREEN=cashFlow` opens on a screen, and `--env FINANCES_IMPORT=/path/a.ofx:/path/b.csv` imports
  files at launch.
- A copy on its own data file shows "Test copy" under each screen's title. `--env FINANCES_SUBTITLE=` leaves that
  off, for a screen recording; any other text shows instead.
- `--env FINANCES_BACKGROUND=1`, with `open -g`, keeps the copy behind the app in front instead of bringing it
  forward, so a check or a picture doesn't take over the screen. It works only on a copy with its own data file.
- `FINANCES_WRITE_DEMO=/tmp/test.json swift run EngineChecks` writes the made-up demo household to a data file.
  Add `FINANCES_PROVINCE=QC` (any two-letter code) to have that household live somewhere else.
- `FINANCES_WRITE_STATE=playToShort` with it writes one of the named states in
  [docs/app-states.md](docs/app-states.md) instead. Each state lists what its screens must show, to check a
  change, or another version of the app, against. `swift run EngineChecks states` lists them.
- `scripts/demo-mcp.py` calls the assistant tools on a test copy holding the demo household, the way an AI app
  would, after `scripts/build-app.sh`. It works only on a data file in a temporary folder, so it can't reach a
  real profile:

```bash
DATA=$(scripts/demo-mcp.py new --today 2026-12-07)   # demo file with the assistant allowed to read and change
scripts/demo-mcp.py call "$DATA" get_balances        # opens a test copy on it in the background
scripts/demo-mcp.py call "$DATA" get_calendar '{"from": "2026-12-07", "through": "2026-12-14"}'
scripts/demo-mcp.py quit "$DATA"                     # quits the test copy and removes the folder
```

## The checks

The checks are a program, `Tests/EngineChecks`, that exits with an error when any of them fails.

```bash
swift run -c release EngineChecks       # all of them, about a minute
CHECKS_JOBS=1 swift run -c release EngineChecks   # one after another, about four minutes
CHECKS=Setup swift run EngineChecks     # only the ones with that in their name (capitals count)
CHECKS=Setup,Raise swift run EngineChecks   # the ones with either in their name
swift run EngineChecks report           # prints the demo's projection, low point and payoff
swift run EngineChecks budget           # prints the demo's budget
swift run EngineChecks demo             # prints the demo's investments and income
swift run EngineChecks demo-bills       # prints the demo's bill links and rate changes
swift run EngineChecks retirement       # prints the demo's retirement numbers
```

Run all of them with `-c release` before you commit: without it they take several times as long. Release optimises the
engine but not the checks' own code (`Package.swift`), which would take longer to build than the engine and run no
faster.

The last line says how many checks ran: "All checks passed (… ran)" for all of them, or which names `CHECKS` picked
out. A name in `CHECKS` that no check has stops the run with an error before any check runs, and says which name it
is, so a typo can't look like a pass. Spaces around the commas don't matter, and an empty `CHECKS` runs them all.

They run several at a time, each in its own copy of the program, which takes the next check no other copy has
taken. The output is printed when they're all done, in the order of the `run` lines, the same as one at a time. By
default half the cores are used, leaving the rest for whatever else the Mac is doing, and that half is shared by
every run on the Mac: each copy holds one of the Mac's slots (`Tests/EngineChecks/WorkerSlots.swift`), so several
worktrees running the checks at once don't each take half. A run that finds the slots all held starts one copy
anyway, and more as other runs finish. `CHECKS_JOBS=<n>` sets how many, whatever else is running, and
`CHECKS_JOBS=1` runs them all in one process, as before. The Linux job on GitHub uses every core. A check whose copy crashes or is killed fails by name, like
one that fails or throws.

To add one, write a method on one of the check types (or a new file beside them), state what must hold with
`expect(…)`, and add it to the `checks` list at the end of its file. A new check type gets a list of its own, on a
line written exactly `extension NewChecks: CheckList {`, and nothing else: the build finds that line and runs the type
(`Tests/CheckListGen`), so `main.swift` doesn't change. `CheckListChecks.everyCheckIsListed` fails when a check is
written but not listed, or when a type isn't a `CheckList` and is named …Checks or …Tests, or has a check in it. A
check can use only `FinanceCore`'s public API, on a made-up household: `Tests/EngineChecks/Sample.swift`, the demo
(`Demo.make(today:)`), or data built in the check. In the checks, `Demo.make` makes the demo once for each day and
hands out copies, all with the same ids (`Tests/EngineChecks/DemoHousehold.swift`): a check that needs a demo made
anew calls `FinanceCore.Demo.make`. Checks run at the same time as each other, so one that writes
files or opens a socket does it in a folder of its own, with a UUID in its name, as the others do.

### Before each push

Turn on the pre-push hook once per clone (it covers every worktree):

```bash
git config core.hooksPath scripts/git-hooks
```

From then on `git push` builds what you're pushing in release mode, runs all the checks, and stops the push if the
build or a check fails, listing what failed. It checks the commits being pushed, not uncommitted edits. A push that
changes nothing the checks read (`Sources`, `Tests`, `Package.swift`, `docs/app-states.md` and
`docs/example-receipt.json`) goes straight through. So does a commit whose files passed before. Otherwise expect
one to three minutes, most of it the build. Skip the hook for one push with `git push --no-verify`.

### On GitHub

GitHub runs the workflow `.github/workflows/checks.yml` on `main`, on pull requests, and on any branch when you start
it by hand from the Actions tab (Run workflow). On pull requests only the three jobs on GitHub's Linux machines run,
and only when the pull request changes something they build or read: GitHub's Macs are often all busy, and the Mac jobs were cancelled
before they started about one run in five. The hook above does what the first Mac job does.

- **Checks**, on a Mac, not on pull requests: everything built in release mode with the toolchain the app is
  developed with, then the checks.
- **Builds with Xcode 26**, on a Mac, not on pull requests: `scripts/build-app.sh` with the previous Xcode. Its
  compiler gives up on long chained expressions the newer one gets through ("unable to type-check this expression in
  reasonable time"). When it does, split the expression into steps with the types written out.
- **Checks on Linux**: `FinanceCore` and the checks, built and run in the official Swift image of the same version.
  It shows whether the engine is still able to run off the Mac, as a helper program for a version of the app on
  Windows or Linux.
  Only the engine and the checks are built there: the app (SwiftUI and AppKit) and the connector are Mac-only. Off
  the Mac the engine keeps the Wealthsimple sign-in in memory instead of the Keychain, deletes a removed profile's
  folder instead of moving it to the Trash, and uses Glibc for the assistant socket. Anything Apple-only in
  `FinanceCore` (Security, Darwin, `FileManager.trashItem`) goes behind `#if canImport(…)`, with the Mac's
  behaviour kept as it is.
- **Checks on Android**: the same, built with the Swift SDK for Android and run on an Android emulator
  (`scripts/android-checks.sh`).
- **Android app**: the phone app in `android/`, built, with its unit tests and its Compose tests on an emulator
  ([docs/android.md](docs/android.md)).

A job that shows as cancelled with no steps never got a machine from GitHub. Re-run it; there's nothing to fix.

Some of GitHub's machines take twice as long as others, so a job's time limit has to fit the slowest: 45 minutes for
the Linux checks and 60 for the Android ones.

## The guide

`site/` is Financy's guide, published at <https://rjdestigter.github.io/financy/>. It's an
[Astro Starlight](https://starlight.astro.build) site: each page is a Markdown file in `site/src/content/docs`, the
sidebar is set in `site/astro.config.mjs`, and the screens are in `site/src/assets/screens`. The Pages workflow
builds it on every pull request that touches it, and publishes it when it changes on `main`.

To see it while you write, you need Node 24:

```bash
cd site
npm ci --ignore-scripts
npm run dev
```

Then open the address it prints (it ends in `/financy/`). Take new screens from the demo household (Profile › New
Demo Profile, or **Try a sample household** on the welcome screen), in a test copy as described above, at the window's
default size; save them as JPEGs about 1600 pixels wide. A copy opened in the background (`FINANCES_BACKGROUND=1`)
can be pictured where it is, behind other windows, with `screencapture -x -o -l<window id>`. The developer
documents stay in `docs/`; the guide links to them on GitHub.

## Rules for what goes in

- **Made-up data only.** Nothing in the repository may come from anyone's real finances: no real balances, pay,
  mortgage or pension figures, birth dates, employers, payees, or account and card numbers. That holds for code,
  checks, documents, screenshots, commit messages and pull requests. When a bug shows up on a real data file,
  reproduce it with made-up values before writing its check. Banks' file formats and the public tax rules are
  fine.
- **One change per commit, and one subject per pull request.** Branch from `main`. Say in the commit message what
  changed and why, in plain words.
- **Financy never moves money.** It forecasts and records. No screen, and no tool an AI assistant can call, may
  pay anything or make a transfer at a bank.
- **An assistant sees only what it's been allowed to.** Tools that add what the person hands over answer without
  balances or amounts from the rest of the data, unless the person has turned on Settings › AI assistants › "see
  balances, transactions and the budget". A new tool follows the same rule.
- **A new screen starts as a design**, agreed before the code. Screens are built only from the colours, type
  sizes, spacing and shared pieces in `Sources/Financy/DesignSystem.swift`.
- **Plain words in the app.** Say what something is the way you'd say it to someone at the kitchen table:
  "Scheduled", not "recurring rules".
- **Say what's an estimate.** A new figure that rests on tax rules or assumptions says so on screen, the way the
  Pay and Plan screens do (`Disclaimer` in `FinanceCore`).

## Updating the tax tables each year

Pay, income tax and the retirement plan use figures the government changes every January, and sometimes in July.
They're in Swift, one file per year: `Sources/FinanceCore/TaxTables<year>.swift`. Until a year's figures are added,
the app carries the newest ones forward and says so on the Pay screen.

### 1. Payroll: `TaxTables<year>.swift`

The source is the CRA's *Payroll Deductions Formulas* (T4127) for the new year, published each December. Copy the
newest year's file, rename `y<year>`, and change the figures. Federal tax, CPP and EI are `PayrollTables` fields:

| Field | What it is |
|---|---|
| `fedThresholds`, `fedRates`, `fedK` | The federal brackets: where each starts (A), its rate (R) and its constant (K), table 8.1 |
| `bpafMax`, `bpafMin` | The federal basic personal amount, before and after it's reduced for high incomes |
| `cea` | The Canada employment amount |
| `ympe`, `yampe`, `cppExemption` | CPP's yearly maximum pensionable earnings, the second ceiling for CPP2, and the basic exemption |
| `cppRate`, `cppBaseRate`, `cppMax`, `cppBaseMax` | The CPP rate and the most an employee pays in the year, in total and for the base part alone |
| `cpp2Rate`, `cpp2Max` | The same for the second contribution |
| `eiRate`, `eiMax` | The EI premium rate and the most an employee pays |

Each province and territory but Quebec has a `ProvincialTables` in `provinces`:

| Field | What it is |
|---|---|
| `thresholds`, `rates`, `k` | Its brackets: thresholds (A), rates (V) and constants (KP), table 8.1 |
| `basic` | Its basic personal amount, table 8.2: `.fixed`, Manitoba's `.phasedOut` (BPAMB), or Yukon's `.federal` (BPAYT) |
| `supplementalFrom` | Alberta's supplemental credit (K5P) starts above this much in credits |
| `employmentAmount` | Yukon's Canada employment amount (K4P) |
| `surtax`, `healthPremium` | Ontario's surtax steps (V1) and health premium (V2) |
| `reduction` | British Columbia's or Ontario's tax reduction (S): the amount, and for British Columbia the income range |

`seniors` holds what people 65 or older and pensioners claim on a return, which payroll leaves to the TD1 forms:
for the federal government and each province and territory, a `SeniorAmounts` with the age amount (`age`), the net
income it's cut by 15% above (`ageFrom`), and the pension income amount (`pension`); Saskatchewan's senior
supplementary amount goes in `supplementary`. Take them from the year's TD1 forms (TD1, TD1AB, TD1BC and so on),
which come out in December; until then, index last year's by each province's own factor and say so beside them.

A change announced during the year is usually withheld at a prorated rate from the first pay in July (the CRA's
July edition of T4127). The year's own figures go in `provinces`, for the tax on the whole year; what employers
withheld with goes in `withheld`, one entry per part of the year (see `TaxTables2026.swift`).

Then make `PayrollTables.year(_:_:)` return the new tables for that year and carry them forward for later ones.

### 2. Retirement: `Sources/FinanceCore/Retirement.swift`

- The retirement plan works in today's dollars, so its tax and the CPP estimate use the current year's tables
  (`PayrollTables.year(today.year, …)`). Nothing to change there; a year with no tables yet uses the newest.
- `RetirementAssumptions`: the defaults for the most CPP pays at 65, full OAS, and where the OAS clawback starts,
  from canada.ca. A plan whose owner has changed these on the Plan screen keeps its own figures; every other plan
  picks up the new defaults.
- `RetirementRules.rrifFactor`: the CRA's prescribed RRIF factors ("Chart – Prescribed factors"). They rarely
  change. `RetirementRules.lifMaximumFactor` uses 6%, the floor in most provinces' LIF formula; if long-term
  Government of Canada bond rates rise above 6%, it needs that year's rate.
- `SeniorsSupplements`: GIS and the provincial supplements. GIS's base and top-up come from the published
  maximums and income limits on canada.ca's "Old Age Security payment amounts"; Ontario's GAINS rate tables list GIS
  by income too, and `SeniorsChecks.formulas` checks against rows of them, so update those rows with the figures.
  The Alberta Seniors Benefit changes each July 1 (alberta.ca), GAINS each July (ontario.ca), and Saskatchewan's
  Seniors Income Plan when its page says so (saskatchewan.ca).

### 3. Check it

- Compare salaries against the CRA's Payroll Deductions Online Calculator for the new year: three made-up ones
  in every province and territory, as in `ProvincialTaxChecks.matchesTheCRACalculator`, and a few after CPP and EI
  reach their maximums. Put the new year's figures in that check.
- `ProvincialTaxChecks.tablesHoldTogether` checks every bracket's constant against its rates and thresholds, which
  catches most figures typed wrong.
- Run all the checks. Ones that name a year's figures will tell you what else moved.

### Holidays

Holidays are worked out by rule (`Sources/FinanceCore/Holidays.swift`), so nothing changes from year to year.
When a province adds, drops or moves a holiday, change its entry there and the dates in `ProvinceChecks`.

### What's planned

Quebec's tax rules, and moving all of these figures out of Swift into one data file per year, so a new year
becomes a change to data that can be reviewed line by line.

## Sending a change

Open a pull request against `main` that says what changed, why, and how you checked it. Say that the checks
passed (the pre-push hook runs them). If the change shows on screen, say which screens you looked at; a screenshot
helps, taken from the demo household, never from your own data.
