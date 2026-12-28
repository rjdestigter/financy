# Contributing to Financy

Bug reports and changes are welcome. This covers how to run the app, how to check a change, the rules for
what goes in the repository, and the yearly job of updating the tax tables.
[web/README.md](web/README.md) describes the code itself.

Financy is released under the [MIT licence](LICENCE), and a change you send is accepted under the same licence.
For anything larger than a small fix, open an issue first so the approach can be agreed before you spend time on it.

## Reporting a bug

Say what you did, what you expected and what happened, with your province and the version (Settings › About
Financy).

**Don't attach your data file or a real statement.** They hold your finances. Describe the problem with made-up
figures instead, or reproduce it in the sample household (**Try a sample household** on the welcome screen), which is
the same for everyone.

## Build and run

You need [Node](https://nodejs.org) 22.18 or later. Everything is in `web/`:

```bash
cd web
npm ci
npm run dev            # in a browser, at http://localhost:5173
npm run desktop        # in Electron
npm run pack:desktop   # makes the app to install, for the system you're on
```

## Trying a change without touching your own data

- In a browser, another address or a private window has a household of its own. `?today=2026-12-07` opens it on another day.
- `FINANCY_FOLDER=/tmp/somewhere npm run desktop` keeps the household, and all else the desktop app keeps, in that folder.
  `FINANCY_TODAY=2026-12-07` sets the day.
- Such a test copy never changes Claude's real settings, and reaches Wealthsimple only through a stand-in
  (`FINANCY_WEALTHSIMPLE`, the address of one).
- `web/src/sample/household.json` is the sample household. `web/tests/fixtures/every-shape.json` is one with
  something of every kind, in the old Mac app's format.

An installed app looks at none of these.

## The checks

```bash
npm run check                             # types
npm test                                  # the checks
npx vitest run tests/forecast.test.ts     # one file of them
npm run e2e                               # builds both, then drives a browser and Electron
npx playwright test e2e/budget.spec.ts    # one file of those, after a build
npm run e2e:packed                        # tries what pack:desktop made
```

Playwright brings its own browser: `npx playwright install chromium`, once. On Linux without a screen, put `xvfb-run -a`
before what opens Electron.

- A check is named by what must hold, with the specification's number for it when it has one ("DM-22").
- `tests/architecture.test.ts` fails when a folder leans on one it shouldn't ([web/README.md](web/README.md) has them).
- `tests/golden` holds recorded answers from the engine of the old Mac app, which isn't here any more, so they can't be
  made again. When the app should differ from them, say so in [web/docs/differences.md](web/docs/differences.md) and leave out
  those cases, rather than change an answer.

### On GitHub

- **Web** ([web.yml](.github/workflows/web.yml)) runs the types, the checks and both kinds of driving on a pull request that
  changes `web/`, and on `main`.
- **Desktop release** ([desktop.yml](.github/workflows/desktop.yml)) packs, installs and tries the app on a Mac, on Windows
  and on Linux when a release is published, and attaches the files to it. It also does so, without attaching, on a pull
  request that changes how the app is packed.
- **Pages** ([pages.yml](.github/workflows/pages.yml)) builds the guide.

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

Then open the address it prints (it ends in `/financy/`). `npm run guide-screens` in `web/`, after `npm run build:desktop`,
takes all of the guide's screens again, from made-up households (`web/tools/guide-screens.ts`). The developer documents stay
in `docs/` and `web/`; the guide links to them on GitHub.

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
- **A new screen starts as a design**, agreed before the code. Screens are built only from the colours and
  shared styles in `web/src/ui/styles.css` and the pieces in `web/src/ui`.
- **Plain words in the app.** Say what something is the way you'd say it to someone at the kitchen table:
  "Scheduled", not "recurring rules".
- **Say what's an estimate.** A new figure that rests on tax rules or assumptions says so on screen, the way the
  Pay and Plan screens do.

## Updating the tax tables each year

Pay, income tax and the retirement plan use figures the government changes every January, and sometimes in July. Until a
year's figures are added, the app carries the newest ones forward and says so on the Pay screen.

### 1. Payroll: `web/src/contexts/payroll/tables`

The source is the CRA's *Payroll Deductions Formulas* (T4127) for the new year, published each December. Copy the newest
year's file, change the figures, and add it to `published` in `index.ts`. `year-tables.ts` says what each field is; these
are the CRA's names for them:

| Field | In T4127 |
|---|---|
| `federal.brackets`, `provinces.….brackets` | Table 8.1: where each bracket starts (A), its rate (R or V) and its constant (K or KP) |
| `federal.basicMost`, `basicLeast` | The federal basic personal amount (BPAF), before and after it's reduced for high incomes |
| `federal.employmentAmount` | The Canada employment amount (CEA) |
| `ceiling`, `secondCeiling`, `exemption` | CPP's yearly maximum pensionable earnings (YMPE), the second ceiling (YAMPE), and the basic exemption |
| `canada` | CPP's rate and the most an employee pays in the year, in total and for the base part alone, the same for CPP2, and EI's |
| `quebec` | The same for QPP and QPP2, from Retraite Québec, and Quebec's EI premium |
| `provinces.….basic` | Table 8.2: `fixed`, Manitoba's `phasedOut` (BPAMB), or Yukon's `federal` (BPAYT) |
| `supplementalFrom` | Alberta's supplemental credit (K5P) starts above this much in credits |
| `employmentAmount` | Yukon's Canada employment amount (K4P) |
| `surtax`, `hasHealthPremium` | Ontario's surtax steps (V1), and that it has a health premium (V2) |
| `reduction` | British Columbia's or Ontario's tax reduction (S) |

`seniors` holds what people 65 or older and pensioners claim on a return, which payroll leaves to the TD1 forms. Take them
from the year's forms (TD1, TD1AB, TD1BC and so on), which come out in December; until then, index last year's by each
province's own factor and say so beside them.

A change announced during the year is usually withheld at a prorated rate from the first pay in July (the CRA's July edition
of T4127). The year's own figures go in `provinces`, for the tax on the whole year; what employers withheld with goes in
`withheld`, one entry per part of the year (see `2026.ts`).

### 2. Retirement: `web/src/contexts/retirement`

- The plan works in today's dollars, so its tax uses the current year's tables. Nothing to change there.
- `builtIn` in `plan.ts`: the most CPP pays at 65, full OAS, and where it starts to be paid back, from canada.ca. A plan
  whose owner has changed these keeps its own figures; every other plan picks up the new ones.
- `yearly-limits.ts`: the CRA's prescribed RRIF factors, which rarely change, and the most from a LIF, which uses 6%, the
  floor in most provinces' formula. If long-term Government of Canada bond rates rise above 6%, it needs that year's rate.
- `supplements.ts`: GIS and the provincial supplements. GIS's base and top-up come from the published maximums and income
  limits on canada.ca's "Old Age Security payment amounts". The Alberta Seniors Benefit changes each July 1 (alberta.ca),
  GAINS each July (ontario.ca), and Saskatchewan's Seniors Income Plan when its page says so (saskatchewan.ca).

### 3. Check it

- Compare salaries against the CRA's Payroll Deductions Online Calculator for the new year: made-up ones in every province
  and territory, and a few after CPP and EI reach their maximums, as in `web/tests/income-tax.test.ts`. Put the new year's
  figures there.
- The same file checks every bracket's constant against its rates and thresholds, which catches most figures typed wrong.
- Update the published rows of GIS and GAINS in `web/tests/retirement-rules.test.ts`.
- Run all the checks. Ones that name a year's figures will tell you what else moved.

### Holidays

Holidays are worked out by rule (`web/src/contexts/calendar/holidays.ts`), so nothing changes from year to year. When a
province adds, drops or moves a holiday, change its entry there and the dates in `web/tests/calendar.test.ts`.

### What's planned

Quebec's tax rules.

## Sending a change

Open a pull request against `main` that says what changed, why, and how you checked it. Say that the checks
passed. If the change shows on screen, say which screens you looked at; a screenshot
helps, taken from the sample household, never from your own data.
