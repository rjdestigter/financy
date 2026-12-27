import type { Catalogue, Offered } from "../../application/assistant/relay.ts"

/*
 * The connector: what an AI app starts and talks to, in the Model Context Protocol, one JSON message on a line. It only passes things on. The tools,
 * the instructions and the prompts are the running app's, which also answers every call, and nothing here is kept that could go stale: an AI app can
 * keep one connector going for days, while Financy is updated or closed.
 */

export interface ConnectorPorts {
  /** The list it was built with, for while the app isn't running. */
  readonly builtIn: Catalogue
  /** The relay's own number. */
  readonly relay: number
  /** One line from the app for one line asked. Undefined when it isn't running. */
  readonly ask: (line: string) => Promise<string | undefined>
  /** Opens the app without bringing it to the front. */
  readonly openApp: () => void
  readonly wait: (milliseconds: number) => Promise<void>
  readonly send: (line: string) => void
  readonly log: (said: string) => void
}

export interface Connector {
  /** Takes in one line from the AI app and sends what it's answered. */
  readonly take: (line: string) => Promise<void>
  /** Looks whether the app offers something else than what was last given, and says so once. */
  readonly look: () => Promise<void>
}

type Fields = Readonly<Record<string, unknown>>
const fieldsOf = (x: unknown): Fields => (typeof x === "object" && x !== null && !Array.isArray(x) ? x as Fields : {})
const parsed = (line: string): unknown => {
  try {
    return JSON.parse(line)
  } catch {
    return undefined
  }
}
const textOr = <A>(x: unknown, otherwise: A): string | A => (typeof x === "string" ? x : otherwise)

const tries = 80, betweenTries = 250
const unread = "The Financy app's answer couldn't be read.", didNotStart = "The Financy app didn't start. Open it, then try again."

class Refused extends Error {
  readonly code: number
  constructor(code: number, message: string) {
    super(message)
    this.code = code
  }
}

export const connectorOver = ({ ask, builtIn, log, openApp, relay, send, wait }: ConnectorPorts): Connector => {
  let client: string | undefined, given: string | undefined, told: string | undefined, opening: Promise<void> | undefined

  const listed = async (): Promise<Catalogue | undefined> => {
    const answer = fieldsOf(parsed(await ask(JSON.stringify({ relay, list: true, client })).catch(() => undefined) ?? ""))
    if (!Array.isArray(answer.tools) || typeof answer.fingerprint !== "string") return undefined
    return {
      tools: answer.tools as Offered["tools"], fingerprint: answer.fingerprint, instructions: textOr(answer.instructions, builtIn.instructions),
      // An app from before there were any says nothing of them. An empty list means none.
      prompts: Array.isArray(answer.prompts) ? answer.prompts as Offered["prompts"] : builtIn.prompts
    }
  }
  const offered = async (): Promise<Catalogue> => await listed() ?? builtIn

  const notice = (fingerprint: unknown): void => {
    if (typeof fingerprint !== "string" || given === undefined || fingerprint === given || fingerprint === told) return
    told = fingerprint
    log("the app's tools changed")
    // The prompts are in the same fingerprint, so they may be what changed.
    for (const what of ["tools", "prompts"]) send(JSON.stringify({ jsonrpc: "2.0", method: `notifications/${what}/list_changed` }))
  }

  /** Opens the app once, however many calls are waiting for it. */
  const opened = (): Promise<void> => {
    log("opening Financy")
    return opening ??= Promise.resolve().then(openApp).then(() => wait(betweenTries)).finally(() => {
      opening = undefined
    })
  }
  const askOpening = async (line: string): Promise<string> => {
    const said = await ask(line)
    if (said !== undefined) return said
    await opened()
    for (let n = 1; n <= tries; n++) {
      const now = await ask(line)
      if (now !== undefined) return now
      if (n < tries) await wait(betweenTries)
    }
    throw new Error(didNotStart)
  }

  const call = async (tool: string, sent: unknown): Promise<object> => {
    const result = (text: string, isError: boolean): object => ({ content: [{ type: "text", text }], isError })
    try {
      const answer = fieldsOf(parsed(await askOpening(JSON.stringify({ relay, tool, arguments: sent ?? {}, client }))))
      if (typeof answer.ok !== "boolean" || typeof answer.text !== "string") throw new Error(unread)
      notice(answer.fingerprint)
      return result(answer.text, !answer.ok)
    } catch (e) {
      return result(e instanceof Error ? e.message : String(e), true)
    }
  }

  const doing = async (method: string, params: Fields): Promise<object> => {
    switch (method) {
      case "initialize": {
        const { name, title } = fieldsOf(params.clientInfo)
        client = textOr(title, undefined) ?? textOr(name, undefined)
        return {
          protocolVersion: textOr(params.protocolVersion, "2025-06-18"), capabilities: { tools: { listChanged: true }, prompts: { listChanged: true } },
          serverInfo: { name: "financy", version: `relay-${relay}` }, instructions: (await offered()).instructions
        }
      }
      case "ping": return {}
      case "tools/list": {
        const { fingerprint, tools } = await offered()
        given = fingerprint
        told = undefined
        return { tools }
      }
      case "tools/call": {
        if (typeof params.name !== "string") throw new Refused(-32602, "tools/call needs a name")
        return call(params.name, params.arguments)
      }
      case "prompts/list": return { prompts: (await offered()).prompts.map(({ description, name, title }) => ({ name, title, description })) }
      case "prompts/get": {
        const prompt = (await offered()).prompts.find((p) => p.name === params.name)
        if (!prompt) throw new Refused(-32602, `No prompt called ${textOr(params.name, "that")}`)
        return { description: prompt.description, messages: [{ role: "user", content: { type: "text", text: prompt.text } }] }
      }
      default: throw new Refused(-32601, `Unknown method ${method}`)
    }
  }

  /** The answer to one message. Undefined when it isn't one that gets one. */
  const answerTo = async (message: unknown): Promise<object | undefined> => {
    const { id, method, params } = fieldsOf(message)
    if (typeof method !== "string" || id === undefined || id === null) return undefined
    try {
      return { jsonrpc: "2.0", id, result: await doing(method, fieldsOf(params)) }
    } catch (e) {
      return { jsonrpc: "2.0", id, error: { code: e instanceof Refused ? e.code : -32603, message: e instanceof Error ? e.message : String(e) } }
    }
  }

  return {
    take: async (line) => {
      if (line.trim() === "") return
      const message = parsed(line)
      if (message === undefined) return send(JSON.stringify({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } }))
      if (!Array.isArray(message)) {
        const answer = await answerTo(message)
        return answer && send(JSON.stringify(answer))
      }
      const answers = (await Promise.all(message.map(answerTo))).filter((a) => a !== undefined)
      if (answers.length > 0) send(JSON.stringify(answers))
    },
    look: async () => notice((await listed())?.fingerprint)
  }
}
