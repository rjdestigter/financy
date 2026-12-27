import { Result } from "effect"
import { type Day, Days, nameKey } from "../shared-kernel/index.ts"
import { type NotDealt, refuse } from "./dealing.ts"

/* Copies of bills and pay statements, kept beside the household's file on this computer. */

/** Each is called by where it is in there: "enmax/2026-12-01.pdf". Only the desktop app can keep them. */
export interface Documents {
  /** Copies a file in. What's there under that name stays, since a change that's undone goes back to it: then it gets a name of its own. */
  readonly keep: (from: string, as: string) => Promise<Copied>
  /** Lets the person pick one on this computer. Gives where it is, or undefined when they don't. */
  readonly choose: () => Promise<string | undefined>
  /** Opens a copy in the app that shows such files. Gives whether it's still there. */
  readonly open: (name: string) => Promise<boolean>
}

/** What a copy is called, or why there's none. */
export type Copied = { readonly as: string } | { readonly problem: string }

/** A file to keep a copy of. */
export interface Keeping {
  readonly from: string
  readonly as: string
}

export const documentKinds = ["pdf", "png", "jpg", "jpeg", "heic"] as const
/** "pdf" for "~/Bills/Telus.PDF". */
export const documentKind = (path: string): string => /\.([^./\\]*)$/.exec(path)?.[1]?.toLowerCase() ?? ""

/** "Telus.PDF", without the way to it. */
export const fileNameOf = (path: string): string => path.split(/[/\\]/).at(-1) ?? path

/** Where a document of a biller goes, by its day. */
export const keptAs = (from: string, biller: string, day: Day): Result.Result<Keeping, NotDealt> => {
  const kind = documentKind(from), folder = nameKey(biller).replaceAll(".", "").replace(/[^\p{L}\p{N}\p{M}]+/gu, "-").replace(/^-|-$/g, "")
  return documentKinds.some((k) => k === kind) ? Result.succeed({ from, as: `${folder || "bills"}/${Days.toIso(day)}.${kind}` })
    : refuse(`The bill's document should be a PDF or a picture, not .${kind}.`)
}
