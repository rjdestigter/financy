/* Connecting an AI app: it has to be told which program to start. For Claude's desktop app that's one entry in its settings file. */

/** The change to Claude's settings that a person was shown. */
export interface ToClaude {
  /** What the entry is called. */
  readonly name: string
  /** What it started before, when one that's there is pointed at this copy. */
  readonly replaces?: string
}

export type AtClaude =
  /** This copy is for checks, and leaves Claude's settings alone. */
  | { readonly kind: "notHere" }
  /** The app runs from a place that goes away, so nothing could find it later. */
  | { readonly kind: "temporary" }
  | { readonly kind: "noApp" }
  | { readonly kind: "connected" }
  | { readonly kind: "canAdd"; readonly to: ToClaude; readonly file: string; readonly isNew: boolean; readonly entry: string }
  | { readonly kind: "elsewhere"; readonly to: ToClaude; readonly file: string; readonly entry: string }
  | { readonly kind: "unreadable"; readonly file: string; readonly why: string }

export interface ToConnect {
  readonly claude: AtClaude
  /** The line for Claude Code. */
  readonly claudeCode: string
  /** The entry as most AI apps take it. */
  readonly entry: string
}

/** What the desktop app can do to connect one. */
export interface ConnectingApps {
  readonly look: () => Promise<ToConnect>
  /** Makes the change that was shown, and no other. Gives why it couldn't be made, if it couldn't. */
  readonly connectClaude: (shown: ToClaude) => Promise<string | undefined>
}
