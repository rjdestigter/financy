/**
 * Goes on from somewhere when what had the focus went away with it, so the keyboard isn't sent back to the top of the
 * page. It looks once closing sheets and menus have had their turn to give the focus back.
 */
export const whenFocusIsLost = (find: () => HTMLElement | null | undefined): void => {
  requestAnimationFrame(() => requestAnimationFrame(() => {
    if (document.activeElement === document.body || document.activeElement === null) find()?.focus()
  }))
}

/** Back to the screen itself, when the row it came from is gone. */
export const toTheScreen = (): void => whenFocusIsLost(() => document.querySelector("main"))
