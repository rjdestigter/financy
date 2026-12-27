import { randomUUID } from "node:crypto"
import { chmod, readFile, realpath, rename, rm, stat, writeFile } from "node:fs/promises"
import { basename, dirname, join, posix, win32 } from "node:path"
import { isDeepStrictEqual } from "node:util"
import type { AtClaude, ToClaude, ToConnect } from "../../application/assistant/connecting.ts"
import { laidOut, withValueAt } from "./json-text.ts"
import type { Computer } from "./places.ts"

/*
 * The settings file of Claude's desktop app, which lists the programs it starts under "mcpServers". It's someone else's file and can hold other
 * programs' keys. So one entry changes in its text, what comes out is read back first, and it's only written over what it was worked out from.
 */

/** How this copy's connector is started. */
export interface Started {
  readonly command: string
  readonly args: readonly [string]
  readonly env: Readonly<Record<string, string>>
  /** Where this copy was unpacked for as long as it runs, when it's an AppImage. */
  readonly mountedAt?: string
}

/** What the app's connector has been called: its own script, and the program of the Mac app before it. */
const connectors = ["financy-mcp.js", "financy-mcp", "finances-mcp"]
const list = "mcpServers", usualName = "financy"

const entryOf = ({ args, command, env }: Started) => ({ command, args, env })
/** An entry as it reads in a settings file, for showing. */
export const entryText = (started: Started, name = usualName): string => `"${list}": ${laidOut({ [name]: entryOf(started) })}`

const quoted = (word: string, platform: NodeJS.Platform): string =>
  platform === "win32" ? (/^[\w.:\\/-]+$/.test(word) ? word : `"${word}"`) : /^[\w./-]+$/.test(word) ? word : `'${word.replaceAll("'", "'\\''")}'`
export const claudeCodeLine = ({ args, command, env }: Started, platform: NodeJS.Platform): string =>
  // An option has to come between --env and the name, which would be read as another pair.
  `claude mcp add ${Object.entries(env).map(([k, v]) => `--env ${k}=${v}`).join(" ")} --scope user ${usualName} -- ${[command, ...args].map((w) => quoted(w, platform)).join(" ")}`

/** Whether the app will still be here tomorrow. One opened from its disk image, or where a system runs a new download, won't. */
export const staysPut = ({ command, mountedAt }: Pick<Started, "command" | "mountedAt">): boolean =>
  !["/Volumes/", "/private/var/folders/", "/tmp/.mount_", ...(mountedAt === undefined ? [] : [`${mountedAt.replace(/\/+$/, "")}/`])].some((p) => command.startsWith(p)) && !command.includes("/AppTranslocation/")

export const claudeSettingsPath = ({ env, home, platform }: Computer): string =>
  platform === "darwin" ? posix.join(home, "Library/Application Support/Claude/claude_desktop_config.json")
    : platform === "win32" ? win32.join(env.APPDATA || win32.join(home, "AppData\\Roaming"), "Claude\\claude_desktop_config.json")
    : posix.join(env.XDG_CONFIG_HOME || posix.join(home, ".config"), "Claude/claude_desktop_config.json")

// ── What it says ────────────────────────────────────────────────────────────────────────────────────────────────────

type Fields = Readonly<Record<string, unknown>>
const isFields = (x: unknown): x is Fields => typeof x === "object" && x !== null && !Array.isArray(x)
const isBlank = (text: string | undefined): boolean => text === undefined || text.trim() === ""

type Standing =
  | { readonly kind: "noFile" | "absent" }
  | { readonly kind: "connected"; readonly name: string }
  | { readonly kind: "elsewhere"; readonly name: string; readonly starts: string }
  | { readonly kind: "unreadable"; readonly why: string }

const lastPart = (path: string): string => path.split(/[/\\]/).at(-1)!.replace(/\.exe$/i, "")
const wordsOf = ({ args, command }: Fields): ReadonlyArray<string> => [command, ...(Array.isArray(args) ? args : [])].filter((w) => typeof w === "string")

const read = (text: string): Fields | undefined => {
  try {
    const all: unknown = JSON.parse(text.replace(/^\uFEFF/, ""))
    return isFields(all) ? all : undefined
  } catch {
    return undefined
  }
}

/** Where a settings file stands. Undefined or blank is one that isn't there yet. */
export const standingOf = (text: string | undefined, started: Started): Standing => {
  if (text === undefined || isBlank(text)) return { kind: "noFile" }
  const all = read(text)
  if (!all) return { kind: "unreadable", why: "It isn't written the way a settings file is (it may have a stray comma or a comment in it), so Financy won't change it." }
  if (!Object.hasOwn(all, list)) return { kind: "absent" }
  if (!isFields(all[list])) return { kind: "unreadable", why: "Its list of servers isn't written the way one is, so Financy won't change it." }
  const entries = Object.entries(all[list]).flatMap(([name, entry]) => (isFields(entry) ? [{ name, words: wordsOf(entry), entry }] : []))
  const here = entries.find(({ entry }) => isDeepStrictEqual([entry.command, entry.args], [started.command, started.args]) && isFields(entry.env) && Object.entries(started.env).every(([k, v]) => (entry.env as Fields)[k] === v))
  if (here) return { kind: "connected", name: here.name }
  const other = entries.find(({ words }) => words.some((w) => connectors.includes(lastPart(w))))
  return other ? { kind: "elsewhere", name: other.name, starts: other.words.join(" ") } : { kind: "absent" }
}

const freeName = (all: Fields): string => {
  const taken = isFields(all[list]) ? all[list] : {}
  // One more than there are is always enough.
  return [usualName, ...Object.keys(taken).map((_, i) => `${usualName}-${i + 2}`)].find((n) => !Object.hasOwn(taken, n))!
}

export interface Change extends ToClaude {
  /** The whole file as it will be. */
  readonly text: string
}

/** The file with this copy's connector in it, and all else as it was. Fails when there's nothing to do, or it can't be done safely. */
export const changed = (text: string | undefined, started: Started): Change => {
  const at = standingOf(text, started)
  if (at.kind === "unreadable") throw new Error(at.why)
  if (at.kind === "connected") throw new Error(`It's already there, as “${at.name}”.`)
  if (at.kind === "noFile") return { name: usualName, text: `${laidOut({ [list]: { [usualName]: entryOf(started) } })}\n` }
  const before = read(text!)!, name = at.kind === "elsewhere" ? at.name : freeName(before), servers = (before[list] ?? {}) as Fields, was = (servers[name] ?? {}) as Fields
  const env = { ...(isFields(was.env) ? was.env : {}), ...started.env }
  const after = { ...before, [list]: { ...servers, [name]: { ...was, command: started.command, args: started.args, env } } }
  const entry = [list, name]
  const next = at.kind === "absent" ? withValueAt(text!, entry, entryOf(started))
    : Object.entries(started.env).reduce((t, [k, v]) => (isFields(was.env) ? withValueAt(t, [...entry, "env", k], v) : withValueAt(t, [...entry, "env"], { [k]: v })),
      withValueAt(withValueAt(text!, [...entry, "command"], started.command), [...entry, "args"], started.args))
  if (!isDeepStrictEqual(read(next), after)) throw new Error("The change couldn't be made without disturbing the rest of the file.")
  return { name, text: next, ...(at.kind === "elsewhere" ? { replaces: at.starts } : {}) }
}

// ── On disk ─────────────────────────────────────────────────────────────────────────────────────────────────────────

const isGone = (e: unknown): boolean => e instanceof Error && "code" in e && e.code === "ENOENT"
/** Undefined when it isn't there. */
const contents = async (file: string): Promise<string | undefined> => {
  const bytes = await readFile(file).catch((e: unknown) => {
    if (isGone(e)) return undefined
    throw new Error("It couldn't be opened.")
  })
  try {
    return bytes && new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes)
  } catch {
    throw new Error("It isn't text.")
  }
}
const isThere = (path: string): Promise<boolean> => stat(path).then(() => true, () => false)

/** What there is to do about Claude's settings, for showing first. */
export const lookAtClaude = async (file: string, started: Started): Promise<AtClaude> => {
  if (!staysPut(started)) return { kind: "temporary" }
  if (!(await isThere(dirname(file)))) return { kind: "noApp" }
  try {
    const text = await contents(file), at = standingOf(text, started)
    if (at.kind === "connected") return { kind: "connected" }
    if (at.kind === "unreadable") return { kind: "unreadable", file, why: at.why }
    const { name, replaces } = changed(text, started), entry = entryText(started, name)
    return replaces === undefined ? { kind: "canAdd", to: { name }, file, isNew: at.kind === "noFile", entry } : { kind: "elsewhere", to: { name, replaces }, file, entry }
  } catch (e) {
    return { kind: "unreadable", file, why: e instanceof Error ? e.message : String(e) }
  }
}

/** The copy that's kept beside it: the first of a day is from before Financy touched it. */
export const copyBeside = (file: string, day: string): string => join(dirname(file), `${basename(file).replace(/\.json$/, "")}.before-financy-${day}.json`)

const tries = 3
/**
 * Makes the change a person was shown. Whoever the file belongs to can save it at any moment, so the new one is written beside it and only takes its
 * place if it still reads as it did. `beforeReplacing` is there for tests: someone who saves it at the last moment.
 */
export const connectClaude = async (file: string, started: Started, day: string, shown: ToClaude, beforeReplacing?: () => Promise<void>): Promise<void> => {
  if (!staysPut(started)) throw new Error("Financy is running from somewhere temporary, where nothing could find it later.")
  if (!(await isThere(dirname(file)))) throw new Error("The app's folder isn't there.")
  for (let n = 0; n < tries; n++) {
    const before = await contents(file), { name, replaces, text } = changed(before, started)
    if (name !== shown.name || replaces !== shown.replaces) throw new Error("The settings file has changed since this was shown, so the change would be a different one. Look at what it would be now.")
    // A new one is the person's alone. One that was there keeps who could read it, and so does its copy.
    const mode = before === undefined ? 0o600 : (await stat(file)).mode & 0o777
    const write = async (path: string, what: string): Promise<void> => {
      await writeFile(path, what, { flag: "wx", mode: 0o600 })
      await chmod(path, mode)
    }
    // Someone who keeps it elsewhere and has a link here keeps the link.
    const to = await realpath(file).catch(() => file), copy = copyBeside(file, day), isFirst = before !== undefined && !(await isThere(copy))
    // Beside the real one, as a link can lead to another disk, and nothing is swapped from one to another.
    const fresh = join(dirname(to), `.${basename(file)}.financy-${randomUUID()}`)
    try {
      await write(fresh, text)
      if (isFirst) await write(copy, before)
      await beforeReplacing?.()
      // Nothing comes between this look and the swap, so there's next to no time for someone else to save it.
      if (await contents(file) === before) return await rename(fresh, to)
      if (isFirst) await rm(copy, { force: true })
    } finally {
      await rm(fresh, { force: true })
    }
  }
  throw new Error("The settings file kept changing while Financy was reading it. Quit the app it belongs to and try again.")
}

/** Everything the sheet that connects an AI app shows. Without a file, Claude's settings are left alone. */
export const toConnect = async (file: string | undefined, started: Started, platform: NodeJS.Platform): Promise<ToConnect> =>
  ({ claude: file === undefined ? { kind: "notHere" } : await lookAtClaude(file, started), claudeCode: claudeCodeLine(started, platform), entry: `{ ${entryText(started)} }` })
