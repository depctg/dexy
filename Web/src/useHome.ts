import { useLayoutEffect, useRef, useState } from "react"
import { Connection } from "./connection"
import type { Target, Thread } from "./types"

type Forget = (server: string, thread: string) => void
type Page = { items: Thread[]; cursor?: string }
type Source = {
  target: Target
  history: Page
  archives: Page
  online?: boolean
  version?: string
  diagnostic?: string
  loading?: boolean
  client?: Connection
  request: (refresh: boolean) => void
  close: () => void
}
type Snapshot = {
  history: Page
  archives: Page
  available: Target[]
  unavailable: Target[]
  listing: boolean
  info: Map<string, Pick<Source, "online" | "version" | "diagnostic">>
}
const empty: Snapshot = {
  history: { items: [] },
  archives: { items: [] },
  available: [],
  unavailable: [],
  listing: false,
  info: new Map(),
}
const pageSize = 30

// Each server has its own cursor and lifecycle subscription. An unresponsive
// server mustn't queue up requests ahead of chats or lists on the others.
function observe(target: Target, limits: { history: number; archives: number }, publish: () => void, forget: Forget) {
  let timer = 0,
    attempt = 0
  let selected = false,
    pending = false,
    refresh = false
  const source: Source = {
    target,
    history: { items: [] },
    archives: { items: [] },
    request(reload) {
      if (!source.client) return connect()
      pending = true
      refresh ||= reload
      if (selected && !source.loading) void update(source.client)
    },
    close() {
      clearTimeout(timer)
      source.client?.ws.close()
      source.client = undefined
    },
  }

  async function update(client: Connection) {
    source.loading = true
    publish()
    try {
      while (pending && source.client === client) {
        const reload = refresh
        pending = refresh = false
        for (const key of ["history", "archives"] as const) {
          const count = limits[key]
          if (!count) continue
          const previous = source[key]
          if (!reload && (previous.items.length >= count || (!previous.cursor && previous.items.length)))
            continue
          const archived = key === "archives"
          let cursor = reload ? undefined : previous.cursor
          const rows = new Map((reload ? [] : previous.items).map((item) => [item.id, item]))
          do {
            clearTimeout(timer)
            timer = window.setTimeout(() => disconnected(client), 20000)
            const page = await client.call("list", { archived, cursor, home: true })
            if (source.client !== client) return
            source.version = page.version
            source.diagnostic = page.diagnostic
            for (const item of page.items)
              rows.set(item.id, {
                ...item,
                archived,
                source: target,
                canRename: page.canRename,
              })
            if (page.cursor && cursor === page.cursor) throw Error("Repeated cursor")
            cursor = page.cursor
          } while (cursor && rows.size < count)
          source[key] = { items: [...rows.values()], cursor }
          source.online = true
          clearTimeout(timer)
          publish()
        }
      }
      attempt = 0
      source.loading = false
      publish()
    } catch {
      disconnected(client)
    }
  }

  function disconnected(client: Connection) {
    if (source.client !== client) return
    source.close()
    source.history = { items: [] }
    source.archives = { items: [] }
    source.online = false
    source.loading = false
    publish()
    timer = window.setTimeout(connect, Math.min(30000, 1000 * 2 ** attempt++))
  }

  function connect() {
    clearTimeout(timer)
    selected = false
    const client = new Connection(
      (event) => {
        if (source.client !== client || event.event !== "sessions" || event.target !== target.id) return
        if (event.deleted) {
          forget(target.id, event.deleted)
          // The host sends one coalesced invalidation for the whole burst.
          return
        }
        if (event.unavailable) disconnected(client)
        else source.request(true)
      },
      async () => {
        if (source.client !== client) return
        try {
          await client.call("select", { target: target.id })
          if (source.client === client) {
            selected = true
            source.request(true)
          }
        } catch {
          disconnected(client)
        }
      },
      () => disconnected(client),
    )
    source.client = client
    timer = window.setTimeout(() => disconnected(client), 20000)
  }
  connect()
  return source
}

export function useHome(targets: Target[], enabled: boolean, selected: string | undefined, forget: Forget) {
  const [snapshot, setSnapshot] = useState(empty)
  const sources = useRef<Source[]>([])
  const limits = useRef({ history: pageSize, archives: 0 })

  useLayoutEffect(() => {
    if (!enabled) {
      setSnapshot(empty)
      return
    }
    const depth = { history: pageSize, archives: 0 }
    limits.current = depth
    const servers = targets.map((target) => observe(target, depth, publish, forget))
    sources.current = servers
    function publish() {
      const online = servers.filter((s) => s.online)
      // The first N rows from each server suffice to obtain the global top N.
      function merge(key: "history" | "archives"): Page {
        const items = online.flatMap((s) => s[key].items).sort((a, b) => b.time - a.time)
        const more = items.length > depth[key] || online.some((s) => s[key].cursor)
        return {
          items: items.slice(0, depth[key]),
          cursor: more ? "more" : undefined,
        }
      }
      setSnapshot({
        history: merge("history"),
        info: new Map(
          servers.map(({ target, online, version, diagnostic }) => [target.id, { online, version, diagnostic }]),
        ),
        archives: merge("archives"),
        available: online.map((s) => s.target),
        unavailable: servers.filter((s) => s.online === false).map((s) => s.target),
        listing: online.length ? online.some((s) => s.loading) : servers.some((s) => s.online === undefined),
      })
    }
    publish()
    return () => {
      sources.current = []
      for (const server of servers) server.close()
    }
  }, [targets, enabled, forget])

  function load(archived = false, cursor?: string) {
    const key = archived ? "archives" : "history"
    limits.current[key] = cursor ? limits.current[key] + pageSize : Math.max(pageSize, limits.current[key])
    for (const source of sources.current) source.request(!cursor)
  }
  function refreshProjects() {
    // Leave the reconnect schedule for unreachable assignments alone.
    for (const source of sources.current) if (source.online) source.request(true)
  }
  async function act(op: "rename" | "archive" | "delete", thread: Thread, value?: string) {
    const source = sources.current.find((s) => s.target.id === thread.source?.id)
    if (!source?.client || !source.online) throw Error("Server unavailable")
    const client = source.client
    await client.call(op, { thread: thread.id, value })
    if (source.client === client) source.request(true)
  }
  const server = selected ? snapshot.info.get(selected) : undefined
  return { ...snapshot, server, load, refresh: () => load(), refreshProjects, act }
}
