---
title: Your data
description: Where Financy keeps your finances, and how to back them up or move them.
---

![Settings: appearance, province and the list of accounts](../../assets/screens/settings.jpg)

## Where it's kept

- Your finances are in one file on your Mac, `~/Library/Application Support/Finances/finances.json`, with the
  previous version kept beside it as `finances.backup.json`.
- The PDFs and photos of the bills and pay statements you've added are kept beside it too, in a `Documents` folder.
- The **Profile** menu keeps separate sets of finances, each in its own file.

## A file Financy can't read

If the data file is damaged, or was edited by hand, Financy says "Financy couldn't read this data file". If a newer
version of Financy saved it, it says "This data file is from a newer Financy", and that updating the app opens it.
Either way, that notice is all you see: none of the file is shown, and Financy doesn't change the file or its backup,
and won't, until it's opened on a file it can read. Files in the Inbox folder wait there, and an AI assistant is told
why it can't help. **Show in Finder** shows the file, **Open Another Profile** (when you have more than one) switches
to another set of finances, and **Quit Financy** quits.

## Back up or move to another Mac

**Settings › Your data** shows the file in Finder and saves a copy of it. That copy, like **Profile › Export a
Copy**, is the data file alone, without the documents. To back up everything, or move to another Mac, copy the whole
folder the file is in.

## What connects to the internet

- Financy doesn't connect to a bank. You download statements and import them.
- The one exception is Wealthsimple, if you choose to sign in under Settings. Financy then reads your account
  values, holdings and activity, read-only. It uses the same private interface Wealthsimple's website does, which
  isn't an official one and can stop working without notice.
- An [AI assistant](../ai-assistants/), if you connect one, sends what it reads to its own provider. Financy itself
  sends nothing.
