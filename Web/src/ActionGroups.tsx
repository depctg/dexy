import { createContext, useContext, useEffect, useMemo } from "react"
import { ActivityTime, Working } from "./ActivityProgress"
import { Actions } from "./actions"
import { actionCount, type Session, type Row } from "./types"

export const FoldActions = createContext(true)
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
  const label = `Run ${count} ${count === 1 ? "action" : "actions"}`
  return (
    <>
      <span className="action-count">{running ? <Working>{label}</Working> : label}</span>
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
