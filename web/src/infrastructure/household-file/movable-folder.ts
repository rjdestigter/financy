import { randomUUID } from "node:crypto"
import { link, readdir, readFile, realpath, rename, rm, stat, writeFile } from "node:fs/promises"
import { join, sep } from "node:path"
import { Result } from "effect"
import type { Moving, Place } from "../../application/where-kept.ts"
import { momentFromDate, type Moment } from "../../shared-kernel/index.ts"
import { read as readText } from "./codec.ts"
import type { RawFolder } from "./folder.ts"
import { alsoCalled, isCode, isFolder, nodeFolder, writeNew } from "./node-folder.ts"
import { backupName, fileName } from "./repository.ts"

/*
 * The household's file, in Financy's own folder or in one a person picked, such as one that Google Drive keeps in step. Only the file and its
 * backup go there: copies of bills stay. Nothing is lost on the way: a move copies the file, reads the copy back, notes the new place, and only
 * then gives the old file another name.
 */

/** In Financy's own folder: where the file is when it isn't there, and which folders it has been in. */
const placeName = "kept-in.json"
const noteName = "Where your data went.txt"
const mostNames = 1_000

const present = (path: string): Promise<Buffer | undefined> => readFile(path).catch((e: unknown) => {
  if (isCode(e, "ENOENT")) return undefined
  throw e
})
const savedAt = (path: string): Promise<Moment | undefined> => stat(path).then((s) => momentFromDate(s.mtime), () => undefined)
const real = (path: string): Promise<string> => realpath(path).catch(() => path)

/** Said to the person. Nothing has changed. */
class Refused extends Error {
  constructor(message: string, readonly there?: Moment) {
    super(message)
  }
}

interface Copied {
  readonly from: string
  readonly holds: Buffer
  readonly made: ReadonlyArray<Made>
}
interface Made {
  readonly at: string
  readonly holds: Buffer
}

/** Makes a file where there's none, whole or not at all, and reads it back. */
const make = async (folder: string, name: string, holds: Buffer, hardLink: typeof link): Promise<Made> => {
  const at = join(folder, name), temporary = join(folder, `.${randomUUID()}.tmp`)
  try {
    await writeNew(temporary, holds)
    await alsoCalled(temporary, at, hardLink)
  } finally {
    await rm(temporary, { force: true })
  }
  const read = await present(at).catch(() => undefined)
  if (read?.equals(holds)) return { at, holds }
  // What an app that syncs the folder put there in the meantime isn't this copy, and stays.
  if (read !== undefined) throw new Refused(`Another file took the place of the copy in ${folder}, so nothing moved. Look at ${name} there first.`)
  await rm(at, { force: true })
  throw new Refused(`The copy in ${folder} didn't read back the same, so it was taken away and nothing moved.`)
}
/** As long as they're still the copies that were made. */
const takeAway = async (made: ReadonlyArray<Made>): Promise<void> => {
  await Promise.all(made.map(async ({ at, holds }) => {
    if ((await present(at).catch(() => undefined))?.equals(holds)) await rm(at, { force: true })
  }))
}

const refuseUnreadable = (holds: Buffer): void => {
  const household = readText(holds.toString("utf8"))
  if (Result.isFailure(household)) throw new Refused(household.failure.message)
}

/** Copies the file and its backup from one folder to another that has neither. */
const copied = async (from: string, to: string, hardLink: typeof link): Promise<Copied> => {
  const holds = await present(join(from, fileName))
  if (holds === undefined) throw new Refused(`There's no Financy file at ${join(from, fileName)}.`)
  refuseUnreadable(holds)
  if ((await savedAt(join(to, fileName))) !== undefined) throw new Refused(`There's already a Financy file in ${to}.`, await savedAt(join(to, fileName)))
  if ((await savedAt(join(to, backupName))) !== undefined) throw new Refused(`There's already a ${backupName} in ${to}. Financy won't save over it: move it away or pick another folder.`)
  const backup = await present(join(from, backupName)).catch(() => {
    throw new Refused(`Financy couldn't read ${join(from, backupName)}, so nothing moved.`)
  })
  const file = await make(to, fileName, holds, hardLink)
  try {
    return { from: join(from, fileName), holds, made: [file, ...(backup === undefined ? [] : [await make(to, backupName, backup, hardLink)])] }
  } catch (e) {
    await takeAway([file])
    throw e
  }
}

/** Gives a file the name "household (before move).json", numbered when that's taken. */
const setAside = async (folder: string, name: string, why: string): Promise<string> => {
  const stem = name.replace(/\.json$/, "")
  for (let n = 1; n <= mostNames; n++) {
    const free = `${stem} (${why}${n === 1 ? "" : ` ${n}`}).json`, to = join(folder, free)
    if ((await savedAt(to)) !== undefined) continue
    try {
      // Unlike a rename, this never takes the place of one that came in between.
      await alsoCalled(join(folder, name), to)
    } catch (e) {
      if (isCode(e, "EEXIST")) continue
      throw e
    }
    await rm(join(folder, name))
    return free
  }
  throw new Error("there are too many copies in it")
}
const nothing = (at: string): never => {
  throw new Refused(`There's no Financy file at ${at}.`)
}
/** A folder the file was in, as long as something of it may still be there. */
const hasLeftovers = async (folder: string): Promise<ReadonlyArray<string>> => {
  const names = await readdir(folder).catch(() => undefined)
  return names?.some((n) => n.startsWith("household")) === false ? [] : [folder]
}
const leftBehind = /^household \(before move(?: \d+)?\)\.json$/

interface Noted {
  /** Missing when the file is in Financy's own. */
  readonly folder?: string
  /** The others it has been in, where a copy was left. */
  readonly before: ReadonlyArray<string>
}

export interface MovableFolder {
  /** The folder the file is in now, one thing after another, so nothing is saved halfway through a move. */
  readonly folder: Omit<RawFolder, "alone">
  readonly look: () => Promise<Omit<Place, "everything">>
  readonly moveTo: (folder: string) => Promise<Moving>
  readonly useTheOneIn: (folder: string) => Promise<Moving>
  readonly moveBack: () => Promise<Moving>
  readonly useCopyLeft: () => Promise<Moving>
}

/** `hardLink` is there for tests: a disk that fills up. */
export const movableFolder = (own: string, saysWhen: () => string, hardLink: typeof link = link): MovableFolder => {
  let last: Promise<unknown> = Promise.resolve()
  const inTurn = <A>(work: () => Promise<A>): Promise<A> => {
    const run = last.then(work, work)
    last = run.catch(() => undefined)
    return run
  }

  const noted = async (): Promise<Noted> => {
    const text = await present(join(own, placeName))
    if (text === undefined) return { before: [] }
    const { before, folder } = JSON.parse(text.toString("utf8")) as { readonly folder?: unknown; readonly before?: unknown }
    const been = Array.isArray(before) ? before.filter((f) => typeof f === "string") : undefined
    if (typeof folder === "string" && folder !== "") return { folder, before: been ?? [] }
    if (folder !== undefined || !been) throw new Error(`${join(own, placeName)} doesn't say which folder the file is in`)
    return { before: been }
  }
  const picked = async (): Promise<string | undefined> => (await noted()).folder
  const now = async (): Promise<RawFolder> => {
    const folder = await picked()
    return folder === undefined ? nodeFolder(own) : nodeFolder(folder, { isPicked: true })
  }
  /** Notes the new place, as long as what was copied is still what's in the file. */
  const pointAt = async (folder: string | undefined, copy?: Copied): Promise<void> => {
    try {
      if (copy && !(await present(copy.from))?.equals(copy.holds)) throw new Refused(`${fileName} was changed somewhere else while Financy was copying it, so nothing moved. Try again.`)
      const was = await noted(), before = [...new Set([...was.before, ...(was.folder === undefined ? [] : [was.folder])])].filter((f) => f !== folder)
      const fresh = join(own, `.${randomUUID()}.tmp`)
      try {
        await writeNew(fresh, JSON.stringify({ folder, before }))
        await rename(fresh, join(own, placeName))
      } finally {
        await rm(fresh, { force: true })
      }
    } catch (e) {
      await takeAway(copy?.made ?? [])
      throw e
    }
  }
  /** What's left where the file was is out of the way, with a note. The move is done by then, so what goes wrong here is only told. */
  const leave = async (from: string, why: string, to: string): Promise<Moving> => {
    try {
      if ((await savedAt(join(from, fileName))) === undefined) return { isDone: true }
      const name = await setAside(from, fileName, why)
      if ((await savedAt(join(from, backupName))) !== undefined) await setAside(from, backupName, why)
      await writeFile(join(from, noteName), `Financy keeps this household's file in another folder since ${saysWhen()}:\n${join(to, fileName)}\n\nThe copy from just before is kept here as “${name}”. Financy doesn't open it or change it.\n`)
      return { isDone: true }
    } catch (e) {
      return { isDone: true, problem: `The file is in ${to} now. Financy couldn't rename the old one in ${from}, so move it away yourself: ${e instanceof Error ? e.message : String(e)}` }
    }
  }
  const moving = (work: () => Promise<Moving>): Promise<Moving> => inTurn(() => work().catch((e: unknown): Moving => {
    if (e instanceof Refused) return { isDone: false, message: e.message, ...(e.there === undefined ? {} : { there: e.there }) }
    return { isDone: false, message: `Nothing moved. ${e instanceof Error ? e.message : String(e)}` }
  }))
  const refuseFolder = async (folder: string): Promise<void> => {
    if (!(await isFolder(folder))) throw new Refused(`Financy can't find the folder ${folder}.`)
    const [here, mine] = [await real(folder), await real(own)], current = await picked()
    if (here === (await real(current ?? own))) throw new Refused("This household's file is already kept in that folder.")
    if (here === mine || here.startsWith(mine + sep)) throw new Refused("That's where Financy keeps this household's file on this computer. Use “Keep it on this computer again”.")
  }
  /** What a move that was cut off left in Financy's own folder would be in the way for good. Nothing reads it, so it's kept under another name. */
  const clearOwn = async (): Promise<void> => {
    for (const name of [fileName, backupName]) if ((await savedAt(join(own, name))) !== undefined) await setAside(own, name, "left over")
  }
  const copyLeft = async (): Promise<{ readonly name: string; readonly at: Moment } | undefined> => {
    const names = (await readdir(own).catch(() => [])).filter((n) => leftBehind.test(n))
    const all = (await Promise.all(names.map(async (name) => ({ name, at: await savedAt(join(own, name)) })))).flatMap(({ at, name }) => (at === undefined ? [] : [{ name, at }]))
    return all.toSorted((a, b) => b.at - a.at)[0]
  }

  return {
    folder: {
      list: () => inTurn(async () => (await now()).list()),
      read: (name) => inTurn(async () => {
        const text = await (await now()).read(name)
        if (name !== fileName || text !== null) return text
        // A picked folder always had one. It may not be synced yet, or another computer took it out: that's no new household.
        const folder = await picked()
        if (folder !== undefined) throw new Error(`There's no Financy file at ${join(folder, fileName)}.`)
        return null
      }),
      create: (name, text) => inTurn(async () => (await now()).create(name, text)),
      replace: (files) => inTurn(async () => (await now()).replace(files))
    },
    look: () => inTurn(async () => {
      const { before: been, folder } = await noted(), before = (await Promise.all(been.map(hasLeftovers))).flat()
      if (folder === undefined) return { file: join(own, fileName), isMissing: false, before }
      const isMissing = (await savedAt(join(folder, fileName))) === undefined, copy = await copyLeft()
      return { file: join(folder, fileName), folder, isMissing, before, ...(copy ? { copyLeft: copy.at } : {}) }
    }),
    moveTo: (folder) => moving(async () => {
      await refuseFolder(folder)
      const from = (await picked()) ?? own
      await pointAt(folder, await copied(from, folder, hardLink))
      return leave(from, "before move", folder)
    }),
    useTheOneIn: (folder) => moving(async () => {
      const from = await picked()
      // The one that was gone is back.
      if (from !== undefined && (await real(from)) === (await real(folder)) && (await savedAt(join(folder, fileName))) !== undefined) return { isDone: true }
      await refuseFolder(folder)
      const holds = await present(join(folder, fileName))
      if (holds === undefined) throw new Refused(`There's no Financy file at ${join(folder, fileName)}.`)
      refuseUnreadable(holds)
      await pointAt(folder)
      return leave(from ?? own, "before move", folder)
    }),
    moveBack: () => moving(async () => {
      const from = await picked()
      if (from === undefined) throw new Refused("This household's file is already kept on this computer.")
      if (!(await isFolder(from))) throw new Refused(`Financy can't find the folder ${from}.`)
      refuseUnreadable((await present(join(from, fileName))) ?? nothing(from))
      await clearOwn()
      await pointAt(undefined, await copied(from, own, hardLink))
      return leave(from, "moved back to computer", own)
    }),
    useCopyLeft: () => moving(async () => {
      const copy = await copyLeft()
      if (!copy) throw new Refused("There's no copy left on this computer.")
      const from = join(own, copy.name), holds = (await present(from)) ?? nothing(from)
      refuseUnreadable(holds)
      await clearOwn()
      await pointAt(undefined, { from, holds, made: [await make(own, fileName, holds, hardLink)] })
      return { isDone: true }
    })
  }
}
