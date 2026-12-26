/**
 * The text of a bank's file, however it was saved: UTF-8 or UTF-16 by the mark in front, else UTF-8, and Windows-1252 for
 * what isn't, as older exports use for accents and curly quotes. That one reads anything.
 */
export const textOf = (bytes: Uint8Array): string => {
  const startsWith = (...mark: ReadonlyArray<number>) => mark.every((b, i) => bytes[i] === b)
  if (startsWith(0xff, 0xfe)) return new TextDecoder("utf-16le").decode(bytes)
  if (startsWith(0xfe, 0xff)) return new TextDecoder("utf-16be").decode(bytes)
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes)
  } catch {
    return new TextDecoder("windows-1252").decode(startsWith(0xef, 0xbb, 0xbf) ? bytes.subarray(3) : bytes)
  }
}
