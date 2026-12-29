import { openDB, type DBSchema, type IDBPDatabase } from "idb"
import type { Row, TurnContext } from "./types"

export const budget = 32 * 1024 * 1024
export type Snapshot = { rows: Row[]; bytes: number; first?: string; context?: TurnContext; earlier?: boolean }

interface Transcripts extends DBSchema {
  messages: { key: string; value: Snapshot }
  usage: { key: string; value: { key: string; bytes: number }[] }
}

let db: Promise<IDBPDatabase<Transcripts>> | undefined
function database() {
  return (db ??= openDB<Transcripts>("roxy.transcripts", 2, {
    upgrade(store, oldVersion) {
      // Old previews can include full command outputs and diffs. Drop them
      // together with their byte counts. Bookmarks live separately.
      if (oldVersion === 1) {
        store.deleteObjectStore("messages")
        store.deleteObjectStore("usage")
      }
      store.createObjectStore("messages")
      store.createObjectStore("usage")
    },
    blocking(_, __, event) {
      const store = event.target as IDBDatabase
      store.close()
      db = undefined
    },
    terminated() {
      db = undefined
    },
  }))
}

// Serialize eviction across tabs in the same transaction as the write.
// Only read the small LRU index, never deserialize unrelated conversations.
export async function storeSnapshot(key: string, snapshot?: Snapshot) {
  const store = await database()
  const tx = store.transaction(["messages", "usage"], "readwrite")
  const usage = tx.objectStore("usage")
  const messages = tx.objectStore("messages")
  const entries = ((await usage.get("lru")) ?? []).filter((item) => item.key !== key)
  const evicted: string[] = []
  if (snapshot) {
    let bytes = entries.reduce((sum, item) => sum + item.bytes, snapshot.bytes)
    while (entries.length && bytes > budget) {
      const oldest = entries.shift()!
      bytes -= oldest.bytes
      evicted.push(oldest.key)
    }
    entries.push({ key, bytes: snapshot.bytes })
  }
  await Promise.all([
    ...evicted.map((old) => messages.delete(old)),
    snapshot ? messages.put(snapshot, key) : messages.delete(key),
    usage.put(entries, "lru"),
    tx.done,
  ])
  return evicted
}

export async function loadSnapshot(key: string, touchOnly = false) {
  const store = await database()
  const tx = store.transaction(["messages", "usage"], "readwrite")
  const usage = tx.objectStore("usage")
  const entries = await usage.get("lru")
  const i = entries?.findIndex((item) => item.key === key) ?? -1
  if (!entries || i < 0) return
  entries.push(...entries.splice(i, 1))
  const [snapshot] = await Promise.all([
    touchOnly ? undefined : tx.objectStore("messages").get(key),
    usage.put(entries, "lru"),
    tx.done,
  ])
  return snapshot
}
