import { createContext } from "react"
import { FilePenLine, Globe, Image, SquareTerminal, UsersRound } from "lucide-react"
import { ActivityTime, Working } from "./ActivityProgress"
import { SiteLink } from "./SiteLink"
import { actionCount, folder, type Message, type Row } from "./types"

export const FoldActions = createContext(true)
type Group = { id: string; actions: Row[] }

export function isAction(row: Row) {
  const m = row.message
  if ((m.kind === "detail" || m.kind === "actionSummary") && m.category === "compression") return false
  return (
    row.role !== "user" &&
    !row.final &&
    !row.interruption &&
    (m.kind === "actionSummary" ||
      m.kind === "run" ||
      m.kind === "edits" ||
      m.kind === "plan" ||
      (m.kind === "detail" && m.category !== "session"))
  )
}

// Group only at presentation time. History, search and file references still
// have the original rows, and an in-flight item can change without being added twice.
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

export function LastAction({ m }: { m: Message }) {
  if (m.kind === "actionSummary")
    return (
      <>
        {m.category === "run" && <SquareTerminal size={15} />}
        {m.category === "edits" && <FilePenLine size={15} />}
        {m.category === "search" && <Globe size={15} />}
        {m.category === "agent" && <UsersRound size={15} />}
        {m.category === "image" && <Image size={15} />}
        <span className="truncate">{m.label}</span>
      </>
    )
  if (m.kind === "run")
    return (
      <>
        <SquareTerminal size={15} />
        <code className="truncate">{m.summary}</code>
      </>
    )
  if (m.kind === "edits") {
    const change = m.batches.at(-1)?.changes.at(-1)
    return (
      <>
        <FilePenLine size={15} />
        <span className="truncate">{change ? folder(change.destination || change.path) : "File edits"}</span>
      </>
    )
  }
  if (m.kind === "plan") return <span className="truncate">{m.title}</span>
  if (m.kind !== "detail") return null
  if (m.category === "search") {
    const action = m.actions?.at(-1)
    return (
      <>
        <Globe size={15} />
        <span className="truncate">
          Web access · {action?.sites[0] ? (
            <SiteLink site={action.sites[0]} actions={[action]} />
          ) : (
            action?.summary || m.summary || action?.title || m.title
          )}
        </span>
      </>
    )
  }
  return (
    <>
      {m.category === "agent" && <UsersRound size={15} />}
      {m.category === "image" && <Image size={15} />}
      <span className="truncate">
        {m.title} {m.summary}
      </span>
    </>
  )
}

export function ActionLabel({ actions }: { actions: Row[] }) {
  let count = 0
  let running = false
  let start: number | undefined, end: number | undefined
  for (const row of actions) {
    const m = row.message
    count += actionCount(m)
    if (row.actionRunning) running = true
    // A saved item may have just one timestamp. It still bounds the group,
    // even if the only fully timed item is the last command.
    const first = row.actionStart ?? row.actionEnd
    const last = row.actionEnd ?? row.actionStart
    if (first != null) start = Math.min(start ?? Infinity, first)
    if (last != null) end = Math.max(end ?? -Infinity, last)
  }
  const label = `Run ${count} ${count === 1 ? "action" : "actions"}`
  return (
    <>
      <span className="action-count">{running ? <Working>{label}</Working> : label}</span>
      <span className="last-action">
        <LastAction m={actions.at(-1)!.message} />
      </span>
      <ActivityTime
        running={running}
        start={start}
        elapsed={start != null && end != null && end > start ? end - start : undefined}
      />
    </>
  )
}
