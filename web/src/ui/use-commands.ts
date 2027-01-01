import { useEffect, useLayoutEffect } from "react"
import type { Screen } from "../application/arrangement.ts"

/** What can be asked from the keyboard anywhere, and from the desktop app's menus. */
export type Command = "find" | "record" | "updateBalance" | "import" | "review" | "assistants" | "undo" | "redo" | "back" | "forward" | `open:${Screen | "settings"}`

/** What a key is, whatever layout it's on: a digit may be elsewhere or take Shift there, and a letter may be of another alphabet. */
const keyOf = ({ code, key }: KeyboardEvent): string => {
  if (/^\d$/.test(key)) return key
  const digit = /^Digit(\d)$/.exec(code)?.[1], letter = /^Key([A-Z])$/.exec(code)?.[1]
  return digit ?? (key > "\x7f" && letter ? letter : key).toLowerCase()
}

export const isApple = /^(Mac|iP)/.test(navigator.platform)
/** Command on a Mac, where Control moves about in text, and Control on anything else. */
export const isCommandKey = ({ ctrlKey, metaKey }: Pick<KeyboardEvent, "ctrlKey" | "metaKey">): boolean => (isApple ? metaKey && !ctrlKey : ctrlKey && !metaKey)

/** Where the keyboard is writing, ⌘Z takes back what was typed there. */
const isWriting = (on: EventTarget | null): boolean =>
  (on instanceof HTMLInputElement && !["checkbox", "radio", "button", "range", "file"].includes(on.type)) || on instanceof HTMLTextAreaElement || (on instanceof HTMLElement && on.isContentEditable)

/** The keys, the same as in the desktop app's menus. A browser keeps some of them for itself. */
const commandOf = (e: KeyboardEvent, shown: ReadonlyArray<Screen>): Command | undefined => {
  // The browser's own keys for it, which the desktop app doesn't have.
  if (!isApple && e.altKey && !e.ctrlKey && !e.metaKey && !e.shiftKey && (e.key === "ArrowLeft" || e.key === "ArrowRight")) return e.key === "ArrowLeft" ? "back" : "forward"
  if (!isCommandKey(e) || e.altKey) return undefined
  const key = keyOf(e)
  if (key === "z" || (key === "y" && !isApple && !e.shiftKey)) return isWriting(document.activeElement) ? undefined : key === "y" || e.shiftKey ? "redo" : "undo"
  // Some layouts write a digit with Shift. Where it makes another sign, it isn't asking for a screen.
  if (e.shiftKey && !/^\d$/.test(e.key)) return key === "b" ? "updateBalance" : undefined
  if (key === "f") return "find"
  if (key === "n") return "record"
  if (key === "i") return "import"
  if (isApple && (key === "[" || key === "]")) return key === "[" ? "back" : "forward"
  if (key === ",") return "open:settings"
  const screen = /^[1-9]$/.test(key) ? shown[Number(key) - 1] : undefined
  return screen && `open:${screen}`
}

export const useCommands = (shown: ReadonlyArray<Screen>, hidden: ReadonlyArray<Screen>, run: (command: Command) => void): void => {
  // Before the screen is painted, so a key pressed the moment it shows is heard.
  useLayoutEffect(() => {
    // Nothing opens over a sheet that's up.
    const runNow = (command: Command) => {
      // Only the menu gets here while something is being written.
      if ((command === "undo" || command === "redo") && isWriting(document.activeElement)) return void document.execCommand(command)
      if (document.querySelector("[role=dialog], [role=alertdialog]")) return
      // What's half typed is saved when its field is left, and a screen that goes away takes the field with it.
      if ((command === "review" || command === "assistants" || command === "back" || command === "forward" || command.startsWith("open:")) && document.activeElement instanceof HTMLElement) document.activeElement.blur()
      run(command)
    }
    const onKey = (e: KeyboardEvent) => {
      const command = commandOf(e, shown)
      if (!command) return
      e.preventDefault()
      // Held down, it would run through all of them.
      if (!e.repeat || (command !== "undo" && command !== "redo")) runNow(command)
    }
    addEventListener("keydown", onKey)
    const stop = window.financyDesktop?.menu.onChosen((command) => runNow(command as Command))
    return () => {
      removeEventListener("keydown", onKey)
      stop?.()
    }
  })
  const listed = JSON.stringify({ shown, hidden })
  useEffect(() => window.financyDesktop?.menu.show(JSON.parse(listed) as { readonly shown: ReadonlyArray<string>; readonly hidden: ReadonlyArray<string> }), [listed])
  // Without a household open there's nothing here to do it.
  useEffect(() => () => window.financyDesktop?.menu.show(undefined), [])
}
