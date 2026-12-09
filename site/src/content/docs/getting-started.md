---
title: Getting started
description: Install Financy, then set it up from your bank statements in four steps.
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

## Choose how to start

![The welcome screen with three choices: set up my own money, set up with my AI assistant, and look around first](../../assets/screens/welcome.jpg)

The first time it opens, Financy offers three ways in:

- **Set up my own money**: drop in your statements and go through four short steps.
- **Set up with my AI assistant**: hand an assistant your statements and PDFs, then check what it filled in. See
  [AI assistants](../ai-assistants/).
- **Look around first**: open a made-up household with a couple of years of activity. You can come back to it any
  time with **Profile › New Demo Profile**.

Nothing is kept until you choose **Open Financy** at the end of setup.

## 1. Where you live

![Setup step 1: the provinces and territories](../../assets/screens/setup-province.jpg)

Your province or territory sets the holidays, and the days pay and payments move to when one lands on a weekend or
holiday. You can change it later in Settings. See [Where it works](../where-it-works/) for what each province
covers.

## 2. Your accounts

![Setup step 2: three statements added, making a chequing account, a credit card and a savings account](../../assets/screens/setup-accounts.jpg)

Download a few months of statements from each account on your bank's website, and drop the files in. Financy reads
OFX and QFX files (often called Money, Quicken or QuickBooks downloads) and CSV files. Each statement makes its
account, with its balance and every transaction. No bank login is needed, and the files stay on your Mac.

## 3. What repeats

![Setup step 3: regular items found in the statements, each with a tick box](../../assets/screens/setup-regular.jpg)

Financy lists what repeats in those transactions: pay, rent, utilities, subscriptions and transfers, with how often
each comes and its usual amount. The ones you keep ticked go on your schedule. Anything missing can be added later
under Scheduled.

## 4. Your forecast

![Setup step 4: a six-week chart of the chequing balance with the next pay and bills](../../assets/screens/setup-forecast.jpg)

The next six weeks, day by day: your next pay, the bills due before it, and each account's lowest balance.
Choose **Open Financy** to keep everything and open the app.

## Make it sharper

An optional last step. Pay statements, utility bills, a mortgage and receipts can't be read from bank statements, so
they're added later: by hand, by dropping in a file, or through an [AI assistant](../ai-assistants/) that reads the
PDFs for you.
