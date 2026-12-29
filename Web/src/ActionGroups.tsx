import { createContext, useContext, useEffect, useMemo, useLayoutEffect } from "react"
import { ListEnd } from "lucide-react"
import { ActivityTime, Working } from "./ActivityProgress"
import { Actions } from "./actions"
import { actionCount, folder, type Message, type Session, type Row } from "./types"

type Labels = Map<string, string>
export const FoldActions = createContext({ enabled: true, labels: new Map<string, string>() })
type Group = { id: string; actions: Row[] }

export function isAction(row: Row) {
  const m = row.message
  if ((m.kind === "detail" || m.kind === "actionSummary") && m.category === "compression") return false
  return (
    row.role !== "user" &&
    !row.final &&
    !row.interruption &&
    (m.kind === "lazyAction" ||
      m.kind === "actionSummary" ||
      m.kind === "run" ||
      m.kind === "edits" ||
      m.kind === "plan" ||
      (m.kind === "detail" && m.category !== "session"))
  )
}

// Placeholder and expanded rows share IDs, timing and turn boundaries.
export function groupActions(rows: Row[], enabled: boolean): (Row | Group)[] {
  if (!enabled) return rows
  const result: (Row | Group)[] = []
  for (const row of rows) {
    if (!isAction(row)) {
      result.push(row)
      continue
    }
    const last = result.at(-1)
    if (last && "actions" in last && last.actions[0].turn === row.turn) last.actions.push(row)
    else result.push({ id: row.id, actions: [row] })
  }
  return result
}

function actionText(m: Message) {
  switch (m.kind) {
    case "run":
      return m.summary
    case "edits": {
      const file = m.batches.at(-1)?.changes.at(-1)
      return file ? folder(file.destination || file.path) : "File edits"
    }
    case "plan":
      return m.title
    case "detail": {
      const web = m.actions?.at(-1)
      if (web) return "Web access · " + (web.sites[0] || web.summary || web.title)
      return m.summary ? m.title + " " + m.summary : m.title
    }
    case "actionSummary":
      return m.label
  }
}

function labelKey(row: Row) {
  return JSON.stringify([row.turn, row.id, actionCount(row.message)])
}

// Activity can unmount its children or replace a live group. Remember only
// the last label for each group still in this view, never action payloads.
export function useFoldActions(enabled: boolean, rows: Row[], view: number, thread?: string) {
  const memory = useMemo(() => ({ labels: new Map<string, string>() }), [view, thread])
  useLayoutEffect(() => {
    const next: Labels = new Map()
    function visit(entries: Row[]) {
      for (const [i, row] of entries.entries()) {
        if (row.message.kind === "activities") visit(row.message.rows)
        if (!isAction(row)) continue
        const after = entries[i + 1]
        if (after && row.turn === after.turn && isAction(after)) continue
        const key = labelKey(row)
        const label = actionText(row.message)?.slice(0, 160) || memory.labels.get(key)
        if (label) next.set(key, label)
      }
    }
    visit(rows)
    memory.labels = next
  }, [memory, rows])
  return { enabled, labels: memory.labels }
}

export function ActionLabel({ actions }: { actions: Row[] }) {
  let count = 0
  let running = false
  let minimum = 0
  let start: number | undefined, end: number | undefined
  for (const row of actions) {
    const m = row.message
    count += actionCount(m)
    if (row.actionRunning) running = true
    // Unplaced durations can overlap. Use the longest as a lower bound.
    minimum = Math.max(minimum, row.actionDuration ?? 0)
    // A saved item may have just one timestamp. It still bounds the group,
    // even if the only fully timed item is the last command.
    const first = row.actionStart ?? row.actionEnd
    const last = row.actionEnd ?? row.actionStart
    if (first != null) start = Math.min(start ?? Infinity, first)
    if (last != null) end = Math.max(end ?? -Infinity, last)
  }
  // Subtracting epoch seconds can yield 22.9999998 for an exact 23s span.
  const span = start != null && end != null ? Math.round((end - start) * 1000) / 1000 : 0
  const latest = actions.at(-1)!
  const { labels } = useContext(FoldActions)
  const summary = actionText(latest.message)?.slice(0, 160) || labels.get(labelKey(latest))
  const label = `Run ${count} ${count === 1 ? "action" : "actions"}`
  return (
    <>
      <span className="action-count">
        {running ? (
          <Working>{label}</Working>
        ) : (
          <>
            <ListEnd size={15} role="img" aria-label="Finished" />
            {label}
          </>
        )}
      </span>
      {summary && <span className="activity-label truncate">{summary}</span>}
      <ActivityTime
        running={running}
        start={start}
        elapsed={Math.max(minimum, span) || undefined}
      />
    </>
  )
}

// Disclosure children mount only while open. Batch all mounts and cleanups in
// one commit, including a group growing during a turn or a history prepend.
export const ExpandedActions = createContext<((rows: Row[]) => () => void) | undefined>(undefined)

export function useActionDetails(session: Session | undefined, view: number, fold: boolean, search: boolean) {
  const { call, error } = useContext(Actions)
  const thread = session?.connected && session.lazyActions ? session.id : undefined
  const subscription = useMemo(() => {
    if (!thread) return
    let active = false
    let searching = false
    const send = (open: boolean, keys?: string[]) =>
      call("actions", { thread, view, open, ...(keys ? { keys } : { all: true }) })
        .catch((e) => { if (active && open) error(e.message) })
    const wanted = new Set<string>()
    let current = new Set<string>()
    let scheduled = false
    function flush() {
      if (scheduled) return
      scheduled = true
      queueMicrotask(() => {
        scheduled = false
        const update = (open: boolean, keys: string[]) => {
          for (let i = 0; i < keys.length; i += 10000) void send(open, keys.slice(i, i + 10000))
        }
        update(false, [...current].filter((key) => !wanted.has(key)))
        update(true, [...wanted].filter((key) => !current.has(key)))
        current = new Set(wanted)
      })
    }
    function register(rows: Row[]) {
      for (const row of rows) wanted.add(row.id)
      flush()
      return () => {
        for (const row of rows) wanted.delete(row.id)
        flush()
      }
    }
    function sync(fold: boolean, search: boolean, loaded: boolean) {
      active = true
      const all = !fold || search
      // Closing search may race the first response that reports allActions.
      if (all !== loaded || (searching && !all)) void send(all)
      searching = fold && search
    }
    function dispose() {
      active = false
      // A temporary chat or agent view can hide a still-connected parent.
      if (searching) void send(false)
    }
    return { register, sync, dispose }
  }, [call, error, thread, view])

  // Explicit transcript search must also inspect still-collapsed actions.
  const loaded = !!session?.allActions
  useEffect(() => {
    subscription?.sync(fold, search, loaded)
  }, [subscription, fold, search, loaded])
  useEffect(() => subscription?.dispose, [subscription])
  return subscription?.register
}
