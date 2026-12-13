---
title: Getting started
description: Install Financy, then set it up from your bank downloads in three steps.
---

## Install

Financy needs macOS 15 or later, on an Apple silicon or Intel Mac.

1. Download the disk image from the [latest release](https://github.com/rjdestigter/financy/releases/latest).
2. Open it, and drag Financy onto Applications.
3. The first time you open it, macOS says it can't check the app, because Financy isn't signed with an Apple
   Developer ID yet. Open **System Settings › Privacy & Security**, scroll down and choose **Open Anyway**.

A release can be some way behind the code. To build the newest version yourself, see
[Build and run](https://github.com/rjdestigter/financy/blob/main/CONTRIBUTING.md#build-and-run) in the
contributing guide.

## Drop in your bank downloads

![The welcome screen: one place to drop bank downloads, with links to a sample household and to an AI assistant](../../assets/screens/welcome.jpg)

The first time it opens, Financy asks for one thing: the downloads from your bank. On your bank's website (not its
phone app), download the last 6 months of each account. Pick QFX or OFX if it's offered, often called Quicken or
Money; otherwise CSV. Drop the files on the window, or click to choose them.

Not ready to use your own? **Try a sample household** opens a made-up one, with a couple of years of activity and a
banner on every screen. **Set up my own** on that banner brings you back. **Let an AI assistant set it up** is the
other way in: see [AI assistants](../ai-assistants/).

Nothing is kept until you choose **Open Financy** at the end of setup.

## 1. Your accounts

![Setup step 1: three downloads added, making a chequing account, a credit card and a savings account](../../assets/screens/setup-accounts.jpg)

Each download makes its account, with its balance and every transaction, and says how many months it covers. Three
months is the least that shows monthly bills, so an account with less asks for an older download. No bank login is
needed, and the files stay on your Mac.

## 2. What repeats

![Setup step 2: regular items found in the downloads, each with a tick box](../../assets/screens/setup-regular.jpg)

Financy lists what repeats in those transactions: pay, rent, utilities, subscriptions and transfers, with how often
each comes and its usual amount. Untick anything that isn't regular. Anything missing can be added later under
Scheduled.

## 3. Your forecast

![Setup step 3: the chequing balance over six weeks, its lowest day, how the card is paid, and Build my budget](../../assets/screens/setup-forecast.jpg)

The next six weeks, day by day, and the day your chequing account is lowest. Each credit card asks how you pay it,
with the likely answer picked: in full each month from chequing, on the day your statements show. Change it and the
forecast redraws.

Your province or territory sets the holidays, and so the days pay and payments move to. It's shown under the
forecast with **Change** beside it, and it's in Settings later. See [Where it works](../where-it-works/) for what
each province covers.

Choose **Open Financy** to keep everything and open the app. With a few months of downloads and something
scheduled, there's also **Build my budget**: it keeps everything too, and opens the Budget with a plan for day-to-day
spending suggested from your last three months, for you to check.

## Next steps

![Overview after setup: the lowest balance, and a Next steps card with three of seven steps done](../../assets/screens/next-steps.jpg)

Overview then lists what's left, picked from what your downloads showed: a pay statement when pay was found, a
utility bill when one was, your mortgage when a mortgage payment was, an older download for an account with too
little history, a budget, and an [AI assistant](../ai-assistants/) to read PDFs. Each step opens the screen where
it's done. The list stays until it's done, or until you hide it.
