/** Where the household is on this computer. Only the desktop app knows, and can show it: a browser keeps it somewhere of its own. */
export interface WhereKept {
  readonly look: () => Promise<{
    /** The household's own file. */
    readonly file: string
    /** The folder with everything Financy keeps, for deleting it all. */
    readonly everything: string
  }>
  /** Opens its folder in Finder, or what the computer has for it. */
  readonly show: (which: "file" | "everything") => Promise<void>
}
