# Financy on Android: the phone bridge

The Android app (epic #424) reuses the engine, `FinanceCore`, compiled with Swift's Android SDK. Its Kotlin screens
reach the engine only through `FinanceMobile`: a handful of C functions that take and give JSON text. Each call is a
thin wrapper over what the Mac app does for the same thing, so the phone shows the same figures and records changes the
same way. There are no money rules in the bridge.

The bridge reads and writes no files. The phone hands it the data file's bytes and takes back the bytes to save; where
the file lives, and not saving over a change made elsewhere, are the phone app's job.

This page is the contract. `Tests/EngineChecks/MobileChecks.swift` checks every call on the demo household, and
`MobileChecks.contractShape` pins every field name below: change one only with the contract's version.

## The C functions

Text is UTF-8 and NUL-terminated. Every string a function returns is the caller's, given back with `financy_free`;
bytes are given back with `financy_free_bytes`. Kotlin calls them through a small JNI shim (`android/app/src/main/c/financy_jni.c`).

| Function | What it does |
|---|---|
| `char *financy_version(void)` | The contract's version and the data file version this build reads. |
| `char *financy_open(const uint8_t *bytes, int64_t length, const char *today)` | Opens a data file's bytes as a session. |
| `char *financy_demo(const char *today)` | Opens the made-up demo household, for "Try with a made-up household". |
| `char *financy_call(int64_t session, const char *request)` | One call on a session (below). |
| `uint8_t *financy_bytes_to_save(int64_t session, int64_t *length)` | The data file's bytes, as the Mac writes them. NULL for a session that isn't open. |
| `void financy_close(int64_t session)` | Ends a session. Its number is never given out again. |
| `void financy_free(char *)`, `void financy_free_bytes(uint8_t *)` | Give back what the functions above returned. |

A session is a number. A wrong or closed one is refused with `noSession`; it never crashes the app. Calls on one
session are taken one at a time, from any thread.

## Answers

Every answer is one JSON object:

```json
{"ok": true, "result": {…}}
{"ok": false, "error": {"code": "notFound", "message": "Nothing expected has that id. It may have been recorded or changed since."}}
```

`message` is a plain sentence the phone can show. `code` is one of:

| Code | When |
|---|---|
| `badRequest` | Not JSON, a field missing or of the wrong kind, a date that doesn't exist. |
| `unknownCall` | No call has that name. |
| `noSession` | The session isn't open. |
| `newerFile` | A newer Financy wrote the file. `error.version` is its version. Nothing is opened. |
| `unreadableFile` | The bytes aren't a data file Financy can read. |
| `notFound` | No item, account or category has that id. |
| `notAllowed` | The engine won't do it: marking interest, skipping something overdue, marking a skipped item. |
| `invalid` | The values don't hold: an amount of zero or past $1,000,000,000, a date after today, a receipt that doesn't add up. |
| `undoStale` | That change can't be undone any more: something has changed since. |
| `internal` | Anything else. |

**Values.** Money is whole cents, as integers, with the sign the Mac uses (money out and debts negative). Days are
`"yyyy-mm-dd"`, months `"yyyy-mm"`. Ids are strings. A field that's absent means there's none. Keys are camelCase.

## Opening

`financy_version` answers `{"contract": 1, "fileVersion": 5}`. Check `contract` once when the library loads.

`financy_open` and `financy_demo` answer `{"session": 1, "today": "2026-12-07", "fileVersion": 5, "dirty": false}`.
Opening brings an older file up to date (`AppData.bringUpToDate`), as the Mac does; `dirty` is true when that changed
anything. A file a newer Financy wrote is refused with `newerFile`, as the Mac refuses it.

## Calls

A request is `{"call": "<name>", …its fields}`. Any request can carry `"today"`: when it's later than the session's day,
the session moves on to it (and brings the data up to date for it, as the Mac does on a new day). It never moves back.

### Reading

| Call | Fields | Result |
|---|---|---|
| `context` | | `today`, `accounts`, `categories`: what the forms pick from. |
| `overview` | | The Overview screen's figures. |
| `upcoming` | `days` | What's expected from today through `days` from now (at most to the forecast's end), across all accounts. |
| `ledger` | `account`, `from`, `through` | Cash flow for one account: recorded rows through today, then expected ones. |
| `budget` | `month` (optional, this month without it) | The month's pace, until payday and the money set aside. |

`context.accounts[]`: `id`, `name`, `kind` (`chequing`, `savings`, `cash`, `creditCard`, `mortgage`, `loan`,
`investment`, `asset`), `isDebt`, `countsAsCashOnHand`, `takesEntries` (whether `record` takes it: not the mortgage,
whose payments are marked paid), `balance` (today's, as the screens show it).
`context.categories[]`: `id`, `name`, `path` ("Food › Groceries"), `parentID`, `isIncome`, `archived`.

`overview`: `today`, `cashOnHand`, `cardsOwed` (positive), `netWorth`, `safeToSpend` (the menu bar's figure: Budget's
"Until payday", or what's left of the month), `nextPay` (`date`, `amount`), `lookAheadDays`, `lowPoint` (the main
chequing account's lowest balance within the look-ahead days: `accountID`, `date`, `balance`, `alert`, `belowAlert`,
`tightFrom`), `belowZero` (the first day within them it goes below zero), `toReview`.

`upcoming`: `today`, `through` (no later than the forecast goes), `items[]`, by date:

| Field | Meaning |
|---|---|
| `id` | Pass it to `markPaid`, `skip` or `unskip`. |
| `date`, `due` | When it's expected, and the day it's scheduled for (or moved to by hand), before a weekend moves it: the day it was due when late. |
| `name`, `detail`, `amount` | As the Mac lists it. |
| `accountID`, `toAccountID`, `categoryID` | Where it moves money: a transfer has `toAccountID`. |
| `source` | `rule` (a scheduled item), `mortgagePayment`, `mortgageExtra`, `cardPayment`, `interest`, `retirement`, `budget`. |
| `isLate`, `isEstimate`, `isTransfer` | Overdue; an estimated bill; a move between accounts. |
| `skipped` | Skipped: listed so it can be put back. Not in the balances. |
| `canMark`, `canSkip` | Whether "Mark as paid" and "Skip this one" apply, by the Mac's rules. |
| `verb` | "paid", "received" or "done", for "Mark as …". Absent for interest and the budget. |

`ledger`: `account`, `from`, `through`, `forecastThrough` (expected rows stop there), `rows[]`: `id`, `date`, `name`,
`detail`, `amount` (from this account's side), `balance` (the bank's after a recorded row, the forecast's for an
expected row's day), `status` (`cleared`, `needsCategory`, `scheduled`, `estimate`), `categoryID`, `isTransfer`,
`transactionID` (recorded rows), `itemID` (expected rows, for `markPaid` and the rest), `skipped`, `isManual` (typed in
by hand).

`budget`: `month`, `income`, `budgeted`, `spent`, `scheduled`, `yoursToSpend`, `left`, and:

- `pace`: `status`, `expectedByToday`, `daysLeft`, `perWeek`, `dayOfMonth`. `status` is `{"kind": …}` with `kind` one
  of `ahead`, `finished` (with `left`), `over` (with `by`), `fast` (with `by`, and `mostly`: the category most of it is
  in), `slow` (with `by`), `onPace`, `nothingToSpend`.
- `untilPayday`, for this month only, when a pay comes before it ends: `payday`, `pay`, `days`, `toSpend`, `perDay`, `toSavings`,
  `goingOut[]` (`id`, `date`, `name`, `amount`, `isPaid`).
- `pots[]`, money set aside: `categoryID`, `name`, `path`, `monthly`, `balance`, `spentThisMonth`, `target`, `due`,
  `short`, `neededMonthly`, `onTrack`.

### Changing

| Call | Fields | What it does |
|---|---|---|
| `markPaid` | `itemID`, `amount` (optional), `date` (optional, today or earlier) | Records an expected item as having happened, as the Mac's "Mark as paid". A different amount is recorded whole, without a bill's lines. |
| `skip` | `itemID` | Skips one occurrence of a scheduled item, as "Skip this one". Not one that's overdue. |
| `unskip` | `itemID` | Puts a skipped occurrence back. |
| `record` | `kind` (`spending`, `income`, `transfer`), `accountID`, `toAccountID` (transfers), `amount` (positive), `date` (today or earlier), `payee`, `categoryID`, `memo` | Records a transaction typed in, matched to a scheduled item the way the Mac matches one. A transfer records both sides. |
| `addReceipt` | `receipt`: a receipt in the [receipt file format](receipt-format.md) | Checked as a receipt file is (lines and taxes add up to the total). Matched to its transaction, or kept waiting for the statement with it. |
| `recordDue` | | Records the items set to record themselves that came due, as the Mac does when it opens. |
| `undo` | `token` | Takes back the last change. |

Each answers `undo` (the token that takes it back; none for `recordDue`), `dirty`, and what it did: `markPaid` the
`transactionIDs`, `date` and `amount` recorded; `record` the `transactionIDs`; `addReceipt` the `receipt` outcome
(`kind`: `matched`, `waiting` or `updated`, with its `transactionID`); `recordDue` the `recorded[]` items (`itemID`,
`name`, `date`, `amount`).

**Undo** works as the Mac's banner: only the last change can be undone, and only while nothing else has changed the
data. Any other token is refused with `undoStale`.

**`dirty`** is true while the data differs from the bytes last handed out by `financy_bytes_to_save` (or opened).

`recordDue` waits for the guard against saving over a change made elsewhere (#434): two phones and a Mac recording
the same item on copies that have drifted apart is what it prevents. Until then the phone shouldn't call it.

## Building

`FinanceMobile` builds wherever `FinanceCore` does: on the Mac (the checks use it) and on Linux (the `linux` job in
`checks.yml` builds the checks, and with them the bridge). It uses Foundation only. The `FinanceMobile` product is a
dynamic library: on Android it's `libFinanceMobile.so`, with the Swift runtime linked in.

## The phone app

`android/` is the app: Kotlin, Jetpack Compose and Material 3, for phones running Android 9 (API 28) or later.

- **Native libraries.** The Gradle task `buildFinanceLibs` runs `scripts/android-libs.sh`, which builds
  `libFinanceMobile.so` with the Swift SDK for Android, the JNI shim with the NDK's clang, and copies the NDK's
  `libc++_shared.so` beside them, for arm64-v8a and x86_64. It needs `ANDROID_NDK_HOME`, and `SWIFT_ANDROID` when the
  `swift` on the path isn't the one the Swift SDK for Android is installed for. `-Pfinancy.jniLibs=<dir>` takes them
  ready-built instead (CI builds them in the Swift image).
- **The file.** "Open your file" picks it with the Storage Access Framework, so it can be in Google Drive, and keeps
  the permission: the app opens it again next time. Opening never writes to it. A change is saved by the Mac's rule
  (`DataFile.save`): the file is read again right before the write, and if it isn't what was last read or written,
  it's left alone. What was to be saved is kept in the app's own storage, the newer file is opened, and "Save the copy"
  puts it beside the file (`finances (copy 2026-12-07 09.05).json`). Before each write the file as it was is kept in
  the app's storage, as the Mac keeps `finances.backup.json`. `SharedFile` is the rule; `SharedFileTest` checks it.
- **"Try with a made-up household"** opens the demo household (`financy_demo`). It's never saved.

Building and testing, with JDK 17 and the Android SDK (`ANDROID_HOME`):

```bash
cd android
./gradlew :app:testDebugUnitTest            # the save rule, on the computer
./gradlew :app:assembleDebug                # the APK, native libraries included
./gradlew :app:connectedDebugAndroidTest    # the Compose tests, on a running emulator or phone
```

The "Android app" job in `checks.yml` does all three, and builds the release APK, on pull requests that change
something it reads, on `main`, and when the workflow is started by hand.

### The release APK

`./gradlew :app:assembleRelease -Pfinancy.version=0.7` builds the APK a release carries. It differs from the debug
build so it's small enough to download to a phone:

- arm64-v8a only: phones. x86_64 is for the emulator and the tests, which use debug builds.
- The native libraries are packed compressed (`useLegacyPackaging`), and unpacked once when the app is installed.
  Most of `libFinanceMobile.so` is ICU's data for Foundation (about 34 MB), which compresses well.
- `libFinanceMobile.so` exports only the bridge's `financy_*` functions, and `libc++_shared.so` is stripped.
- R8 shrinks the Kotlin and Compose code. `proguard-rules.pro` keeps `NativeBridge`, which the JNI shim finds by name.
- `versionName` is the version, and `versionCode` is MAJOR × 10000 + MINOR × 100 + PATCH (0.7 is 700), so each
  release installs over the last. Builds without `financy.version` are version `dev`, code 1.
- It's signed when `FINANCY_KEYSTORE` (a PKCS12 file, key alias `financy`) and `FINANCY_KEYSTORE_PASSWORD` are set,
  and built unsigned when they aren't.

`.github/workflows/android.yml` builds it when a release is published and attaches it as `Financy-<version>.apk`,
signed with the key in the repository's secrets `ANDROID_KEYSTORE_BASE64` and `ANDROID_KEYSTORE_PASSWORD`.
`scripts/android-signing-key.sh` makes that key, once, and sets the secrets. Without them the APK is built unsigned,
kept as the run's artifact and not attached. Every release must be signed with the same key, or phones won't install
it over the one they have.
