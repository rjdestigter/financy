/* The colours of categories, by the key a top category keeps. Matched whatever its capitals. */

const colours: Readonly<Record<string, string>> = {
  income: "light-dark(#0b6e5f, #3cc4a8)",
  mortgage: "light-dark(#4f6d8a, #8faacb)",
  loans: "light-dark(#6b7280, #9ca3af)",
  home: "light-dark(#8b5cb0, #b794db)",
  irregular: "light-dark(#7c5e3c, #c9a47c)",
  utilities: "light-dark(#2f6fd0, #6aa3f0)",
  food: "light-dark(#b07d12, #e2b54e)",
  "gifts & donations": "light-dark(#b8478c, #e47fbe)",
  health: "light-dark(#5552c9, #9592f0)",
  subscriptions: "light-dark(#2f8c9e, #62c3d6)",
  fees: "light-dark(#8a6f5a, #b8a08c)"
}

/** A row's dot: quiet for a transfer, which has no key; a problem's colour when nothing says what it's for. */
export const dotColour = (key: string | undefined): string =>
  key === undefined ? "var(--faint)" : key === "" ? "var(--warn)" : colours[key.toLowerCase()] ?? "var(--faint)"
