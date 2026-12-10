---
title: AI assistants
description: Connect Claude or another MCP assistant to add the documents you hand it.
---

Financy can work with an AI assistant you already use: Claude, or any other app that supports MCP. This is
optional. Choose **Let an AI assistant set it up** on the welcome screen, or **Settings › AI assistants** later.

![The assistant setup screen: connect, choose what it may do, and hand it your files](../../assets/screens/setup-assistant.jpg)

## What an assistant can add

An assistant can read what Financy can't read on its own, and add it for you:

- PDF bank and card statements
- pay statements
- utility bills
- mortgage statements
- photos of receipts

It can also add an account you have no statement for yet, such as a card you only know from its payments.

Each thing it adds shows in the app with **Undo**. A statement read from a PDF is refused unless its rows carry the
opening balance to the closing one to the cent.

## What it may see and change

Two switches set what an assistant can do. Both are off until you turn them on, during setup or in
**Settings › AI assistants**.

**Let assistants see balances, transactions and the budget.** With this off, Financy's answers still carry what an
assistant needs to file things in the right place: the names of your accounts, categories, billers and the things
you buy, how each bill is made up, and the date and total of a biller's last bill and of receipts waiting to be
matched. They don't carry your balances or your list of transactions.

**Let assistants make changes you ask for.** Lets an assistant mark something paid, skip an occurrence, file a
transaction or set a balance. Each change has Undo.

You don't have to find the switches first. When an assistant asks for something a switch that's off would allow,
Financy asks you at the top of its window: **Turn On**, or **Not Now**. Nothing is shown or changed until you
choose Turn On, and it turns the switch on for every assistant you connect. Not Now keeps Financy from asking
about that switch again for an hour.

No assistant tool can pay anything or move money.

## What leaves your Mac

What an assistant learns goes to its provider: the files you hand it, and whatever Financy answers it. Financy
itself sends nothing anywhere.

## For developers

The [assistant connector](https://github.com/rjdestigter/financy/blob/main/docs/mcp.md) page lists every tool, how
to connect by hand, and how the switches work.
