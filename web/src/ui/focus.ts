/**
 * Goes on from somewhere when what had the focus went away with it, so the keyboard isn't sent back to the top of the
 * page. It looks once closing sheets and menus have had their turn to give the focus back.
 */
export const whenFocusIsLost = (find: () => HTMLElement | null | undefined): void => {
  requestAnimationFrame(() => requestAnimationFrame(() => {
    if (document.activeElement !== document.body && document.activeElement !== null) return
    const to = find()
    // The screen itself is in view already, and is to stay as far down as it is.
    to?.focus({ preventScroll: to.matches("main") })
  }))
}

/** Back to the screen itself, when the row it came from is gone. */
export const toTheScreen = (): void => whenFocusIsLost(() => document.querySelector("main"))
