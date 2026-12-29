import { actionCount, type Message, type Row, type TurnContext } from "./types"

export const budget = 32 * 1024 * 1024
export type Snapshot = {
  rows: Row[]
  bytes: number
  first?: string
  context?: TurnContext
  earlier?: boolean
  readOnlyHeight?: number
}

const recentBudget = 2 * 1024 * 1024
const byteLength = (value: unknown) => new Blob([JSON.stringify(value)]).size

// Size immutable rows once, so scrolling never re-serializes a transcript.
const sizes = new WeakMap<Row, number>()
function rowSize(row: Row) {
  let size = sizes.get(row)
  if (size === undefined) {
    size = byteLength(row)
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

// Retain the conversation around a long run of actions, not just the last
// few raw rows that collapse into a single disclosure. Only read text from
// messages, never command output, tool payloads, or hidden reasoning.
function excerpt(message: Message): string | undefined {
  if (message.kind === "group") {
    for (const child of message.items) {
      const text = excerpt(child)
      if (text) return text
    }
  }
  if (message.kind === "text" || message.kind === "stream" || message.kind === "markdown") {
    if (!message.text.trim()) return
    return message.text.length > 2000 ? message.text.slice(0, 2000) + "…" : message.text
  }
}

function turnContext(rows: Row[], previous?: TurnContext) {
  const turn = rows.at(-1)?.turn
  if (!turn) return
  let prompt: string | undefined
  let update: string | undefined
  for (let i = rows.length - 1; i >= 0 && rows[i].turn === turn; i--) {
    const row = rows[i]
    if (!update && row.role === "assistant") update = excerpt(row.message)
    if (row.role === "user") {
      prompt = excerpt(row.message)
      break
    }
  }
  // A short first page can arrive while the same turn is still running.
  if (previous?.turn === turn && !prompt) {
    prompt = previous.prompt
    update ??= previous.update
  }
  if (prompt || update) return { turn, prompt, update }
}

// This context fills a gap above the first real row. Never splice a
// partial cached turn into live history or expose stale controls.
export function missingContext(rows: Row[], context?: TurnContext) {
  if (!context || rows[0]?.turn !== context.turn || rows.at(-1)?.turn !== context.turn) return
  if (rows.some((row) => row.role === "user")) return
  if (rows.some((row) => row.role === "assistant" && excerpt(row.message)))
    return context.prompt ? { turn: context.turn, prompt: context.prompt } : undefined
  return context
}

// Retain only action counts and row timing, including after explicit expansion.
// Real rows return with history. Deferred results live only in the active view.
const summaries = new WeakMap<Row, Row>()
const summarized = new WeakMap<Row[], Row[]>()
function summaryRows(rows: Row[]): Row[] {
  const previous = summarized.get(rows)
  if (previous) return previous
  const compact = rows.map(summary)
  summarized.set(rows, compact)
  return compact
}

function preview(m: Message): Message {
  switch (m.kind) {
    case "group":
      return { kind: "group", items: m.items.map(preview) }
    case "activities":
      return { kind: "activities", rows: summaryRows(m.rows) }
    case "reasoning":
      // Preserve the action timer without storing hidden reasoning steps.
      return { ...m, steps: [] }
    case "actionSummary":
    case "detail":
      if (m.category === "session" || m.category === "compression") return m
    // Fall through to the same placeholder used by the live projection.
    case "lazyAction":
    case "run":
    case "edits":
    case "plan":
      return { kind: "lazyAction", count: actionCount(m) }
    default:
      return m
  }
}

function summary(row: Row): Row {
  let compact = summaries.get(row)
  if (!compact) {
    const message = preview(row.message)
    compact = message === row.message ? row : { ...row, message }
    summaries.set(row, compact)
  }
  return compact
}

// A bookmark describes a precise loaded range. Do not truncate it or
// otherwise change the row against which its offset is measured.
export function bookmarkedSnapshot(
  rows: Row[],
  earlier: boolean,
  context?: TurnContext,
): Snapshot | undefined {
  const compact = summaryRows(rows)
  const bytes = sizeOf(compact) + (context ? byteLength(context) : 0)
  if (bytes > budget) return
  return { first: compact[0].id, rows: compact, bytes, context, earlier }
}

// At the bottom, prefer a small recent conversation over a fixed row count.
// A single folded activity may contain hundreds of individual actions.
export function recentSnapshot(
  rows: Row[],
  earlier: boolean,
  recovered?: TurnContext,
  firstVisible?: string,
): Snapshot | undefined {
  const context = turnContext(rows, recovered)
  let bytes = 1 + (context ? byteLength(context) : 0)
  const tail: Row[] = []
  // A folded conversation can fit many messages in one viewport. Cutting
  // through it leaves a gap at the bottom until older live pages arrive.
  let covered = !firstVisible
  let prompts = 0
  let messages = 0
  for (let i = rows.length - 1; i >= 0 && tail.length < 2500; i--) {
    const row = summary(rows[i])
    const next = bytes + rowSize(row) + 1
    if (next > recentBudget) break
    tail.push(row)
    bytes = next
    if (row.role === "user") prompts++
    if (row.role) messages++
    covered ||= row.id === firstVisible
    if (covered && tail.length >= 32 && prompts && (messages >= 6 || (prompts >= 2 && messages > prompts))) break
  }
  if (!tail.length && context) {
    // A large message or attachment can exceed the whole preview budget.
    // Keep the excerpt and explicitly mark the gap until live data arrives.
    const last = rows.at(-1)!
    const omitted: Row = {
      id: last.id,
      turn: context.turn,
      final: false,
      message: { kind: "status", text: "Large item omitted from preview" },
    }
    bytes += rowSize(omitted) + 1
    tail.push(omitted)
  }
  if (!tail.length) return
  return { rows: tail.reverse(), bytes, context, earlier: earlier || tail.length < rows.length }
}

export function unchanged(previous: Snapshot | undefined, next: Snapshot | undefined) {
  if (!previous || !next) return previous === next
  return (
    previous.first === next.first &&
    previous.readOnlyHeight === next.readOnlyHeight &&
    previous.earlier === next.earlier &&
    previous.context?.turn === next.context?.turn &&
    previous.context?.prompt === next.context?.prompt &&
    previous.context?.update === next.context?.update &&
    (previous.rows === next.rows ||
      (previous.rows.length === next.rows.length && previous.rows.every((row, i) => row === next.rows[i])))
  )
}

// Cached progress is only a hint. Once its turn ends, keep the timing
// bounds but don't guess a final outcome until the live page arrives.
function stoppedMessage(m: Message): Message {
  if (m.kind === "reasoning" && m.running) return { ...m, running: false }
  if (m.kind === "detail" && m.category === "compression" && m.status === "running")
    return { ...m, status: undefined }
  if (m.kind === "group") return { ...m, items: m.items.map(stoppedMessage) }
  return m
}

function stoppedRow(row: Row): Row {
  const message = stoppedMessage(row.message)
  return row.actionRunning || message !== row.message ? { ...row, actionRunning: false, message } : row
}

export function needsResponse(message: Message): boolean {
  if (message.kind === "group") return message.items.some(needsResponse)
  if (message.kind === "activities") return message.rows.some((row) => needsResponse(row.message))
  return (message.kind === "approval" || message.kind === "input") && !message.resolution
}

function overlap(cached: Row[], first: Row | undefined) {
  return first ? cached.findIndex((row) => row.id === first.id && row.turn === first.turn) : -1
}

// A page of new actions may have no rows in common with the cached turn.
// A new prompt or a different turn is authoritative even without overlap.
export function hasHistoryGap(cached: Row[], rows: Row[], turn?: string) {
  if (!turn || cached.at(-1)?.turn !== turn) return false
  return !rows.some((row) => row.role === "user") && overlap(cached, rows[0]) < 0
}

// The first live page can be just a few actions. Keep the older cached
// rows read-only until a live page actually reaches them. Automatic paging
// can stop when a new turn arrives, even with older history outstanding.
export function cachedPrefix(rows: Row[], cached?: Snapshot, activeTurn?: string) {
  if (!cached || !rows.length) return
  const start = overlap(cached.rows, rows[0])
  if (start <= 0) return
  const live = new Set(rows.map((row) => row.id))
  return cached.rows
    .slice(0, start)
    .filter((row) => !live.has(row.id))
    .map((row) => activeTurn && row.turn === activeTurn ? row : stoppedRow(row))
}
