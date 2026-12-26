import { Result } from "effect"

/*
 * The page at a bank where an account's statements are downloaded. The app only opens it in the person's browser: it never fetches it or
 * signs in.
 */

const refused = (why: string) => Result.fail(why)
const unreadable = "That isn't a web address."

/** Whether it begins with a scheme rather than a site: "example.com:8443/x" is a site with a port. */
const hasScheme = (text: string): boolean => /^\p{L}[\p{L}\p{N}+.-]*:\/\//u.test(text) || /^\p{L}[\p{L}\p{N}+-]*:/u.test(text)

/** Letters, digits, dots and dashes, and a port. A browser reads anything else its own way, so it isn't taken. */
const isSite = (text: string): boolean => /^[\p{L}\p{N}](?:[\p{L}\p{N}.-]*[\p{L}\p{N}])?(?::\d{1,5})?$/u.test(text)

/** The link that what's typed stands for, or why it can't be kept. A site alone is taken as https. */
export const readDownloadPage = (typed: string): Result.Result<string, string> => {
  const text = typed.trim(), whole = hasScheme(text) ? text : `https://${text}`
  if (text === "" || /[\s\p{C}]/u.test(text)) return refused(unreadable)
  if (!/^https:/i.test(whole)) return refused("The link must start with https://.")
  const [, site = "", rest = ""] = /^https:\/\/([^/?#]*)(.*)$/i.exec(whole) ?? []
  if (site.includes("@")) return refused("Leave your sign-in details out of the link.")
  return isSite(site) ? Result.succeed(`https://${site}${rest}`) : refused(unreadable)
}

/** The page an account's statements are on, and the site it's named by. One that's kept but wouldn't be now is none. */
export const downloadPage = (kept: string | undefined): { readonly url: string; readonly site: string } | undefined => {
  const read = kept === undefined ? undefined : readDownloadPage(kept)
  return read && Result.isSuccess(read) ? { url: read.success, site: read.success.slice("https://".length).split(/[/?#:]/)[0]!.toLowerCase().replace(/^www\./, "") } : undefined
}
