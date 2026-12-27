import type { Row } from "./types"

export type Position = { id: string; offset: number; open?: number[] }
export type Reading = {
  key: string
  restoring: boolean
  readonly position?: Position
  save: (position?: Position) => void
}

type Bookmark = { position: Position; first: string; depth: number }

export const readingKey = (target: string, thread: string) =>
  "roxy.reading." + JSON.stringify([target, thread])

// Only small bookmarks survive reloads. Size immutable rows once, including
// inline images and tool output, so scrolling never re-serializes a transcript.
const budget = 32 * 1024 * 1024
const sizes = new WeakMap<Row, number>()
const snapshots = new Map<string, { rows: Row[]; bytes: number }>()
let used = 0
function evict(key: string) {
  used -= snapshots.get(key)?.bytes ?? 0
  snapshots.delete(key)
}
const totals = new WeakMap<Row[], number>()
function sizeOf(rows: Row[]) {
  const known = totals.get(rows)
  if (known !== undefined) return known
  let bytes = 1
  for (const row of rows) {
    let size = sizes.get(row)
    if (size === undefined) {
      size = new Blob([JSON.stringify(row)]).size
      sizes.set(row, size)
    }
    bytes += size + 1
    if (bytes > budget) break
  }
  totals.set(rows, bytes)
  return bytes
}
function cache(key: string, rows: Row[]) {
  evict(key)
  const bytes = sizeOf(rows)
  if (bytes > budget) return
  while (used + bytes > budget) evict(snapshots.keys().next().value!)
  snapshots.set(key, { rows, bytes })
  used += bytes
}

const pending = new Map<string, Bookmark>()
let timer = 0
function flush() {
  clearTimeout(timer)
  timer = 0
  for (const [key, bookmark] of pending) {
    try {
      localStorage.setItem(key, JSON.stringify(bookmark))
    } catch {
      // Storage may be full or disabled.
    }
  }
  pending.clear()
}
window.addEventListener("pagehide", flush)
document.addEventListener("visibilitychange", () => {
  if (document.hidden) flush()
})
window.addEventListener("storage", ({ key }) => {
  if (key && !pending.has(key)) evict(key)
})

export function forgetReading(key: string) {
  evict(key)
  pending.delete(key)
  try {
    localStorage.removeItem(key)
  } catch {
    // No persistent storage.
  }
}

function bookmark(key: string): Bookmark | undefined {
  if (pending.has(key)) return pending.get(key)
  try {
    const mark: Bookmark = JSON.parse(localStorage.getItem(key) || "null")
    if (
      typeof mark?.first === "string" &&
      Number.isSafeInteger(mark.depth) &&
      mark.depth >= 0 &&
      typeof mark.position?.id === "string" &&
      Number.isFinite(mark.position.offset) &&
      (mark.position.open === undefined ||
        (Array.isArray(mark.position.open) && mark.position.open.every(Number.isInteger)))
    )
      return mark
  } catch {
    // Ignore malformed or inaccessible bookmarks.
  }
}

export function savedReading(key: string) {
  const mark = bookmark(key)
  if (!mark) return
  const entry = snapshots.get(key)
  if (entry) {
    snapshots.delete(key)
    snapshots.set(key, entry)
  }
  return { ...mark, rows: entry?.rows ?? [] }
}

export function readingFor(key: string, rows: Row[], restoring: boolean, depth: number): Reading {
  let mark = bookmark(key)
  return {
    key,
    restoring,
    get position() {
      return mark?.position
    },
    save(position) {
      if (!position) {
        if (mark) forgetReading(key)
        mark = undefined
        return
      }
      if (!rows.length) return
      cache(key, rows)
      mark = { first: rows[0].id, depth: restoring && mark ? mark.depth : depth, position }
      pending.set(key, mark)
      if (!timer) timer = window.setTimeout(flush, 250)
    },
  }
}
