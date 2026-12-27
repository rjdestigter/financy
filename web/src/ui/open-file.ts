import { Result } from "effect"
import { type Session, useServices } from "./services.ts"

/** Reads the file someone picked and makes it the open household, or says why not. */
export const useOpenFile = (session: Session) => {
  const { readFile } = useServices()
  /** `isWanted` says whether it still is once it's read. */
  return async (file: Blob | undefined, isWanted: () => boolean = () => true): Promise<void> => {
    if (!file) return
    const read = await readFile(file)
    if (!isWanted()) return
    session.send(
      Result.isSuccess(read)
        ? { type: "adopt", household: read.success }
        : { type: "tell", notice: { kind: "problem", text: read.failure.message } }
    )
  }
}
