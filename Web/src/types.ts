export type Target = { id: string; name: string }
export type Thread = {
  source?: Target
  canRename?: boolean
  id: string
  title: string
  directory?: string
  status: string
  time: number
  archived?: boolean
}
export type Model = { id: string; name: string; efforts: string[]; defaultEffort?: string }
export type Profile = { id: string; description?: string; allowed: boolean }
export type Agent = { id: string; name: string; status: string; hasThread: boolean }
export type TurnContext = { turn: string; prompt?: string; update?: string }
export type Session = {
  lazyActions?: boolean
  allActions?: boolean
  turnContext?: TurnContext
  agents?: Agent[]
  id?: string
  title: string
  archived: boolean
  deleted?: boolean
  readOnly: boolean
  connected: boolean
  connecting: boolean
  earlier: boolean
  loadingEarlier: boolean
  loadingRecent?: boolean
  historyUnavailable?: boolean
  refreshFailed: boolean
  issue?: string
  notice?: string
  turn?: string
  start?: number
  pending: boolean
  canStop: boolean
  idle: boolean
  editRevision?: string
  features: string[]
  forkSource?: string
  model?: string
  provider?: string
  effort?: string
  context?: number
  weekly?: number
  weeklyReset?: number
  account?: string
  directory?: string
  profile?: string
  mode?: string
  approval?: string
  plan: boolean
  goal?: { state: string; text: string }
  commands: { name: string; detail: string; argument: string }[]
}
export const canMessage = (s: Session) => s.idle || (!!s.turn && s.features.includes("steer"))

export type Row = {
  prompt?: Extract<Message, { kind: "input" }>
  editable?: boolean
  turn?: string
  actionStart?: number
  actionEnd?: number
  actionDuration?: number
  actionRunning?: boolean
  id: string
  message: Message
  role?: string
  final: boolean
  interruption?: string
  time?: number
  duration?: number
}
export type FileRef = { title: string; path?: string; ext?: string; data?: string; text?: string }
type Change = {
  path: string
  destination?: string
  diff: string
  action: string
  added: number
  removed: number
}
type Question = {
  id: string
  header: string
  question: string
  secret: boolean
  other: boolean
  options: { label: string; detail: string }[]
}
export type WebAction = {
  id: string
  title: string
  summary?: string
  sites: string[]
  siteURLs?: Record<string, string>
  status?: string
}

export type Message =
  | { kind: "text" | "stream" | "status" | "error" | "interruption" | "markdown"; text: string }
  | { kind: "unsupported"; title: string; text: string }
  | { kind: "code"; text: string; diff: boolean }
  | { kind: "group"; items: Message[] }
  | { kind: "activities"; rows: Row[] }
  | { kind: "lazyAction"; count: number; agentIDs?: string[]; paths?: string[]; files?: FileRef[] }
  | { kind: "actionSummary"; category: string; label: string; status?: string; count: number }
  | {
      kind: "run"
      command: string
      outputKey?: string
      summary: string
      status: "running" | "completed" | "failed" | "declined" | "interrupted"
      output?: string
      exit?: number
    }
  | { kind: "reasoning"; steps: string[]; running: boolean; start?: number; duration?: number }
  | { kind: "edits"; batches: { changes: Change[]; output?: string; status: string }[] }
  | {
      kind: "detail"
      title: string
      category: string
      start?: number
      duration?: number
      agentIDs?: string[]
      actions?: WebAction[]
      summary?: string
      status?: string
      body?: Message
      outputKey?: string
    }
  | { kind: "plan"; title: string; text?: string; steps: { title: string; state: string }[] }
  | {
      kind: "approval"
      title: string
      id: string
      revision?: string
      command?: string
      text?: string
      choices: string[]
      resolution?: string
    }
  | { kind: "input"; id: string; questions: Question[]; answers?: Record<string, string>; resolution?: string }
  | ({ kind: "preview" } & FileRef)

type Results = {
  targets: { items: Target[] }
  select: unknown
  list: {
    items: Thread[]
    cursor?: string
    version?: string
    name: string
    diagnostic?: string
    canRename: boolean
  }
  models: { items: Model[]; error?: string }
  profiles: { items: Profile[] }
  earlier: { advanced?: boolean }
  output: { outputs: Record<string, string>; split?: false } | { split: true }
  edit: { accepted: boolean; rolledBack: boolean }
  send: { accepted?: boolean; section?: string }
  retryEdit: Results["send"]
  fork: { id: string }
  fresh: { id: string; inherit: string }
  preview: FileRef
}
export const transcriptOptions = () => ({
  lazyActions: true,
  all: localStorage.foldActions === "false",
  lazyOutput: true,
  lazyToolOutput: true,
})

export type Operation =
  | keyof Results
  | "actions"
  | "open"
  | "observe"
  | "close"
  | "unlist"
  | "retry"
  | "rename"
  | "archive"
  | "delete"
  | "fold"
  | "model"
  | "effort"
  | "directory"
  | "profile"
  | "answer"
  | "respond"
  | "stop"
export type Call = <K extends Operation>(
  op: K,
  fields?: Record<string, unknown>,
) => Promise<K extends keyof Results ? Results[K] : unknown>
export type Update =
  | { event: "reverted"; view: number; thread: string }
  | { event: "sessions"; target: string; unavailable?: boolean; deleted?: string }
  | { event: "state"; view: number; reset?: boolean; state: Session; at: number; remove: number; rows: Row[] }
  | { event: "finished"; view: number; turn: string; status: string }
export const isRunningAgent = (agent: Agent) => agent.status === "running"
export const folder = (path?: string) => path?.split(/[/\\]/).filter(Boolean).pop() || path || "Other"
export const clock = (time: number) =>
  new Date(time * 1000).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" })
export function duration(time: number) {
  const seconds = Math.max(0, Math.floor(time))
  return [
    seconds >= 3600 && Math.floor(seconds / 3600) + "h",
    seconds >= 60 && (Math.floor(seconds / 60) % 60) + "m",
    (seconds % 60) + "s",
  ]
    .filter(Boolean)
    .join(" ")
}

// A previously bookmarked web action may now be inside a larger group
// after earlier pages have been loaded or the transcript was refreshed.
export function rowContaining(rows: Row[], id: string) {
  return rows.find(
    ({ id: key, message }) =>
      key === id || (message.kind === "detail" && message.actions?.some((action) => action.id === id)),
  )
}

type TextSearch = { output: (key: string) => string }

export function rowText(row: Row, search?: TextSearch) {
  const text = messageText(row.message, search)
  return row.prompt ? [text, messageText(row.prompt, search)].filter(Boolean).join("\n") : text
}

export function messageText(m: Message, search?: TextSearch): string {
  switch (m.kind) {
    case "group":
      return m.items.map((item) => messageText(item, search)).join("\n")
    case "activities":
      return m.rows.map((r) => messageText(r.message, search)).join("\n")
    case "detail":
      if (m.actions)
        return [m.title, ...m.actions.flatMap((a) => [a.title, a.status, a.summary, ...a.sites])].join("\n")
      return [
        m.title,
        m.status,
        m.summary,
        m.outputKey ? search?.output(m.outputKey) : m.body && messageText(m.body, search),
      ].join("\n")
    case "lazyAction":
      return ""
    case "actionSummary":
      return m.label
    case "run":
      return [m.command, m.output ?? (m.outputKey && search?.output(m.outputKey)), m.status].join("\n")
    case "approval":
      return [m.title, m.command, m.text].join("\n")
    case "input":
      return m.questions
        .flatMap((q) => {
          // User answers belong in search, never in copied, shared or spoken assistant replies.
          const details = m.resolution
            ? [search && !q.secret && m.answers?.[q.id]]
            : q.options.map((o) => [o.label, o.detail].filter(Boolean).join(" "))
          return [q.header, q.question, ...details]
        })
        .filter(Boolean)
        .join("\n")
    case "plan":
      return [m.title, m.text, ...m.steps.map((s) => s.title)].join("\n")
    case "reasoning":
      return m.steps.join("\n")
    case "edits":
      return m.batches
        .map((b) =>
          [b.output, ...b.changes.map((c) => [c.path, c.destination, c.diff].join("\n"))].join("\n"),
        )
        .join("\n")
    case "preview":
      return m.title
    case "unsupported":
      return m.title + "\n" + m.text
    default:
      return m.text
  }
}

export function actionCount(m: Message) {
  if (m.kind === "actionSummary" || m.kind === "lazyAction") return m.count
  if (m.kind === "detail") return m.actions?.length || 1
  if (m.kind === "edits") return m.batches.length || 1
  return 1
}
