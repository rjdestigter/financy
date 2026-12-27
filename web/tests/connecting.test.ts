import { chmod, lstat, mkdir, mkdtemp, readdir, readFile, stat, symlink, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { describe, expect, it } from "vitest"
import { changed, claudeCodeLine, connectClaude, copyBeside, entryText, lookAtClaude, standingOf, type Started, staysPut } from "../src/infrastructure/connector/claude-settings.ts"

/* One entry goes into an AI app's settings file, in the file's own layout, and nothing else in it changes. The files here are made up. */

const command = "/Applications/Financy.app/Contents/MacOS/Financy", script = "/Applications/Financy.app/Contents/Resources/app.asar/dist/electron/financy-mcp.js"
const here: Started = { command, args: [script], env: { ELECTRON_RUN_AS_NODE: "1" } }
const compact = `{"command":"${command}","args":["${script}"],"env":{"ELECTRON_RUN_AS_NODE":"1"}}`
/** The entry over lines, each starting with `indent`, `unit` further in for each step, after its first. */
const over = (indent: string, unit: string, n = "\n") =>
  [`{`, `${unit}"command": "${command}",`, `${unit}"args": ["${script}"],`, `${unit}"env": {`, `${unit}${unit}"ELECTRON_RUN_AS_NODE": "1"`, `${unit}}`, "}"].join(`${n}${indent}`)
const pretty = `{
  "mcpServers": {
    "weather": {
      "command": "/usr/local/bin/weather-mcp",
      "args": ["--metric"]
    }
  },
  "preferences": {
    "theme": "dark",
    "note": "a \\"quoted\\" word, a { and a } and a , in text"
  }
}
`
const why = (text: string) => { const at = standingOf(text, here); return at.kind === "unreadable" ? at.why : at.kind }

describe("the text of a settings file", () => {
  it("is made when there's none", () => {
    for (const blank of [undefined, "", "  \n"]) {
      expect(standingOf(blank, here)).toEqual({ kind: "noFile" })
      expect(changed(blank, here)).toEqual({ name: "financy", text: `{\n  "mcpServers": {\n    "financy": ${over("    ", "  ")}\n  }\n}\n` })
    }
  })
  it("AO-50: gets the entry at the head of its list, with every other character as it was", () => {
    const { name, text } = changed(pretty, here)
    expect(name).toBe("financy")
    expect(text).toBe(pretty.replace(`"mcpServers": {`, `"mcpServers": {\n    "financy": ${over("    ", "  ")},`))
    expect(standingOf(text, here)).toEqual({ kind: "connected", name: "financy" })
    expect(() => changed(text, here)).toThrow("It's already there, as “financy”.")
  })
  it("keeps its own layout", () => {
    const after = (text: string) => changed(text, here).text
    expect(after(`{\n    "preferences": {\n        "theme": "dark"\n    }\n}\n`)).toBe(`{\n    "mcpServers": {\n        "financy": ${over("        ", "    ")}\n    },\n    "preferences": {\n        "theme": "dark"\n    }\n}\n`)
    expect(after(`{\n\t"mcpServers": {},\n\t"scale": 1.5\n}`)).toBe(`{\n\t"mcpServers": {\n\t\t"financy": ${over("\t\t", "\t")}\n\t},\n\t"scale": 1.5\n}`)
    expect(after(`{\r\n  "mcpServers": {\r\n    "weather": { "command": "w" }\r\n  }\r\n}\r\n`)).toBe(`{\r\n  "mcpServers": {\r\n    "financy": ${over("    ", "  ", "\r\n")},\r\n    "weather": { "command": "w" }\r\n  }\r\n}\r\n`)
    expect(after(`{"mcpServers":{"weather":{"command":"w"}},"on":true,"list":[1,[2,3],{"a":null}]}`)).toBe(`{"mcpServers":{"financy":${compact},"weather":{"command":"w"}},"on":true,"list":[1,[2,3],{"a":null}]}`)
    expect(after(`{"on":true}`)).toBe(`{"mcpServers":{"financy":${compact}},"on":true}`)
    expect(JSON.parse(after("{}"))).toEqual({ mcpServers: { financy: JSON.parse(compact) } })
    expect(after(`\uFEFF{"on":1e2}`)).toBe(`\uFEFF{"mcpServers":{"financy":${compact}},"on":1e2}`)
  })
  it("AO-51: points an entry of another copy here, and leaves the rest of it", () => {
    const old = "/Applications/Finances.app/Contents/MacOS/finances-mcp"
    const file = `{\n  "mcpServers": {\n    "finances": {\n      "command": "${old}",\n      "env": { "FINANCES_TODAY": "2026-12-07" }\n    }\n  },\n  "preferences": {}\n}\n`
    const { name, replaces, text } = changed(file, here)
    expect([name, replaces]).toEqual(["finances", old])
    expect(JSON.parse(text)).toEqual({ mcpServers: { finances: { command, args: [script], env: { ELECTRON_RUN_AS_NODE: "1", FINANCES_TODAY: "2026-12-07" } } }, preferences: {} })
    expect(text).toContain(`"env": {"ELECTRON_RUN_AS_NODE":"1", "FINANCES_TODAY": "2026-12-07" }`)
    expect(standingOf(text, here)).toEqual({ kind: "connected", name: "finances" })
    const moved = changed(changed(undefined, { ...here, command: "/Users/sam/Downloads/Financy", args: ["/Users/sam/Downloads/financy-mcp.js"] }).text, here)
    expect(moved).toEqual({ name: "financy", replaces: "/Users/sam/Downloads/Financy /Users/sam/Downloads/financy-mcp.js", text: changed(undefined, here).text })
  })
  it("gives way to another server of the same name", () => {
    const { name, text } = changed(`{"mcpServers":{"financy":{"command":"/usr/local/bin/something-else"}}}`, here)
    expect([name, text]).toEqual(["financy-2", `{"mcpServers":{"financy-2":${compact},"financy":{"command":"/usr/local/bin/something-else"}}}`])
    const many = Object.fromEntries(["financy", ...Array.from({ length: 11 }, (_, i) => `financy-${i + 2}`), "financy-app"].map((n) => [n, { command: "/usr/local/bin/something-else" }]))
    expect(changed(JSON.stringify({ mcpServers: many }), here).name).toBe("financy-13")
  })
  it("is left alone when it isn't sound, or its list isn't one", () => {
    for (const bad of [`{\n  "mcpServers": {},\n}`, `{ // mine\n "a": 1 }`, "[1, 2]", `{"a": `]) expect(why(bad), bad).toMatch(/isn't written the way a settings file is/)
    for (const bad of [`{"mcpServers": []}`, `{"mcpServers": null}`]) {
      expect(why(bad), bad).toMatch(/list of servers/)
      expect(() => changed(bad, here)).toThrow(/list of servers/)
    }
    // Which of two of a name counts isn't Financy's to say.
    expect(() => changed(`{"mcpServers":{"a":{}},"mcpServers":{"b":{}}}`, here)).toThrow("without disturbing the rest")
  })
  it("is written out for copying", () => {
    expect(entryText(here)).toBe(`"mcpServers": {\n  "financy": ${over("  ", "  ")}\n}`)
    expect(claudeCodeLine({ ...here, command: "/Users/sam/Sam's Apps/Financy" }, "darwin")).toBe(`claude mcp add --env ELECTRON_RUN_AS_NODE=1 --scope user financy -- '/Users/sam/Sam'\\''s Apps/Financy' ${script}`)
    expect(claudeCodeLine({ ...here, command: "C:\\Program Files\\Financy.exe", args: ["C:\\f.js"] }, "win32")).toBe(`claude mcp add --env ELECTRON_RUN_AS_NODE=1 --scope user financy -- "C:\\Program Files\\Financy.exe" C:\\f.js`)
    expect([command, "/Volumes/Financy/Financy.app/x", "/private/var/folders/ab/T/AppTranslocation/1/d/x"].map((c) => staysPut({ command: c }))).toEqual([true, false, false])
    // An AppImage unpacks itself wherever temporary files go.
    expect(["/run/user/1000/.mount_FinXy/financy-desktop", "/opt/Financy Desktop/financy-desktop"].map((c) => staysPut({ command: c, mountedAt: "/run/user/1000/.mount_FinXy" }))).toEqual([false, true])
  })
})

describe.skipIf(process.platform === "win32")("on disk", () => {
  const day = "2026-12-07", shown = { name: "financy" }
  const place = async () => {
    const folder = await mkdtemp(join(tmpdir(), "financy-connect-")), file = join(folder, "config.json")
    return { file, folder, read: () => readFile(file, "utf8"), copy: () => readFile(copyBeside(file, day), "utf8"), names: async () => (await readdir(folder)).toSorted() }
  }
  it("changes nothing for a copy that runs from somewhere temporary", async () => {
    const { file, names } = await place(), mounted = { ...here, mountedAt: "/Applications" }
    expect(await lookAtClaude(file, mounted)).toEqual({ kind: "temporary" })
    await expect(connectClaude(file, mounted, day, shown)).rejects.toThrow("somewhere temporary")
    expect(await names()).toEqual([])
  })
  it("makes nothing where the AI app isn't", async () => {
    const { folder, names } = await place(), file = join(folder, "NotInstalled", "config.json")
    expect(await lookAtClaude(file, here)).toEqual({ kind: "noApp" })
    await expect(connectClaude(file, here, day, shown)).rejects.toThrow("The app's folder isn't there.")
    expect(await names()).toEqual([])
  })
  it("keeps a copy of the file as it was, the first of the day, and who can read it", async () => {
    const { copy, file, names, read } = await place()
    expect(await lookAtClaude(file, here)).toMatchObject({ kind: "canAdd", isNew: true, to: shown })
    await connectClaude(file, here, day, shown)
    expect([await lookAtClaude(file, here), await names(), (await stat(file)).mode & 0o777]).toEqual([{ kind: "connected" }, ["config.json"], 0o600])
    await writeFile(file, pretty)
    await chmod(file, 0o640)
    await connectClaude(file, here, day, shown)
    expect([await copy(), await read(), (await stat(file)).mode & 0o777, await names()]).toEqual([pretty, changed(pretty, here).text, 0o640, ["config.before-financy-2026-12-07.json", "config.json"]])
    await writeFile(file, `{"mcpServers":{}}`)
    await connectClaude(file, here, day, shown)
    expect(await copy()).toBe(pretty)
    await writeFile(file, "{ oops")
    expect(await lookAtClaude(file, here)).toMatchObject({ kind: "unreadable" })
    await expect(connectClaude(file, here, day, shown)).rejects.toThrow()
    expect(await read()).toBe("{ oops")
  })
  it("AO-51: makes only the change that was shown, and never loses what someone else saves", async () => {
    const { copy, file, names, read } = await place(), namesake = `{\n  "mcpServers": {\n    "financy": { "command": "/usr/local/bin/something-else" }\n  }\n}\n`
    await writeFile(file, namesake)
    await expect(connectClaude(file, here, day, shown)).rejects.toThrow(/has changed since this was shown/)
    expect([await read(), await names()]).toEqual([namesake, ["config.json"]])

    await writeFile(file, pretty)
    const theirs = pretty.replace("weather", "tides")
    let saves = 0
    await connectClaude(file, here, day, shown, async () => { if (saves++ === 0) await writeFile(file, theirs) })
    expect([saves, await read(), await copy()]).toEqual([2, changed(theirs, here).text, theirs])

    await writeFile(file, pretty)
    saves = 0
    await expect(connectClaude(file, here, day, shown, async () => writeFile(file, pretty + "\n".repeat(++saves)))).rejects.toThrow(/kept changing/)
    expect([saves, await read(), await names()]).toEqual([3, `${pretty}\n\n\n`, ["config.before-financy-2026-12-07.json", "config.json"]])
  })
  it("goes to where a link leads, and leaves the link", async () => {
    const { file } = await place(), { folder } = await place(), kept = join(folder, "kept.json")
    await writeFile(kept, pretty)
    await symlink(kept, file)
    // The new one waits there too, since a link can lead to another disk.
    await connectClaude(file, here, day, shown, async () => expect((await readdir(folder)).filter((n) => n.startsWith(".kept") || n.startsWith(".config"))).toHaveLength(1))
    expect([(await lstat(file)).isSymbolicLink(), await readFile(kept, "utf8")]).toEqual([true, changed(pretty, here).text])
  })
  it("says so when it can't be opened", async () => {
    const { file } = await place()
    await mkdir(file)
    expect(await lookAtClaude(file, here)).toMatchObject({ kind: "unreadable", why: "It couldn't be opened." })
  })
})
