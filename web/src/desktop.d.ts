import type { AssistantLine } from "./application/assistant/desk.ts"
import type { ConnectingApps } from "./application/assistant/connecting.ts"
import type { Documents } from "./application/documents.ts"
import type { DownloadsFolder } from "./application/downloads.ts"
import type { Wealthsimple } from "./application/investments/wealthsimple.ts"
import type { WhereKept } from "./application/where-kept.ts"
import type { KeptLines } from "./infrastructure/activity/lines.ts"
import type { RawFolder } from "./infrastructure/household-file/folder.ts"

export interface MenuBarLine {
  readonly text: string
  readonly isWarning: boolean
  readonly command: string
}
export interface InMenuBar {
  /** The figure alone. */
  readonly title: string
  readonly heading: string
  readonly isWarning: boolean
  /** What belongs together, with a name for it if it needs one. */
  readonly groups: ReadonlyArray<{ readonly name?: string; readonly lines: ReadonlyArray<MenuBarLine> }>
}

/** What the desktop app adds to the page. Missing in a browser. */
export interface Desktop {
  /** Without `alone`: there's one window, so nobody else to wait for, and what `work` gives wouldn't survive the crossing. */
  readonly folder: Omit<RawFolder, "alone">
  /** What was changed, kept apart from the household and only on this computer. */
  readonly activity: KeptLines
  /** Bank files in Downloads, which can only be read. */
  readonly downloads: DownloadsFolder
  /** Copies of bills and pay statements, beside the household's file. */
  readonly documents: Documents
  /** Where all of it is, to see and to go to. */
  readonly whereKept: WhereKept
  /** Light, dark, or as the computer has it, for the title bar and the menus. */
  readonly appearance: { readonly show: (appearance: "system" | "light" | "dark") => void }
  /** Wealthsimple, to read from. Its tokens stay on the other side of this. */
  readonly wealthsimple: Wealthsimple
  /** The menus along the top of the window or the screen. They show which screens there are, and tell what was chosen in them. */
  readonly menu: {
    /** Nothing while no household is open, and then nothing that needs one can be chosen. */
    readonly show: (screens: { readonly shown: ReadonlyArray<string>; readonly hidden: ReadonlyArray<string> } | undefined) => void
    /** Gives the way to stop listening. */
    readonly onChosen: (run: (command: string) => void) => () => void
  }
  /** What's safe to spend, in the menu bar or by the clock. Its lines run a command, as the menus do. */
  readonly menuBar: { readonly show: (now: InMenuBar | undefined) => void }
  /** What an assistant asks, through its connector. */
  readonly assistant: AssistantLine
  /** Tells an AI app on this computer how to start that connector. */
  readonly connecting: ConnectingApps
  /** `work` says whether everything is saved. */
  readonly beforeClosing: (work: () => Promise<boolean>) => void
}

declare global {
  interface Window {
    readonly financyDesktop?: Desktop
  }
}
