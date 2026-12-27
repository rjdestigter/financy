import { createHash, randomBytes, timingSafeEqual } from "node:crypto"
import { mkdir, readFile, rm, writeFile } from "node:fs/promises"
import { dirname } from "node:path"

/*
 * A pipe on Windows is in no folder, and Node opens it to whoever can sign in, from another computer too. So what's asked there starts with a key
 * that the app keeps in the household's own folder: only who can open that gets an answer.
 */

const isKey = (text: string | undefined): text is string => text !== undefined && /^[0-9a-f]{64}$/.test(text)

/** Undefined when the app hasn't made one yet. */
export const readKey = async (file: string): Promise<string | undefined> => {
  const text = await readFile(file, "utf8").catch(() => undefined)
  return isKey(text) ? text : undefined
}

/** The key that's there, or a new one. It stays the same, so a connector never holds an old one. */
export const keptKey = async (file: string): Promise<string> => {
  const known = await readKey(file)
  if (known !== undefined) return known
  const key = randomBytes(32).toString("hex")
  await mkdir(dirname(file), { recursive: true, mode: 0o700 })
  await rm(file, { force: true })
  await writeFile(file, key, { flag: "wx", mode: 0o600 })
  return key
}

export const withKey = (key: string, line: string): string => `${key} ${line}`

const digest = (text: string): Buffer => createHash("sha256").update(text).digest()
/** What was asked, when it starts with the key. */
export const askedWith = (key: string, line: string): string | undefined => {
  const end = line.indexOf(" ")
  return end >= 0 && timingSafeEqual(digest(line.slice(0, end)), digest(key)) ? line.slice(end + 1) : undefined
}
