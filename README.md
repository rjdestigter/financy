# Financy

A personal finance app for the Mac, for households in Canada. It keeps your accounts, bills and pay in one place
and forecasts every account's balance day by day, so you can see a tight week coming, what the mortgage costs
you, and whether your money lasts through retirement.

Your data stays on your Mac. Financy doesn't connect to your bank, and it never moves money: it only forecasts.

[Take the tour](https://rjdestigter.github.io/financy/): every screen, with a made-up household.

## An estimate, not advice

Financy's forecasts, tax figures and retirement plan are estimates, worked out from what you've entered and
imported. They aren't tax, legal or financial advice. Check anything that matters against your own statements
and the CRA's figures, or with a professional, before you act on it.

## What it does

- **Cash flow**: every account's balance forecast day by day, from your scheduled bills, pay and transfers and
  your budget, with a warning when an account is heading below the level you set.
- **Statements**: import the files your bank offers for download (OFX, QFX or CSV). Financy skips what it already
  has, files transactions by payee, and matches them to what was scheduled.
- **Scheduled items**: pay, bills, transfers and one-time items. Dates move off weekends and your province's
  holidays the way banks and payroll move them.
- **Budget**: what's yours to spend once bills and savings are taken care of, how it's pacing, and pots for the
  costs that come once or twice a year. The forecast spends your plan, so changing it moves your balances.
- **Bills**: utility bills line by line, with an estimate of the next one from your own usage and prices.
- **Pay**: each pay statement, forecast pays with CPP, EI and income tax worked out the CRA's way, and the year's
  tax against what's been withheld.
- **Mortgage**: the schedule, each payment split into interest, principal and property tax, and what extra
  payments would save.
- **Investments**: what each account is worth, and returns and holdings for Wealthsimple accounts once you sign
  in.
- **Plan**: one forecast of all your money through retirement, for you or you and a partner, with CPP, OAS, GIS,
  pensions, tax and a home sale.
- **Receipts and items**: what you buy, with a price history for each item.

## Where it works

Pick your province or territory when you set up, or later in Settings.

| | Covered |
|---|---|
| Accounts, statements, scheduled items, budget, bills, cash flow | Every province and territory |
| Holidays, and the dates pay and payments move to | Every province and territory |
| Pay and income tax | Every province and territory but Quebec |
| Tax in retirement | Every province and territory but Quebec, with each one's age and pension income amounts |
| GIS | Everywhere |
| The province's own benefit for seniors with low income | Alberta, Ontario and Saskatchewan |
| Quebec's own tax return, QPP and QPIP | Not built |

A partner can be added to the retirement plan, with their own CPP, OAS, pensions and tax return, and pension income
split between you. Not built: TFSA or RRSP contribution room.

## Get it

Financy needs macOS 15 or later, on an Apple silicon or Intel Mac.

**Download.** Get the disk image from the [latest release](../../releases/latest), open it, and drag Financy onto
Applications. The app isn't signed with an Apple Developer ID yet, so the first time you open it macOS says it
can't check it: open System Settings › Privacy & Security, scroll down and choose **Open Anyway**. A release can
be some way behind the code here.

**Or build it yourself**, for the newest version. You need Apple's Command Line Tools (`xcode-select --install`)
or Xcode:

```bash
scripts/build-app.sh --install
```

That builds the app, copies it to Applications and opens it.

### Get it on Android

A phone version, for Android 9 or later. It isn't in the Play Store: you install it from here.

1. **Download.** On your phone, open the [latest release](../../releases/latest) and tap the `.apk` file under
   Assets.
2. **Allow the install.** Open the download. Android asks whether your browser may install apps: tap **Settings**,
   turn on **Allow from this source**, go back and tap **Install**. If Play Protect says it doesn't know the app,
   tap **More details › Install anyway**.
3. **Open your file.** Put your Financy file in Google Drive from your Mac, then in the app tap **Open your file**
   and pick it from Drive. **Try with a made-up household** shows the app without your own figures.

For a newer version, download and install the newer release the same way: it installs over the one you have and
keeps your file.

## Getting started

The first time it opens, Financy walks you through setting up:

1. Drop in 6 months of downloads from your bank. Each one makes its account, with its balance and transactions.
2. Keep the pay and bills it found repeating in them.
3. See your first six weeks' forecast, and say how each credit card is paid.

Nothing is kept until you choose **Open Financy** at the end.

Overview then lists the next steps, picked from what your downloads showed.

Or choose **Try a sample household** to open a made-up one with a couple of years of activity. You can come back to
it any time with Profile › New Demo Profile.

## Using an AI assistant

Financy can work with an AI assistant you already use: Claude, or any other app that supports MCP. This is
optional. Choose **Let an AI assistant set it up** on the welcome screen, or Settings › AI assistants later.

An assistant can read what Financy can't read on its own, such as a PDF statement, a pay statement, a utility bill,
a mortgage statement or a photo of a receipt, and add it for you. Each thing it adds shows in the app with Undo.

- What an assistant learns goes to its provider: the files you hand it, and whatever Financy answers it. Financy
  itself sends nothing anywhere.
- Two switches in Settings › AI assistants are off until you turn them on. With both off, Financy's answers
  still carry what an assistant needs to file things in the right place: the names of your accounts, categories,
  billers and the things you buy, how each bill is made up, and the date and total of a biller's last bill and of
  receipts waiting to be matched. They don't carry your balances or your list of transactions.
- **Let assistants see balances, transactions and the budget** adds exactly those to what an assistant can ask
  for. **Let assistants make changes you ask for** lets one mark something paid, skip an occurrence, file a
  transaction or set a balance.
- When an assistant asks for something a switch that's off would allow, Financy asks you in its own window
  whether to turn that switch on. Nothing is shown or changed until you choose **Turn On**.
- No assistant tool can pay anything or move money.

[docs/mcp.md](docs/mcp.md) has the details.

## Your data

- Your finances are in one file on your Mac, `~/Library/Application Support/Finances/finances.json`, with the
  previous version kept beside it as `finances.backup.json`. The PDFs and photos of the bills and pay statements
  you've added are kept beside it too, in a `Documents` folder.
- Settings › Privacy and data shows the file in Finder and saves a copy of it. That copy, like Profile › Export a Copy,
  is the data file alone, without those documents. To back up everything or move to another Mac, copy the whole
  folder the file is in.
- Financy doesn't connect to a bank. You download statements and import them.
- The one exception is Wealthsimple, if you choose to sign in under Settings: Financy then reads your account
  values, holdings and activity, read-only. It uses the same private interface Wealthsimple's website does, which isn't an
  official one and can stop working without notice.
- The Profile menu keeps separate sets of finances, each in its own file.

## Contributing

Bug reports and changes are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers building, the checks, the rules
for what goes in the repository, and how the yearly tax tables are updated.
[docs/how-it-works.md](docs/how-it-works.md) describes the code.

## Licence

Financy is released under the [MIT licence](LICENCE).
