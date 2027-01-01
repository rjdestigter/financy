/*
 * Everything an assistant can ask for, and the words for it. What each tool takes and answers is the use cases' business: here is what kind of
 * thing it is, so which switch it needs, and how it's told to the person. Nothing an assistant sends is ever in these words.
 */

/** `looks` and `adds` need no switch. `sees` shows the person's money, and `changes` changes what's recorded. */
export type ToolKind = "looks" | "adds" | "sees" | "changes"

interface ToolWords {
  readonly kind: ToolKind
  /** After "Claude asked to". Only for one that a switch allows. */
  readonly askedTo?: string
  /** After "It can". */
  readonly may: string
  /** After the assistant's name, in the history. */
  readonly did: string
}

export const tools = {
  get_finance_context: { kind: "looks", may: "see the names of your accounts, categories and items, and each biller's rates and last bill", did: "looked at the names of your accounts, categories and items" },
  get_setup_status: { kind: "looks", may: "see what's set up and what's still missing", did: "looked at what's set up" },
  list_receipts: { kind: "looks", may: "see every receipt you've added, its total and the purchase it matched", did: "looked at your receipts" },
  list_items: { kind: "looks", may: "see the items in your catalogue and how many lines each is on", did: "looked at the items in your catalogue" },
  find_regular_items: { kind: "looks", may: "find what repeats in your statements, with amounts only when it may see your money", did: "looked for what repeats in your statements" },
  add_receipt: { kind: "adds", may: "add a receipt", did: "added a receipt" },
  remove_receipt: { kind: "adds", may: "remove a receipt", did: "removed a receipt" },
  add_bill: { kind: "adds", may: "add a bill", did: "added a bill" },
  set_up_biller: { kind: "adds", may: "set up a bill that comes regularly", did: "set up a bill that comes regularly" },
  add_pay_statement: { kind: "adds", may: "add a pay statement", did: "added a pay statement" },
  set_tax_details: { kind: "adds", may: "add details for the tax estimate, like RRSP contributions", did: "changed details for the tax estimate" },
  add_statement: { kind: "adds", may: "add a bank or card statement", did: "added a bank or card statement" },
  add_account: { kind: "adds", may: "add an account", did: "added an account" },
  schedule_regular_items: { kind: "adds", may: "schedule the regular payments and income you pick", did: "scheduled regular payments or income" },
  set_up_mortgage: { kind: "adds", may: "set up your mortgage from its statement", did: "set up your mortgage" },
  get_balances: { kind: "sees", askedTo: "see your balances", may: "see your accounts' balances", did: "looked at your balances" },
  get_calendar: { kind: "sees", askedTo: "see your calendar", may: "see what happened or is expected on any day, week or month", did: "looked at the calendar" },
  get_budget: { kind: "sees", askedTo: "see your budget", may: "see a month's budget", did: "looked at the budget" },
  get_transaction: { kind: "sees", askedTo: "see a transaction", may: "see one transaction in full", did: "looked at a transaction" },
  get_retirement: { kind: "sees", askedTo: "see your retirement plan", may: "see your retirement plan and its forecast", did: "looked at your retirement plan" },
  get_investments: { kind: "sees", askedTo: "see your investments", may: "see your investments and how they've done", did: "looked at your investments" },
  check_trade: { kind: "sees", askedTo: "check a trade against your money and limits", may: "check an idea for buying or selling against your own limits, your bills ahead and your contribution room", did: "checked an idea for a trade" },
  get_mortgage: { kind: "sees", askedTo: "see your mortgage", may: "see your mortgage and when it's paid off", did: "looked at your mortgage" },
  get_pay: { kind: "sees", askedTo: "see your pay", may: "see your pay, pay days and pay statements", did: "looked at your pay" },
  get_spending: { kind: "sees", askedTo: "see where your money went", may: "see where your money went, by category, payee and item", did: "looked at where your money went" },
  get_bills: { kind: "sees", askedTo: "see your bills", may: "see your bills line by line, with your use and its price", did: "looked at your bills" },
  mark_paid: { kind: "changes", askedTo: "mark something as paid", may: "mark things as paid", did: "marked something as paid" },
  skip_occurrence: { kind: "changes", askedTo: "skip something that's scheduled", may: "skip a payment once", did: "skipped a payment, or put one back" },
  categorize_transaction: { kind: "changes", askedTo: "file a transaction under a category", may: "file transactions under a category", did: "filed a transaction under a category" },
  set_balance: { kind: "changes", askedTo: "set an account's balance", may: "set balances", did: "set a balance" },
  add_scheduled_item: { kind: "changes", askedTo: "add a scheduled payment", may: "add scheduled payments and income", did: "added a scheduled payment or income" },
  edit_scheduled_item: { kind: "changes", askedTo: "change something that's scheduled", may: "change scheduled payments and income", did: "changed a scheduled payment or income" },
  record_transaction: { kind: "changes", askedTo: "record a transaction", may: "record transactions", did: "recorded a transaction" },
  edit_transaction: { kind: "changes", askedTo: "change a transaction", may: "correct transactions", did: "corrected a transaction" },
  update_transaction: { kind: "changes", askedTo: "change a transaction", may: "change a transaction's description, category and lines", did: "changed a transaction" },
  delete_transaction: { kind: "changes", askedTo: "delete a transaction", may: "ask you to delete a transaction", did: "deleted a transaction" },
  rename_item: { kind: "changes", askedTo: "change your item catalogue", may: "rename items in your catalogue", did: "renamed an item" },
  merge_items: { kind: "changes", askedTo: "change your item catalogue", may: "merge two items into one", did: "merged two items" },
  delete_item: { kind: "changes", askedTo: "change your item catalogue", may: "delete items no line uses", did: "deleted an item" },
  add_written_as: { kind: "changes", askedTo: "change your item catalogue", may: "add how an item is written on receipts", did: "added how an item is written on receipts" },
  remove_written_as: { kind: "changes", askedTo: "change your item catalogue", may: "remove how an item is written on receipts", did: "removed how an item is written on receipts" },
  add_payee_rule: { kind: "changes", askedTo: "add a rule that files transactions", may: "add rules that file a payee's transactions", did: "added a rule for filing transactions" },
  set_budget_plan: { kind: "changes", askedTo: "change a budget plan", may: "change what you plan to spend", did: "changed what you plan to spend" },
  cover_overspending: { kind: "changes", askedTo: "cover overspending on your budget", may: "cover overspending from another category", did: "covered overspending from another category" },
  close_budget_month: { kind: "changes", askedTo: "close a month on your budget", may: "close budget months", did: "closed a budget month" },
  record_raise: { kind: "changes", askedTo: "record a raise", may: "record a raise", did: "recorded a raise" },
  update_mortgage: { kind: "changes", askedTo: "change your mortgage", may: "change your mortgage", did: "changed your mortgage" },
  manage_category: { kind: "changes", askedTo: "change your categories", may: "add, rename or move categories", did: "added, renamed or moved a category" }
} as const satisfies Readonly<Record<string, ToolWords>>

export type ToolName = keyof typeof tools
export const toolNames = Object.keys(tools) as ReadonlyArray<ToolName>
export const isTool = (name: string): name is ToolName => Object.hasOwn(tools, name)
export const wordsOf = (tool: ToolName): ToolWords => tools[tool]

/** Whether it only looks, so nothing changes by it. */
export const onlyLooks = (tool: ToolName): boolean => ["looks", "sees"].includes(tools[tool].kind)

/** What a tool did, for the history. It can be one the app no longer has. */
export const didWords = (tool: string): string => (isTool(tool) ? tools[tool].did : "used Financy")
