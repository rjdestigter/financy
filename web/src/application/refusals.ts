import { Schema } from "effect"

/* Why the household's file wasn't opened or saved, in the words the person reads. */

/** The file can't be read. It's left exactly as it is. */
export class FileUnreadable extends Schema.TaggedError<FileUnreadable>()("FileUnreadable", { detail: Schema.String }) {
  override get message(): string {
    return `Financy couldn't read this data file. It may be damaged, or edited by hand. (${this.detail})`
  }
}

export class FileNewer extends Schema.TaggedError<FileNewer>()("FileNewer", {
  version: Schema.Int,
  reads: Schema.Int
}) {
  override get message(): string {
    return `This data file was made by a newer Financy (file version ${this.version}; this one reads up to ${this.reads}). Update the app to open it.`
  }
}

/** Made by the old Mac app before it learned version 5. Its last release, 0.7, brings such a file up to date. */
export class FileTooOld extends Schema.TaggedError<FileTooOld>()("FileTooOld", { version: Schema.Int }) {
  override get message(): string {
    return `This data file is from an older Financy (file version ${this.version}). Open it once in Financy 0.7 for the Mac, which brings it up to date, then open it here.`
  }
}

export class NotSaved extends Schema.TaggedError<NotSaved>()("NotSaved", {
  /** Which of the two couldn't be read. */
  unread: Schema.Literals(["file", "backup"])
}) {
  override get message(): string {
    return this.unread === "file"
      ? "Not saved: Financy couldn't read this data file when it opened it, so it doesn't change the file or its backup."
      : "Not saved: Financy can't read the backup beside this data file, which may be damaged or from a newer version, so it doesn't change the file or its backup. Export a copy to keep what's here."
  }
}

/** Something else changed the file since it was read. What this app had is in a copy. */
export class ChangedElsewhere extends Schema.TaggedError<ChangedElsewhere>()("ChangedElsewhere", { copy: Schema.String }) {
  override get message(): string {
    return `This file was changed somewhere else, so Financy opened those changes. What you just did here is kept in a copy: ${this.copy}. It's under Kept copies, in the menu at the top right.`
  }
}

/** The disk or the browser wouldn't do it. */
export class StoreFailed extends Schema.TaggedError<StoreFailed>()("StoreFailed", { detail: Schema.String }) {
  override get message(): string {
    return `Financy couldn't reach the household's file. (${this.detail})`
  }
}

export type OpenRefusal = FileUnreadable | FileNewer | FileTooOld | StoreFailed
export type SaveRefusal = NotSaved | ChangedElsewhere | StoreFailed
