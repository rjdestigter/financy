import Foundation

// Ready-made prompts: things to ask an assistant to do in Financy, offered by name through the connector (MCP
// prompts), so nobody has to remember a sentence. An AI app lists them where it lists what its connectors offer;
// picking one puts its text in the conversation as the person's own request.
//
// They come from the running app like the tool list does, so they stay in step with the tools they name. Each
// says what to do and in what order, and leaves how to the tools' own descriptions.

public struct AssistantPrompt: Sendable, Equatable {
    /// What the AI app calls it.
    public var name: String
    /// What the person sees in a list.
    public var title: String
    public var description: String
    /// What it says, as the person's request.
    public var text: String
}

extension AssistantTools {
    public static let prompts: [AssistantPrompt] = [
        AssistantPrompt(
            name: "set_up_financy", title: "Set up Financy",
            description: "Sets Financy up from the documents you attach: bank and card statements, pay statements, utility bills and a mortgage statement.",
            text: """
            Help me set up Financy. I'm attaching what I have: bank and card statements, pay statements, utility bills and, if I have one, my mortgage statement.

            Start with get_setup_status and work down what's missing, the parts a forecast needs first:
            - Add each bank or card statement with add_statement, every row as printed.
            - Once the statements are in, call find_regular_items, show me what repeats and ask which to keep. Schedule only the ones I say, with schedule_regular_items.
            - Add each pay statement with add_pay_statement, and set up each utility bill with set_up_biller.
            - Set up my mortgage from its statement with set_up_mortgage, after the bank account it's paid from is in. Tell me the month it says it's paid off, so I can hold it against the statement.
            - Where something has to be done in the app itself, tell me what to do and wait for me.

            Don't guess a figure you can't read: ask me. When you're done, call get_setup_status again and tell me what's set up and what's left.
            """),
        AssistantPrompt(
            name: "whats_left", title: "What's left to set up?",
            description: "Says what's set up in Financy and what's still missing, without showing any amounts.",
            text: """
            Call get_setup_status and tell me, as a short list, what's set up in Financy and what's still missing, the parts a forecast needs first. For each missing part, say how it gets added: whether you can do it if I hand you the document, or it's something I do in the app.
            """),
        AssistantPrompt(
            name: "add_bank_statement", title: "Add a bank or card statement",
            description: "Adds the statement you attach (a PDF, or a photo of a paper one) to its account.",
            text: """
            Add the bank or card statement I've attached to Financy with add_statement: the account, the opening and closing balance, and every row as printed. If it's refused because it doesn't add up, read the statement again rather than changing a figure. Afterwards call find_regular_items and tell me whether anything new repeats.
            """),
        AssistantPrompt(
            name: "add_pay_statement", title: "Add a pay statement",
            description: "Adds the pay statement you attach, so the forecast uses your real take-home pay.",
            text: """
            Add the pay statement I've attached to Financy with add_pay_statement, one call for each if there are several. Call get_finance_context first. Copy every line and amount as printed. Then tell me what the app's answer says, and anything that didn't add up.
            """),
        AssistantPrompt(
            name: "add_bill", title: "Add a bill",
            description: "Adds the utility, phone or internet bill you attach, broken into its lines.",
            text: """
            Add the bill I've attached to Financy. Call get_finance_context first: if its biller is set up already, use add_bill; if it isn't, set it up from this bill with set_up_biller. Copy each line and amount as printed: they have to add up to the total. Then tell me what the app's answer says.
            """),
        AssistantPrompt(
            name: "add_receipt", title: "Add a receipt",
            description: "Adds the receipt you attach, item by item, filed under your categories.",
            text: """
            Add the receipt I've attached to Financy with add_receipt. Call get_finance_context first and use its category paths and item names. Copy each line, the taxes and the total as printed. Then tell me how it was filed.
            """)
    ]

    /// The prompts as they go over the socket and into the fingerprint.
    public static var promptList: [[String: Any]] {
        prompts.map { ["name": $0.name, "title": $0.title, "description": $0.description, "text": $0.text] }
    }
}

extension AssistantRelay.Catalogue {
    /// The answer to MCP `prompts/list`: each prompt's name, title and description. None takes arguments.
    public var promptsListResult: [String: Any] {
        ["prompts": prompts.compactMap { p -> [String: Any]? in
            guard let name = p["name"] as? String else { return nil }
            var o: [String: Any] = ["name": name]
            if let title = p["title"] as? String { o["title"] = title }
            if let description = p["description"] as? String { o["description"] = description }
            return o
        }]
    }

    /// The answer to MCP `prompts/get`: the prompt's text as one message from the person. Nil when there's no
    /// prompt of that name.
    public func promptResult(named name: String) -> [String: Any]? {
        guard let p = prompts.first(where: { $0["name"] as? String == name }), let text = p["text"] as? String else { return nil }
        var o: [String: Any] = ["messages": [["role": "user", "content": ["type": "text", "text": text]]]]
        if let description = p["description"] as? String { o["description"] = description }
        return o
    }
}
