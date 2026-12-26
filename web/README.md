# Financy for the web and the desktop

The rebuild of Financy in TypeScript: one app that runs in a browser and, unchanged, in Electron. The Mac and Android
apps beside it don't depend on it, and it doesn't touch their files.

**Built so far (phases 1 and 2):** money, days, holidays and schedules; a double-entry ledger; reading a version 5 file from the
Mac app; saving with a backup, and refusing to write over what it couldn't read or didn't know had changed; one window
with every account, its transactions and what's scheduled, where a balance can be set and undone. Each account shows
what's coming, its balance after each day, and how low it gets. An expected payment can be marked as paid, skipped, or moved to
another day, and an item set to record itself does so when it's due.

The forecast doesn't count these yet, and says so: transfers made as needed, the budget's plan for day-to-day spending, and the
retirement plan. A pay from a job is taken to be the same as the last one. Each comes with its own phase.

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
