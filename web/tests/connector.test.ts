import { mkdtemp, rm, stat, writeFile } from "node:fs/promises"
import { connect } from "node:net"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { afterAll, beforeAll, describe, expect, it } from "vitest"
import type { Catalogue } from "../src/application/assistant/relay.ts"
import { askApp } from "../src/infrastructure/connector/asking.ts"
import { type Listening, listenAt } from "../src/infrastructure/connector/listening.ts"
import { householdFolder, keyFile, longestSocketPath, socketPath } from "../src/infrastructure/connector/places.ts"
import { connectorOver } from "../src/infrastructure/connector/server.ts"

const offered = (fingerprint: string, more: Partial<Catalogue> = {}): Catalogue => ({
  fingerprint, instructions: `Instructions ${fingerprint}`, tools: [{ name: `tool_${fingerprint}`, description: "", inputSchema: { type: "object" } }],
  prompts: [{ name: "add_bill", title: "Add a bill", description: "Adds one.", text: "Add the bill." }], ...more
})

/** A connector, and an app that answers with `app`, which can be started and stopped. */
const between = ({ app, startsAfter = 0 }: { readonly app?: (asked: Record<string, unknown>) => unknown; readonly startsAfter?: number }) => {
  const sent: Array<Record<string, any>> = [], asked: Array<Record<string, unknown>> = [], state = { app, opened: 0, waits: 0 }
  const connector = connectorOver({
    builtIn: offered("built in"), relay: 2, log: () => undefined, send: (line) => void sent.push(JSON.parse(line)),
    openApp: () => void state.opened++,
    wait: async () => void state.waits++,
    ask: async (line) => {
      if (!state.app || (startsAfter > 0 && state.waits < startsAfter)) return undefined
      asked.push(JSON.parse(line))
      const said = state.app(asked.at(-1)!)
      return typeof said === "string" ? said : JSON.stringify(said)
    }
  })
  const take = async (message: unknown) => {
    const from = sent.length
    await connector.take(typeof message === "string" ? message : JSON.stringify(message))
    return sent.slice(from)
  }
  return { asked, connector, sent, state, take, call: async (method: string, params?: object) => (await take({ jsonrpc: "2.0", id: 1, method, params })).at(-1)! }
}

describe("what an AI app is answered", () => {
  it("offers the running app's list, and its own while there's none, without opening it", async () => {
    const off = between({}), on = between({ app: () => ({ ok: true, relay: 2, ...offered("app") }) })
    expect(await off.call("initialize")).toEqual({ jsonrpc: "2.0", id: 1, result: {
      protocolVersion: "2025-06-18", capabilities: { tools: { listChanged: true }, prompts: { listChanged: true } }, serverInfo: { name: "financy", version: "relay-2" }, instructions: "Instructions built in"
    } })
    expect((await off.call("tools/list")).result.tools[0].name).toBe("tool_built in")
    expect(off.state.opened).toBe(0)
    expect((await on.call("initialize", { protocolVersion: "2024-11-05", clientInfo: { name: "claude-ai", title: "Claude" } })).result).toMatchObject({ protocolVersion: "2024-11-05", instructions: "Instructions app" })
    expect((await on.call("tools/list")).result.tools[0].name).toBe("tool_app")
    expect(on.asked.at(-1)).toEqual({ relay: 2, list: true, client: "Claude" })
  })
  it("passes a call on with the client's name, and gives a refusal as a result", async () => {
    const { asked, call } = between({ app: ({ tool }) => ({ ok: tool === "yes", text: `said ${String(tool)}`, fingerprint: "f" }) })
    await call("initialize", { clientInfo: { name: "codex-mcp-client" } })
    expect((await call("tools/call", { name: "yes", arguments: { a: 1 } })).result).toEqual({ content: [{ type: "text", text: "said yes" }], isError: false })
    expect(asked.at(-1)).toEqual({ relay: 2, tool: "yes", arguments: { a: 1 }, client: "codex-mcp-client" })
    expect((await call("tools/call", { name: "no" })).result.isError).toBe(true)
  })
  it("says so when the app's answer can't be read", async () => {
    const { call } = between({ app: () => "{" })
    expect((await call("tools/call", { name: "x" })).result).toEqual({ content: [{ type: "text", text: "The Financy app's answer couldn't be read." }], isError: true })
  })
  it("opens the app for a call, once, and gives up after 20 seconds", async () => {
    const soon = between({ app: () => ({ ok: true, text: "there" }), startsAfter: 5 }), never = between({})
    const [answers] = await soon.take([1, 2].map((id) => ({ jsonrpc: "2.0", id, method: "tools/call", params: { name: "x" } })))
    expect(answers).toMatchObject([{ id: 1, result: { isError: false } }, { id: 2, result: { isError: false } }])
    expect(soon.state.opened).toBe(1)
    expect((await never.call("tools/call", { name: "x" })).result.content[0].text).toBe("The Financy app didn't start. Open it, then try again.")
    expect(never.state).toMatchObject({ opened: 1, waits: 80 })
  })
  it("knows the prompts", async () => {
    const own = between({ app: () => ({ ok: true, ...offered("old"), prompts: undefined }) }), none = between({ app: () => ({ ok: true, ...offered("new"), prompts: [] }) })
    expect((await own.call("prompts/list")).result).toEqual({ prompts: [{ name: "add_bill", title: "Add a bill", description: "Adds one." }] })
    expect((await own.call("prompts/get", { name: "add_bill" })).result.messages).toEqual([{ role: "user", content: { type: "text", text: "Add the bill." } }])
    expect((await none.call("prompts/list")).result.prompts).toEqual([])
    expect((await none.call("prompts/get", { name: "add_bill" })).error).toEqual({ code: -32602, message: "No prompt called add_bill" })
  })
  it("answers what it can't do with an error, and what asks nothing with nothing", async () => {
    const { call, take } = between({})
    expect((await call("ping")).result).toEqual({})
    expect((await call("resources/list")).error).toEqual({ code: -32601, message: "Unknown method resources/list" })
    expect((await call("tools/call", {})).error).toEqual({ code: -32602, message: "tools/call needs a name" })
    expect(await take("{")).toEqual([{ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } }])
    expect(await take({ jsonrpc: "2.0", method: "notifications/initialized" })).toEqual([])
    expect(await take([{ jsonrpc: "2.0", method: "notifications/initialized" }])).toEqual([])
    expect(await take("")).toEqual([])
  })
  it("tells once when the app offers something else than what was given", async () => {
    let now = "one"
    const { call, connector, sent } = between({ app: ({ list }) => (list ? { ok: true, ...offered(now) } : { ok: true, text: "", fingerprint: now }) })
    const told = () => sent.filter((m) => m.method).map((m) => m.method)
    await connector.look()
    expect(told()).toEqual([])
    await call("tools/list")
    await connector.look()
    expect(told()).toEqual([])
    now = "two"
    await connector.look()
    await connector.look()
    await call("tools/call", { name: "x" })
    expect(told()).toEqual(["notifications/tools/list_changed", "notifications/prompts/list_changed"])
    now = "three"
    await call("tools/call", { name: "x" })
    expect(told()).toHaveLength(4)
  })
})

describe("where they meet", () => {
  it("is beside the household's file, wherever the app keeps that", () => {
    const folder = householdFolder({ platform: "darwin", home: "/Users/alex", env: {} })
    expect(folder).toBe("/Users/alex/Library/Application Support/Financy/household")
    expect(socketPath(folder, "darwin")).toBe(`${folder}/finances.sock`)
    expect(householdFolder({ platform: "linux", home: "/home/alex", env: { XDG_CONFIG_HOME: "/etc/alex" } })).toBe("/etc/alex/Financy/household")
    expect(socketPath(householdFolder({ platform: "win32", home: "C:\\Users\\alex", env: {} }), "win32")).toMatch(/^\\\\\.\\pipe\\financy-[0-9a-f]{32}$/)
  })
})

describe.skipIf(process.platform === "win32")("over the socket", () => {
  let folder = "", path = "", listening: ReadonlyArray<Listening> = []
  beforeAll(async () => {
    folder = await mkdtemp(join(tmpdir(), "fin-"))
    path = join(folder, "household", "finances.sock")
  })
  afterAll(async () => {
    for (const one of listening) one.stop()
    await rm(folder, { recursive: true })
  })
  const ask = (line: string) => askApp(path, process.platform, line)

  it("finds nobody before the app is there", async () => {
    expect(await ask("x")).toBeUndefined()
  })
  it("answers a line with a line, for the owner alone, and takes away the socket an earlier run left", async () => {
    // The first is never closed, as after a crash.
    listening = [
      await listenAt(path, process.platform, async () => "old"),
      await listenAt(path, process.platform, async (line) => (line === "nobody" ? undefined : line.toUpperCase()))
    ]
    expect(await Promise.all(["one", "é".repeat(300_000)].map(ask))).toEqual(["ONE", "É".repeat(300_000)])
    expect((await stat(path)).mode & 0o777).toBe(0o600)
    expect((await stat(join(folder, "household"))).mode & 0o777).toBe(0o700)
    await expect(ask("nobody")).rejects.toThrow("The Financy app closed the connection without answering.")
    expect(process.umask()).not.toBe(0o077)
  })
  it("doesn't wait forever for an app that hangs", async () => {
    const hangs = join(folder, "household", "hangs.sock")
    listening = [...listening, await listenAt(hangs, process.platform, () => new Promise(() => undefined))]
    await expect(askApp(hangs, process.platform, "x", { within: 50 })).rejects.toThrow("The Financy app isn't answering.")
  })
  it("answers only who can read the key, where that's what guards the way in", async () => {
    const locked = join(folder, "household", "locked.sock"), key = join(folder, "household", "assistants.key"), asking = (file: string) => askApp(locked, process.platform, "one", { keyFile: file })
    expect(await asking(key)).toBeUndefined()
    const listen = () => listenAt(locked, process.platform, async (line) => line.toUpperCase(), { keyFile: key })
    listening = [...listening, await listen()]
    expect([await asking(key), (await stat(key)).mode & 0o777]).toEqual(["ONE", 0o600])
    const other = join(folder, "other.key"), closed = "The Financy app closed the connection without answering."
    await writeFile(other, "0".repeat(64))
    await expect(asking(other)).rejects.toThrow(closed)
    await expect(askApp(locked, process.platform, "one")).rejects.toThrow(closed)
    // The next run of the app has the same one.
    listening = [...listening, await listen()]
    expect(await asking(key)).toBe("ONE")
    expect([keyFile("C:\\Users\\alex\\household", "win32"), keyFile("/home/alex/household", "linux")]).toEqual(["C:\\Users\\alex\\household\\assistants.key", undefined])
  })
  it("doesn't keep who never asks anything, and takes its time to answer who does", async () => {
    const slow = join(folder, "household", "slow.sock")
    listening = [...listening, await listenAt(slow, process.platform, (line) => new Promise((resolve) => setTimeout(() => resolve(line.toUpperCase()), 150)), { toAskIn: 50 })]
    await new Promise<void>((resolve) => connect(slow).on("close", () => resolve()).write("half a line"))
    expect(await askApp(slow, process.platform, "one")).toBe("ONE")
  })
  it("goes on after a client that leaves without asking, or asks for too much", async () => {
    await new Promise<void>((resolve) => {
      const one = connect(path, () => {
        one.write("half a line")
        one.destroy()
        resolve()
      })
    })
    await expect(ask("x".repeat(20_000_001))).rejects.toThrow(/Financy app/)
    expect(await ask("still")).toBe("STILL")
  })
  it("won't listen where the path is too long, or where something else is", async () => {
    const far = join(folder, "x".repeat(longestSocketPath))
    await expect(listenAt(far, "darwin", async () => "")).rejects.toThrow(`The socket path is too long: ${far}`)
    const taken = join(folder, "taken")
    await writeFile(taken, "someone's file")
    await expect(listenAt(taken, process.platform, async () => "")).rejects.toThrow(/EADDRINUSE/)
  })
})
