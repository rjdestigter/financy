import { type RefObject, useEffect, useLayoutEffect, useRef, useState } from "react"
import { isSamePlace, type Page, pageOf, type Place, type Spot, spotFrom } from "../application/places.ts"
import { whenFocusIsLost } from "./focus.ts"

type Now = Spot & {
  /** How many there are to go on to: none once somewhere new is opened. */
  readonly last: number
}

/** What scrolls: the page, all of it on a phone, and the two halves of Scheduled. */
const scrolled = (main: HTMLElement | null): ReadonlyArray<number> => [main?.scrollTop ?? 0, scrollY, main?.querySelector(".scheduled-list")?.scrollTop ?? 0, main?.querySelector(".scheduled-one")?.scrollTop ?? 0]
const scrollBack = (main: HTMLElement | null, [page = 0, all = 0, list = 0, one = 0]: ReadonlyArray<number>): void => {
  main?.scrollTo(0, page)
  scrollTo(0, all)
  main?.querySelector(".scheduled-list")?.scrollTo(0, list)
  main?.querySelector(".scheduled-one")?.scrollTo(0, one)
}

/**
 * Where the window is, and the way back. The places are in the browser's own history, so its Back button, its keys and a
 * swipe go through them instead of leaving the app. Every page is found as far down as it was left.
 */
export const usePlaces = (main: RefObject<HTMLElement | null>, opened: number) => {
  const [now, setNow] = useState<Now>(() => {
    const at = spotFrom(history.state)?.at ?? 0
    return { at, last: at, place: { page: "overview" } }
  })
  const [downTo] = useState(() => new Map<string, ReadonlyArray<number>>()), latest = useRef(now), lastOn = useRef(new Map<Page, Place>())
  const key = pageOf(now.place)
  const move = (to: Now) => {
    downTo.set(pageOf(latest.current.place), scrolled(main.current))
    lastOn.current.set(to.place.page, to.place)
    latest.current = to
    setNow(to)
  }
  /** Goes on to a place, which begins at its top if it was asked for by name. */
  const visit = (place: Place, { fromTop = false } = {}) => {
    const { at } = latest.current
    if (isSamePlace(latest.current.place, place)) {
      // Asked for again, as it would be from elsewhere.
      if (!fromTop) return
      amend(place)
      return void downTo.delete(pageOf(place))
    }
    history.pushState({ at: at + 1, of: opened, place } satisfies Spot, "")
    move({ at: at + 1, last: at + 1, place })
    if (fromTop) downTo.delete(pageOf(place))
  }
  /** Something else on the page that's open. It's no step of its own. */
  const amend = (place: Place) => {
    const { at } = latest.current
    history.replaceState({ at, of: opened, place } satisfies Spot, "")
    move({ ...latest.current, place })
  }
  useEffect(() => {
    const { at, place } = latest.current, usual = history.scrollRestoration
    history.replaceState({ at, of: opened, place } satisfies Spot, "")
    history.scrollRestoration = "manual"
    const onPop = ({ state }: PopStateEvent) => {
      const to = spotFrom(state), from = latest.current
      if (!to || to.at === from.at) return
      // Nothing moves under a sheet that's up.
      if (document.querySelector("[role=dialog], [role=alertdialog]")) return history.go(from.at - to.at)
      // What's half typed is saved when its field is left.
      if (document.activeElement instanceof HTMLElement) document.activeElement.blur()
      // Of a household that was open before, only the page means anything here.
      move({ at: to.at, place: to.of === opened ? to.place : { page: to.place.page }, last: Math.max(from.last, to.at) })
      whenFocusIsLost(() => main.current)
    }
    addEventListener("popstate", onPop)
    return () => {
      removeEventListener("popstate", onPop)
      history.scrollRestoration = usual
    }
  }, [opened])
  // Another household: what was kept of the one before, such as whose cash flow it was, means nothing in it.
  const last = useRef(opened)
  useLayoutEffect(() => {
    if (last.current === opened) return
    last.current = opened
    amend({ page: latest.current.place.page })
    downTo.clear()
    lastOn.current.clear()
    scrollBack(main.current, [])
  }, [opened])
  useLayoutEffect(() => {
    const to = downTo.get(key) ?? [], page = main.current?.querySelector(".page"), isThere = () => scrolled(main.current).every((y, i) => y >= (to[i] ?? 0) - 1)
    scrollBack(main.current, to)
    if (!page || isThere()) return
    // Some screens, such as Plan, have more to show a moment later. Once someone scrolls or types, it's theirs.
    const stop = new AbortController(), began = performance.now(), grows = new ResizeObserver(() => {
      scrollBack(main.current, to)
      if (isThere()) stop.abort()
    })
    stop.signal.addEventListener("abort", () => grows.disconnect())
    // Not by the press that led here, which may still be on its way or held down.
    const onTheirs = (e: Event) => {
      if (e.timeStamp >= began && !(e instanceof KeyboardEvent && e.repeat)) stop.abort()
    }
    for (const by of ["wheel", "touchstart", "pointerdown", "keydown"]) addEventListener(by, onTheirs, { signal: stop.signal, passive: true })
    grows.observe(page)
    // It may never be that long again.
    const enough = setTimeout(() => stop.abort(), 30_000)
    stop.signal.addEventListener("abort", () => clearTimeout(enough))
    return () => stop.abort()
  }, [key, opened])
  return {
    place: now.place, visit, amend, canGoBack: now.at > 0, canGoOn: now.at < now.last,
    /** It was open before, and is where it was left. */
    wasHere: downTo.has(key),
    /** How a page was last seen. */
    lastOn: (page: Page): Place => lastOn.current.get(page) ?? { page }
  }
}
