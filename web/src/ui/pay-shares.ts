import type { ShareKind } from "../application/pay/story.ts"

/** Where a pay goes, in colours that stay apart for anyone, next to each other in this order. */
export const shareColours: Readonly<Record<ShareKind, string>> = {
  net: "light-dark(#0b8f7a, #199e85)", rrsp: "light-dark(#eda100, #c98500)", incomeTax: "light-dark(#2a78d6, #3987e5)", contributions: "light-dark(#e87ba4, #d55181)", other: "light-dark(#4a3aa7, #8a7ae8)"
}
