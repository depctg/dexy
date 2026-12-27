import type { Row } from "./types"

export type Position = { id: string; offset: number; open?: number[] }
export type Reading = {
  key: string
  restoring: boolean
  readonly position?: Position
  save: (position?: Position) => void
  saveLatest: () => void
}

type Bookmark = { position: Position; first: string }

export const readingKey = (target: string, thread: string) =>
  "roxy.reading." + JSON.stringify([target, thread])

// Only small bookmarks survive reloads. Size immutable rows once, including
// inline images and tool output, so scrolling never re-serializes a transcript.
const budget = 32 * 1024 * 1024
const recentRows = 32
const sizes = new WeakMap<Row, number>()
const snapshots = new Map<string, { rows: Row[]; bytes: number; first?: string }>()
let used = 0
function evict(key: string) {
  used -= snapshots.get(key)?.bytes ?? 0
  snapshots.delete(key)
}
function rowSize(row: Row) {
  let size = sizes.get(row)
  if (size === undefined) {
    size = new Blob([JSON.stringify(row)]).size
    sizes.set(row, size)
  }
  return size
}
const totals = new WeakMap<Row[], number>()
function sizeOf(rows: Row[]) {
  const known = totals.get(rows)
  if (known !== undefined) return known
  let bytes = 1
  for (const row of rows) {
    bytes += rowSize(row) + 1
    if (bytes > budget) break
  }
  totals.set(rows, bytes)
  return bytes
}
function cache(key: string, rows: Row[], first?: string) {
  evict(key)
  let bytes = 1
  if (first !== undefined) {
    bytes = sizeOf(rows)
    if (bytes > budget) return
  } else {
    // An older large image shouldn't prevent a preview of newer messages.
    let start = rows.length
    while (start > 0 && rows.length - start < recentRows) {
      const next = bytes + rowSize(rows[start - 1]) + 1
      if (next > budget) break
      bytes = next
      start--
    }
    if (start === rows.length) return
    rows = rows.slice(start)
  }
  while (used + bytes > budget) evict(snapshots.keys().next().value!)
  snapshots.set(key, { rows, bytes, first })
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
  const entry = snapshots.get(key)
  // Another tab may have changed the bookmark before its storage event.
  if (entry && entry.first === mark?.first) {
    snapshots.delete(key)
    snapshots.set(key, entry)
    return { ...mark, rows: entry.rows }
  }
  if (mark) return { ...mark, rows: [] }
}

export function readingFor(key: string, rows: Row[], restoring: boolean): Reading {
  let mark = bookmark(key)
  return {
    key,
    restoring,
    get position() {
      return mark?.position
    },
    saveLatest() {
      // Switching chats must not clear a bookmark set by another window.
      if (rows.length && !restoring && !mark && !bookmark(key)) cache(key, rows)
    },
    save(position) {
      if (!position) {
        if (mark) forgetReading(key)
        mark = undefined
        if (rows.length) cache(key, rows)
        return
      }
      if (!rows.length) return
      mark = { first: rows[0].id, position }
      cache(key, rows, mark.first)
      pending.set(key, mark)
      if (!timer) timer = window.setTimeout(flush, 250)
    },
  }
}
