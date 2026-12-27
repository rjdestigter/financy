import { switchFor, toolNames, wordsOf } from "../../contexts/assistance/index.ts"
import { inputSchema } from "./arguments.ts"
import { type Catalogue, fingerprintOf, type Offered } from "./relay.ts"
import { aboutSwitch } from "./tool.ts"
import { tools } from "./tools/index.ts"

/* What an assistant is told when it connects: how to use the tools, the tools themselves, and prompts a person can pick. */

const listed = (which: ReturnType<typeof switchFor>): string => {
  const all = toolNames.filter((t) => tools[t] && switchFor(t) === which)
  return `${all.slice(0, -1).join(", ")} and ${all.at(-1)}`
}

const instructions = [
  "These tools work in the user's Financy app, a personal budgeting app on this computer. Call get_finance_context first and use its category paths, catalogue item names, and billers' template line names, so lines file and link correctly. Copy amounts exactly as printed, in dollars: a receipt's lines plus taxes, and a bill's lines, must add up to the total to the cent, or it's refused. Each tool's answer says what the app did. The app opens in the background if it isn't running.",
  `${listed("reading")} show the user's own money and work only when they've turned that on in the app (Settings → AI assistants). Those change nothing.`,
  `${listed("changing")} change something in the app, which the user can undo from its banner. They have their own switch in the same place. Use them only for a change the user asked for, and say what the answer says happened.`,
  "When a tool is refused because its switch is off, the answer says where the switch is and whether Financy is asking the user about it in its own window: tell them, and try again only once they say they've turned it on. No tool here can move money.",
  "When the user wants help setting Financy up, or asks what's left to do, call get_setup_status: it says what's there and what's missing without showing any amounts, and how each missing part gets added.",
  "add_statement takes a bank or card statement you've read (a PDF or a photo of a paper one): every row as printed, with the opening and closing balance. It's refused unless the rows carry the opening balance to the closing one to the cent, so don't round, guess or leave a row out; if it's refused, read the statement again. A file from the bank's website (CSV, OFX or QFX) is better dropped on the app by the user.",
  "Once statements are in, find_regular_items lists what repeats in them (pay, rent, bills, subscriptions) that isn't scheduled yet: show the user the list, and schedule the ones they keep with schedule_regular_items. That's what gives a new household its forecast.",
  "set_up_mortgage takes a mortgage's terms off its statement (what's owed, the rate, the payment and when it's made); it's refused when the payment wouldn't cover its own interest, which means something was misread."
].join(" ")

const prompts: Offered["prompts"] = [
  {
    name: "set_up_financy", title: "Set up Financy", description: "Sets Financy up from the documents you attach: bank and card statements, pay statements, utility bills and a mortgage statement.",
    text: `Help me set up Financy. I'm attaching what I have: bank and card statements, pay statements, utility bills and, if I have one, my mortgage statement.

Start with get_setup_status and work down what's missing, the parts a forecast needs first:
- Add each bank or card statement with add_statement, every row as printed.
- Once the statements are in, call find_regular_items, show me what repeats and ask which to keep. Schedule only the ones I say, with schedule_regular_items.
- Add each pay statement with add_pay_statement, and set up each utility bill with set_up_biller.
- Set up my mortgage from its statement with set_up_mortgage, after the bank account it's paid from is in. Tell me the month it says it's paid off, so I can hold it against the statement.
- Where something has to be done in the app itself, tell me what to do and wait for me.

Don't guess a figure you can't read: ask me. When you're done, call get_setup_status again and tell me what's set up and what's left.`
  },
  {
    name: "whats_left", title: "What's left to set up?", description: "Says what's set up in Financy and what's still missing, without showing any amounts.",
    text: `Call get_setup_status and tell me, as a short list, what's set up in Financy and what's still missing, the parts a forecast needs first. For each missing part, say how it gets added: whether you can do it if I hand you the document, or it's something I do in the app.`
  },
  {
    name: "add_bank_statement", title: "Add a bank or card statement", description: "Adds the statement you attach (a PDF, or a photo of a paper one) to its account.",
    text: `Add the bank or card statement I've attached to Financy with add_statement: the account, the opening and closing balance, and every row as printed. If it's refused because it doesn't add up, read the statement again rather than changing a figure. Afterwards call find_regular_items and tell me whether anything new repeats.`
  },
  {
    name: "add_pay_statement", title: "Add a pay statement", description: "Adds the pay statement you attach, so the forecast uses your real take-home pay.",
    text: `Add the pay statement I've attached to Financy with add_pay_statement, one call for each if there are several. Call get_finance_context first. Copy every line and amount as printed. Then tell me what the app's answer says, and anything that didn't add up.`
  },
  {
    name: "add_bill", title: "Add a bill", description: "Adds the utility, phone or internet bill you attach, broken into its lines.",
    text: `Add the bill I've attached to Financy. Call get_finance_context first: if its biller is set up already, use add_bill; if it isn't, set it up from this bill with set_up_biller. Copy each line and amount as printed: they have to add up to the total. Then tell me what the app's answer says.`
  },
  {
    name: "add_receipt", title: "Add a receipt", description: "Adds the receipt you attach, item by item, filed under your categories.",
    text: `Add the receipt I've attached to Financy with add_receipt. Call get_finance_context first and use its category paths and item names. Copy each line, the taxes and the total as printed. Then tell me how it was filed.`
  }
]

const offered: Offered = {
  instructions, prompts,
  tools: toolNames.flatMap((name) => {
    const tool = tools[name], { kind } = wordsOf(name), about = aboutSwitch[kind]
    return tool === undefined ? [] : [{
      name, description: about === undefined ? tool.description : `${tool.description} ${about}`, inputSchema: inputSchema(tool.takes),
      ...(kind === "looks" || kind === "sees" ? { annotations: { readOnlyHint: true as const } } : {})
    }]
  })
}
export const catalogue: Catalogue = { ...offered, fingerprint: fingerprintOf(offered) }
