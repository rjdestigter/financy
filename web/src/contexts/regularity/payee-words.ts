/*
 * What a payee's words say of who it is. A bank puts its own words in front and a number behind, and a card joins a code to a merchant's
 * name, none of them the same from one time to the next.
 */

const spaced = (text: string): ReadonlyArray<string> => text.split(/\s+/).filter((w) => w)
const letters = (text: string): number => text.match(/\p{L}/gu)?.length ?? 0
const digits = (text: string): number => text.match(/\p{N}/gu)?.length ?? 0
/** A word rather than a reference: store numbers, phone numbers and dates have more digits. */
const isWord = (text: string): boolean => letters(text) > 0 && digits(text) < 3

interface Merchant {
  /** Its words, without a code joined to one: what follows a * or # when it mixes letters and digits ("STREAMBOX*K7Q2WZ4R1"). */
  readonly words: ReadonlyArray<string>
  /** How many there are up to the first that had a code. The merchant's name is in those. */
  readonly nameEnds: number | undefined
}

const merchant = (payee: string): Merchant => {
  const words = spaced(payee).map((word) => {
    const mark = word.search(/[*#]/), code = word.slice(mark + 1)
    // A mark in front ("SQ *STUDIO54") brings in the merchant's name, not a code.
    return mark > 0 && letters(code) > 0 && digits(code) > 0 ? { word: word.slice(0, mark), hadCode: true } : { word, hadCode: false }
  })
  const at = words.findIndex((w) => w.hadCode)
  return { words: words.map((w) => w.word), nameEnds: at < 0 ? undefined : at + 1 }
}

/** The words that stay the same from one time to the next, in lower case. */
export const steadyWords = (payee: string): ReadonlyArray<string> => merchant(payee).words.map((w) => w.toLowerCase()).filter(isWord)

/** What banks put in front of a payee's name. */
const prefixes = [
  "aft", "pre-authorized debit", "pre-authorized credit", "pre-authorized payment", "preauthorized debit", "preauthorized credit", "preauthorized payment",
  "pos purchase", "point of sale purchase", "visa debit purchase", "debit card purchase", "online banking", "bill payment", "direct deposit", "payroll deposit",
  "misc payment", "recurring payment", "-", "–", "|"
].map(spaced)

const startsWith = (words: ReadonlyArray<string>, some: ReadonlyArray<string>, at = 0): boolean => some.every((w, i) => words[at + i]?.toLowerCase() === w)

const withoutBankWords = (words: ReadonlyArray<string>): ReadonlyArray<string> => {
  const front = prefixes.find((p) => words.length > p.length && startsWith(words, p))
  return front ? withoutBankWords(words.slice(front.length)) : words
}

const capitalised = (text: string): string => text.toLowerCase().replace(/(?<![\p{L}\p{N}\p{M}'’.])\p{L}/gu, (l) => l.toUpperCase())

/** A name to show: without numbers or the bank's own words in front, and not in capitals. */
const shown = (words: ReadonlyArray<string>): string => {
  const kept = words.filter(isWord), own = withoutBankWords(kept), text = (letters(own.join("")) < 3 ? kept : own).join(" ")
  return text === text.toUpperCase() || text === text.toLowerCase() ? capitalised(text) : text
}

export const nameOf = (payee: string): string => {
  const { nameEnds, words } = merchant(payee), named = words.slice(0, nameEnds)
  return shown(letters(named.join("")) >= 3 ? named : words)
}

/** All of its words, without a code a card joined to one. */
export const withoutCodes = (payee: string): string => merchant(payee).words.join(" ")

// ── Finding the next one ────────────────────────────────────────────────────────────────────────────────────────────

/** Letters it takes to tell one payee from another. */
const tellingLetters = 4

/** Which of these words are the bank's own. */
const bankWords = (words: ReadonlyArray<string>): ReadonlySet<number> =>
  new Set(words.flatMap((_, at) => prefixes.filter((p) => letters(p.join("")) > 0 && startsWith(words, p, at)).flatMap((p) => p.map((__, i) => at + i))))

/** Letters that are the payee's own, in the words from one place up to another. */
const ownLetters = (words: ReadonlyArray<string>, bank: ReadonlySet<number>, from = 0, to = words.length): number =>
  words.slice(from, to).reduce((n, w, i) => (bank.has(from + i) ? n : n + letters(w)), 0)

/** The run of words two have in common that says the most about who it is, then the longest. */
const sharedRun = (a: ReadonlyArray<string>, b: ReadonlyArray<string>): ReadonlyArray<string> => {
  const bank = bankWords(a)
  const best = a.flatMap((_, i) => b.map((__, j) => {
    const ends = a.slice(i).findIndex((w, k) => w !== b[j + k]), count = ends < 0 ? a.length - i : ends
    return { i, count, own: ownLetters(a, bank, i, i + count) }
  })).filter((r) => r.count > 0).reduce((x, y) => (y.own > x.own || (y.own === x.own && y.count > x.count) ? y : x), { i: 0, count: 0, own: -1 })
  return a.slice(best.i, best.i + best.count)
}

const longest = (words: ReadonlyArray<string>): string | undefined => words.reduce<string | undefined>((x, y) => (x === undefined || y.length > x.length ? y : x), undefined)

/** The run of whole words that every payee has, or undefined when what they share is too short or only the bank's. */
const common = (payees: ReadonlyArray<string>, keepsNumbers: boolean): string | undefined => {
  const [first, ...others] = payees.map((p) => spaced(p.toLowerCase()))
  if (!first) return undefined
  const run = others.reduce(sharedRun, first), isKept = (w: string) => letters(w) > 0 || (keepsNumbers && digits(w) > 0)
  // Not the bank's punctuation at either end.
  const words = run.slice(run.findIndex(isKept), run.findLastIndex(isKept) + 1), bank = bankWords(words), text = words.join(" ")
  if (letters(text) < tellingLetters || ownLetters(words, bank) === 0) return undefined
  // The space between them may not be the same in each: then the longest word of the payee's own stands for it.
  return payees.every((p) => p.toLowerCase().includes(text)) ? text : longest(words.filter((w, i) => !bank.has(i) && letters(w) >= tellingLetters))
}

/** What every one of these payees has in it, and the next one will too. A move between accounts keeps its number: that's the account. */
export const matchTextFor = (payees: ReadonlyArray<string>, keepsNumbers: boolean): string | undefined => {
  const whole = common(payees, keepsNumbers)
  if (whole !== undefined) return whole
  const cut = payees.map((p) => merchant(p).words.join(" ")), text = common(cut, keepsNumbers), all = (words: string) => payees.every((p) => p.toLowerCase().includes(words))
  if (text === undefined || all(text)) return text
  // A code between its words ("STREAMBOX*K7Q2WZ4R1 ON").
  return longest(spaced(text).filter((w) => letters(w) >= tellingLetters && all(w)))
}
