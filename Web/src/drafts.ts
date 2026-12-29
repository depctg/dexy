import type { Row } from "./types"

export type Attachment = { image: boolean; name: string; data: string; size: number; path?: string }
type Edit = { key: string; revision: string; previous: Contents; reverted?: boolean }
type Contents = { draft: string; attachments: Attachment[]; busy: boolean }

// Keep a draft alive across composer remounts. An outstanding send or file
// read always updates its own chat, even after switching away and back.
export class Draft {
  private value: Contents = { draft: "", attachments: [], busy: false }
  private listeners = new Set<() => void>()

  private edit?: Edit
  readEdit = () => this.edit
  read = () => this.value
  subscribe = (listener: () => void) => {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  update(change: Partial<Contents>) {
    this.value = { ...this.value, ...change }
    for (const listener of this.listeners) listener()
  }

  beginEdit(row: Row, revision: string) {
    if (this.edit || this.value.busy || !row.editable) return
    const text: string[] = []
    const attachments: Attachment[] = []
    for (const part of row.message.kind === "group" ? row.message.items : [row.message]) {
      if (part.kind === "text") text.push(part.text)
      else if (part.kind === "preview" && part.data)
        attachments.push({ name: part.title, image: true, data: part.data, size: atob(part.data).length })
      else if (part.kind === "preview" && part.path)
        attachments.push({ name: part.title, image: false, path: part.path, data: "", size: 0 })
      else return
    }
    this.edit = { key: row.id, revision, previous: this.value }
    this.update({ draft: text.join("\n\n"), attachments })
  }

  finishEdit() {
    if (!this.edit) return
    const { previous } = this.edit
    this.edit = undefined
    this.update(previous)
  }

  // The old turn is gone. Retry only the replacement, never the rollback.
  retryAfterRevert() {
    if (!this.edit) return
    this.edit = { ...this.edit, reverted: true }
    const { draft, attachments } = this.value
    this.update({
      draft:
        draft +
        attachments
          .filter((f) => f.path)
          .map((f) => "\n" + f.name + "\nAttached file: " + f.path)
          .join(""),
      attachments: attachments.filter((f) => !f.path),
    })
  }

  get occupied() {
    return !!(this.edit || this.value.draft || this.value.attachments.length || this.value.busy)
  }
}

// Private to this window. A chat's ID is only unique on its server.
const saved = new Map<string, Draft>()
const key = (target: string, thread: string) => JSON.stringify([target, thread])

export function saveDraft(target: string, thread: string, draft: Draft) {
  if (draft.occupied) saved.set(key(target, thread), draft)
}

export function takeDraft(target: string, thread: string) {
  const id = key(target, thread)
  const draft = saved.get(id)
  saved.delete(id)
  return draft
}

export function forgetDraft(target: string, thread: string) {
  saved.delete(key(target, thread))
}

export function hasSavedDrafts() {
  for (const draft of saved.values()) if (draft.occupied) return true
  return false
}
