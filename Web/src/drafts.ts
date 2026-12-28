export type Attachment = { image: boolean; name: string; data: string; size: number }
type Contents = { draft: string; attachments: Attachment[]; busy: boolean }

// Keep a draft alive across composer remounts. An outstanding send or file
// read always updates its own chat, even after switching away and back.
export class Draft {
  private value: Contents = { draft: "", attachments: [], busy: false }
  private listeners = new Set<() => void>()

  read = () => this.value
  subscribe = (listener: () => void) => {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  update(change: Partial<Contents>) {
    this.value = { ...this.value, ...change }
    for (const listener of this.listeners) listener()
  }

  get occupied() {
    return !!(this.value.draft || this.value.attachments.length || this.value.busy)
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
