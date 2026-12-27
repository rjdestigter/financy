# Financy for the web and the desktop

The rebuild of Financy in TypeScript: one app that runs in a browser and, unchanged, in Electron. The Mac and Android
apps beside it don't depend on it, and it doesn't touch their files.

**What it does:** everything in the [specification](https://claude.ai/artifact/TANEKvY7HHHvQWFbovHgjR) but what's listed under
"Not there yet": accounts and statements, the forecast, scheduled items, the budget, bills, pay, the mortgage, receipts,
investments and the retirement plan. The desktop app also has the parts that need a computer: assistants, Wealthsimple,
statements picked up from Downloads, copies of papers, what's safe to spend in the menu bar, and the household's file in a
folder you choose. On a phone's browser the sidebar opens over the page.

**Not there yet:** reading files from before version 5, a step that builds a budget during first-run setup, more than one
household, and sharing a file with the Android app.

```bash
npm install                                 # Node 22.18 or later
npm run dev                                 # in a browser, at http://localhost:5173
npm run desktop                             # in Electron
npm run check && npm test                   # types, then the checks
npm run e2e                                 # builds both, then drives a browser and Electron
```

Open it on another day with `?today=2026-12-07`. For Electron, `FINANCY_TODAY=2026-12-07` does the same, and
`FINANCY_FOLDER=/tmp/somewhere` keeps a test copy's household away from yours. A deployed page and an installed app have
neither. `FINANCY_MENU_BAR=1` shows what's safe to spend in the menu bar for a test copy too.

## Installing it

`npm run pack:desktop` makes `dist/packed/Financy-Desktop-<version>-…`: a disk image on a Mac (Apple silicon and Intel in
one), an installer on Windows, and a package (deb) and an AppImage on Linux. `npm run e2e:packed` then tries the packed app. Publishing a release
does both on all three and attaches them ([desktop.yml](../.github/workflows/desktop.yml)), with the release's version.

It's called **Financy Desktop**, so that it doesn't take the place of the Mac app, and keeps its household somewhere else. It
isn't signed with a bought certificate:

- **Mac:** after the first open is refused, choose **Open Anyway** in System Settings › Privacy & Security.
- **Windows:** choose **More info**, then **Run anyway**.
- **Linux:** on Ubuntu and Debian, install the package. Ubuntu 24.04 and later stop the AppImage's own sandbox, and an AI app
  can't start the connector from an AppImage, as it has no fixed place while it runs.

The browser version is the plain files in `dist/web` after `npm run build`. Any web server can give them out, from any
folder. Everyone's household stays in their own browser.

## Your file

Opening a Mac app's `finances.json` only reads it. The household is then kept, as file version 6, in this browser's own
storage or in the desktop app's folder. **The Mac and Android apps can't open a version 6 file.** Changes made there after
that don't come across by themselves. A browser can clear a site's storage, so use **Export a copy…** to keep one.

**Kept copies…**, in the menu, has what Financy put aside: the household as it was when its file changed in another tab, or
before another one was opened.

A file from before version 5 is refused: open it once in the latest Mac app first. So is one with a retirement plan where an
item still has the old "stops at retirement" mark. The Mac app takes that mark away when it next saves, after any change.

## How it's made

- [docs/domains.md](docs/domains.md): the domains, their words, and who may use whom.
- [docs/ledger.md](docs/ledger.md): entries, postings, known balances, and how a version 5 file becomes a ledger.

| Folder | Holds |
|---|---|
| `src/shared-kernel` | Money, days, ids: what every domain means the same by |
| `src/contexts` | The domains. Pure functions and types; no files, screens or clocks |
| `src/application` | Use cases: the open household as a state machine, what screens show, and the ports they need |
| `src/infrastructure` | The file format, the version 5 translation, and folders on disk and in a browser |
| `src/ui` | The screens |
| `electron` | The desktop shell: one window and a door to one folder |

`src/main.tsx` puts them together. `tests/architecture.test.ts` fails when a folder leans on one it shouldn't.

**Effect** holds the schemas (one definition is both the type and the file's format), refusals as typed values, and the
saving service. **XState** runs the open household, where the order of things matters. **React Aria** gives the controls:
of it, Base UI and Radix, it's the only one with date fields, a calendar and drag and drop that work from the keyboard.

`tests/golden` holds answers from the Swift engine for made-up schedules, every province's holidays from 2024 to 2040 and
the sample household, so the two can be compared. Checks are named by the specification's criterion ids (DM-22). Made-up
data only. [tools/mac-engine](tools/mac-engine/README.md) says how
forecasts are compared with the Mac app's, and where they differ on purpose.
