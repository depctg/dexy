import { SiteLink, siteURL } from "./SiteLink"
import { references } from "./references"
import { remarkVisualizations } from "./visualizations"
import {
  memo,
  useContext,
  useEffect,
  useMemo,
  useState,
  useRef,
  useLayoutEffect,
  type ReactNode,
} from "react"
import {
  ArrowDown,
  Upload,
  Globe,
  Ellipsis,
  Check,
  ChevronRight,
  Copy,
  File,
  FilePenLine,
  Pencil,
  Image as ImageIcon,
  Search,
  SquareTerminal,
  UsersRound,
  X,
} from "lucide-react"
import Markdown, { type Components } from "react-markdown"
import remarkGfm from "remark-gfm"
import remarkMath from "remark-math"
import rehypeKatex from "rehype-katex"
import "katex/dist/katex.min.css"
import hljs from "highlight.js/lib/common"
import {
  messageText,
  rowContaining,
  clock,
  duration,
  folder,
  type Session,
  type Message,
  type Row,
  type WebAction,
  type FileRef,
} from "./types"
import { Popover } from "./Popover"
import { Icon, Placeholder, Timer } from "./ui"

import {
  ActionLabel, FoldActions, groupActions, isAction, ExpandedActions, useActionDetails, useFoldActions,
} from "./ActionGroups"
import { ReadReply } from "./ReadReply"
import { Actions } from "./actions"
import { ActionStatus, Working, WorkingIcon } from "./ActivityProgress"
import { Compression } from "./Compression"
import { ActionOutput, Outputs, useActionOutput } from "./ActionOutput"
import type { Position, Reading } from "./readingCache"

export function Code({ text, lang = "" }: { text: string; lang?: string }) {
  const [copied, setCopied] = useState(false)
  const { copy } = useContext(Actions)
  useEffect(() => {
    if (!copied) return
    const timer = setTimeout(() => setCopied(false), 1800)
    return () => clearTimeout(timer)
  }, [copied])
  const html = useMemo(
    () =>
      text.length < 100000 && hljs.getLanguage(lang) ? hljs.highlight(text, { language: lang }).value : "",
    [text, lang],
  )
  return (
    <div className="code">
      <div className="code-head">
        {lang || "Text"}
        <Icon icon={copied ? Check : Copy} label="Copy code" action={() => copy(text).then(setCopied)} />
      </div>
      <pre>{html ? <code dangerouslySetInnerHTML={{ __html: html }} /> : <code>{text}</code>}</pre>
    </div>
  )
}
function FileButton({ file }: { file: FileRef }) {
  const { preview } = useContext(Actions)
  return (
    <button className="file" onClick={() => preview(file)}>
      {file.data && file.ext ? (
        <img alt="" src={"data:image/" + file.ext + ";base64," + file.data} />
      ) : (
        <File size={18} />
      )}
      {file.title}
    </button>
  )
}
function Link({ url, children }: { url?: string; children: ReactNode }) {
  const { preview } = useContext(Actions)
  if (!url) return <>{children}</>
  if (/^https:\/\//i.test(url))
    return (
      <a href={url} target="_blank" rel="noopener noreferrer">
        {children}
      </a>
    )
  if (/^(?!file:)[a-z][\w+.-]*:|^\/\/|^#/i.test(url)) return <>{children}</>
  return (
    <button className="link" onClick={() => preview({ path: url, title: folder(url) })}>
      {children}
    </button>
  )
}
// Keep code blocks and tables mounted as the reply grows so they retain their scroll position.
const markdownComponents: Components = {
  a: ({ href, children }) => <Link url={href}>{children}</Link>,
  img: ({ src, alt }) => <Link url={typeof src === "string" ? src : undefined}>{alt || "Image"}</Link>,
  table: ({ children }) => (
    <div className="table">
      <table>{children}</table>
    </div>
  ),
  pre: ({ children }) => <>{children}</>,
  code: ({ children, className, node }) => {
    const lang = className?.match(/language-([^ ]+)/)?.[1]
    return lang || node?.position?.start.line !== node?.position?.end.line ? (
      <Code text={String(children).trimEnd()} lang={lang} />
    ) : (
      <code>{children}</code>
    )
  },
}
export const RichText = memo(function RichText({ text }: { text: string }) {
  // Leave escaped delimiters inside code spans and fenced blocks intact.
  const source = text.replace(
    /(```[\s\S]*?(?:```|$)|`[^`]*`)|\\\[([\s\S]*?)\\\]|\\\((.+?)\\\)/g,
    (_, code, block, inline) => code ?? (block != null ? "\n$$\n" + block + "\n$$\n" : "$" + inline + "$"),
  )
  return (
    <div className="prose">
      <Markdown
        skipHtml
        remarkPlugins={[remarkGfm, remarkMath, remarkVisualizations]}
        rehypePlugins={[[rehypeKatex, { trust: false, maxExpand: 500, maxSize: 20 }]]}
        urlTransform={(url) => url}
        components={markdownComponents}
      >
        {source}
      </Markdown>
    </div>
  )
})
function Disclosure({ label, children }: { label: ReactNode; children: ReactNode }) {
  const [open, setOpen] = useState(false)
  return (
    <details onToggle={(e) => setOpen(e.currentTarget.open)}>
      <summary>
        {label}
        <ChevronRight size={15} />
      </summary>
      {open && <div className="details">{children}</div>}
    </details>
  )
}

function Interaction({ m }: { m: Extract<Message, { kind: "approval" | "input" }> }) {
  const { call, locked, error } = useContext(Actions)
  const [busy, setBusy] = useState(false)
  const [answers, setAnswers] = useState<Record<string, string>>({})
  const respond = (data: object) => {
    setBusy(true)
    call("respond", { key: m.id, ...data })
      .catch((e) => error(e.message))
      .finally(() => setBusy(false))
  }
  return (
    <fieldset disabled={locked || busy || !!m.resolution}>
      {m.kind === "approval" ? (
        <>
          <strong>{m.title}</strong>
          <p>{m.text}</p>
          {m.command && <Code text={m.command} lang={m.title.includes("File") ? "diff" : "bash"} />}
          {!m.resolution && (
            <div className="buttons">
              {m.choices.map((choice) => (
                <button
                  key={choice}
                  className={choice === "approve" ? "solid" : "pill"}
                  onClick={() => respond({ choice, revision: m.revision })}
                >
                  {choice[0].toUpperCase() + choice.slice(1)}
                </button>
              ))}
            </div>
          )}
        </>
      ) : (
        <form
          onSubmit={(e) => {
            e.preventDefault()
            respond({ answers })
          }}
        >
          {m.questions.map((q) => (
            <div key={q.id}>
              <strong>{q.header}</strong>
              <p>{q.question}</p>
              {q.options.map((o) => (
                <label className="option" key={o.label}>
                  <input
                    type="radio"
                    checked={answers[q.id] === o.label}
                    onChange={() => setAnswers({ ...answers, [q.id]: o.label })}
                  />
                  {o.label}
                  <small>{o.detail}</small>
                </label>
              ))}
              {(q.options.length === 0 || q.other) && (
                <input
                  type={q.secret ? "password" : "text"}
                  autoComplete="off"
                  placeholder="Your answer"
                  onChange={(e) => setAnswers({ ...answers, [q.id]: e.target.value })}
                />
              )}
            </div>
          ))}
          {!m.resolution && (
            <button className="solid" disabled={m.questions.some((q) => !answers[q.id]?.trim())}>
              Submit
            </button>
          )}
        </form>
      )}
      {m.resolution && <small>{m.resolution}</small>}
    </fieldset>
  )
}

function Sites({ sites, actions }: { sites: string[]; actions: WebAction[] }) {
  return sites.map((site, index) => (
    <span key={site}>
      {index > 0 && ", "}
      <SiteLink site={site} actions={actions} />
    </span>
  ))
}

function WebActivity({ m }: { m: Extract<Message, { kind: "detail" }> }) {
  // Older snapshots have a single search detail without the actions array.
  const actions = m.actions ?? [
    { id: "search", title: m.title, summary: m.summary, status: m.status, sites: [] },
  ]
  const sites = [...new Set(actions.flatMap((a) => a.sites))]
  const preview = sites.length ? (
    <Sites sites={sites} actions={actions} />
  ) : (
    actions.find((a) => a.summary)?.summary
  )
  const status = actions.find((a) => a.status && a.status !== "completed")?.status
  return (
    <Disclosure
      label={
        <>
          <Globe size={16} aria-hidden="true" />
          <span className="activity-label truncate">
            Web access {actions.length}
            {preview && <> · {preview}</>}
          </span>
          <ActionStatus status={status} />
        </>
      }
    >
      <ol className="web-actions">
        {actions.map((action) => (
          <li key={action.id}>
            <strong>{action.title}</strong> {action.status && <small>{action.status}</small>}
            {action.summary?.split("\n").map((line, j) => (
              <div key={j}>{siteURL(line) ? <Link url={line}>{line}</Link> : line}</div>
            ))}
            <small>
              <Sites
                sites={action.sites.filter(
                  (site) => siteURL(action.summary?.split("\n", 1)[0])?.hostname !== site,
                )}
                actions={[action]}
              />
            </small>
          </li>
        ))}
      </ol>
    </Disclosure>
  )
}

function ImageActivity({ file, title }: { file: FileRef; title: string }) {
  const { preview } = useContext(Actions)
  return (
    <button className="image-activity" onClick={() => preview(file)}>
      <ImageIcon size={16} />
      <span className="activity-label truncate">
        {title} <code>{file.title}</code>
      </span>
      <ChevronRight size={15} />
    </button>
  )
}

// Keep hidden reasoning out of search, copy and folded activity counts too.
// The plugin leaves a running block at the tail until another message arrives.
export function useVisibleRows(rows: Row[], foldActions: boolean) {
  const tail = rows.at(-1)?.message
  const start = !foldActions && tail?.kind === "reasoning" && tail.running ? tail.start : undefined
  const [tick, refresh] = useState(0)
  const revealAt = start != null ? start * 1000 + 1000 : 0
  const waiting = revealAt > Date.now()
  useEffect(() => {
    if (!waiting) return
    const timer = setTimeout(() => refresh((n) => n + 1), revealAt - Date.now())
    return () => clearTimeout(timer)
  }, [waiting, revealAt, tick])

  return useMemo(() => {
    function visible(m: Message) {
      if (m.kind !== "reasoning") return true
      return !foldActions && (m.running ? !waiting : m.duration == null || m.duration >= 1)
    }
    function project(entries: Row[], inActivities = false) {
      const result: Row[] = []
      for (const row of entries) {
        const m = row.message
        // Reasoning starts as a live row and moves onto the following reply.
        // The final reasoning row inside completed Activities can lack a turn ID.
        const thought = m.kind === "group" ? m.items[0] : m
        const last = result.at(-1)
        if (
          foldActions &&
          thought?.kind === "reasoning" &&
          last &&
          isAction(last) &&
          (last.turn === row.turn || (inActivities && !row.turn))
        ) {
          const action = { ...last }
          if (thought.running) action.actionRunning = true
          if (thought.start != null) {
            action.actionStart = Math.min(action.actionStart ?? Infinity, thought.start)
            if (thought.duration != null)
              action.actionEnd = Math.max(action.actionEnd ?? -Infinity, thought.start + thought.duration)
          }
          result[result.length - 1] = action
        }
        if (!visible(m)) continue
        if (m.kind === "group" && !m.items.every(visible)) {
          const items = m.items.filter(visible)
          if (items.length) result.push({ ...row, message: { ...m, items } })
        } else if (m.kind === "activities") {
          const rows = project(m.rows, true)
          if (rows.length) result.push({ ...row, message: { ...m, rows } })
        } else result.push(row)
      }
      return result
    }
    return project(rows)
  }, [rows, waiting, foldActions])
}

type ActionRows = { actions: Row[]; cached?: Set<string> }

function GroupContents({ actions, cached }: ActionRows) {
  // A group can span the cached prefix and the live tail. Only the latter
  // can be expanded and subscribed to until its history page arrives.
  const live = useMemo(
    () => cached?.size ? actions.filter((row) => !cached.has(row.id)) : actions,
    [actions, cached],
  )
  const register = useContext(ExpandedActions)
  useEffect(() => register?.(live), [live, register])
  const waiting = live.some((row) => row.message.kind === "lazyAction")
  return (
    <>
      {live.length < actions.length && <small>Load earlier messages to see older actions.</small>}
      {live.map((row) => row.message.kind !== "lazyAction" && (
        <div key={row.id} data-action-id={row.id}>
          <Block m={row.message} />
        </div>
      ))}
      {waiting && <small data-output-pending>Loading actions…</small>}
    </>
  )
}

function ActionGroup({ actions, cached }: ActionRows) {
  return (
    <Disclosure label={<ActionLabel actions={actions} />}>
      <GroupContents actions={actions} cached={cached} />
    </Disclosure>
  )
}

function CompletedActivities({ rows }: { rows: Row[] }) {
  const { enabled: fold } = useContext(FoldActions)
  return (
    <Disclosure label={"Activity · " + rows.length}>
      {groupActions(rows, fold).map((row) =>
        "actions" in row ? (
          <ActionGroup key={row.id} actions={row.actions} />
        ) : (
          <Block key={row.id} m={row.message} />
        ),
      )}
    </Disclosure>
  )
}

function Block({ m }: { m: Message }): ReactNode {
  switch (m.kind) {
    case "group":
      return m.items.map((item, i) => <Block key={i} m={item} />)
    case "stream":
    case "markdown":
      return <RichText text={m.text} />
    case "text":
      return <div className="plain">{m.text}</div>
    case "actionSummary":
    case "lazyAction":
      return <small data-output-pending>Run {m.count} {m.count === 1 ? "action" : "actions"}</small>
    case "run":
      return (
        <Disclosure
          label={
            <>
              <SquareTerminal size={16} />
              <span className="activity-label truncate">
                {m.status === "running" ? "Running" : "Ran"} <code>{m.summary}</code>
              </span>
              <ActionStatus status={m.status} />
            </>
          }
        >
          <Code text={m.command} lang="bash" />
          {m.outputKey ? <ActionOutput id={m.outputKey} /> : m.output && <pre>{m.output}</pre>}
          {m.exit != null && <small>Exit code {m.exit}</small>}
        </Disclosure>
      )
    case "reasoning": {
      const steps = m.steps.filter((text) => text.trim())
      const label = m.running ? (
        <>
          <Working>Thinking</Working> <Timer start={m.start} />
          <span className="truncate">{steps.at(-1)}</span>
        </>
      ) : m.duration != null ? (
        "Thought for " + duration(m.duration)
      ) : (
        "Reasoning"
      )
      const notes = steps.map((text, i) => <RichText key={i} text={text} />)
      if (steps.length && (m.running || m.duration == null))
        return <Disclosure label={label}>{notes}</Disclosure>
      return (
        <>
          <div className="activity-event thought">{label}</div>
          {steps.length > 0 && <div className="details">{notes}</div>}
        </>
      )
    }
    case "edits":
      return (
        <Disclosure
          label={
            <>
              <FilePenLine size={16} />
              {m.batches.some((b) => b.status === "editing") && <Working>Editing</Working>}
              <div className="grow">
                {m.batches.map((b, i) => (
                  <div key={i}>
                    {b.changes.length
                      ? b.changes.map((c, j) => (
                          <div className="change" key={j}>
                            <span className="truncate">{folder(c.destination || c.path)}</span>
                            {b.status === "completed" ? (
                              <>
                                <span className="added">+{c.added}</span>
                                <span className="removed">−{c.removed}</span>
                              </>
                            ) : (
                              b.status !== "editing" && b.status
                            )}
                          </div>
                        ))
                      : b.status !== "editing" && b.status}
                  </div>
                ))}
              </div>
            </>
          }
        >
          {m.batches.map((b, i) => (
            <div key={i}>
              {b.changes.map((c, j) => (
                <div key={j}>
                  <Link url={c.destination || c.path}>
                    {c.path}
                    {c.destination && " → " + c.destination}
                  </Link>
                  <Code text={c.diff} lang="diff" />
                </div>
              ))}
              {b.output && <pre>{b.output}</pre>}
            </div>
          ))}
        </Disclosure>
      )
    case "activities":
      return <CompletedActivities rows={m.rows} />
    case "detail":
      if (m.category === "compression")
        return <Compression status={m.status} start={m.start} duration={m.duration} />
      if (m.category === "search") return <WebActivity m={m} />
      if (m.category === "image" && m.body?.kind === "preview")
        return <ImageActivity file={m.body} title={m.title} />
      if (m.category === "agent") {
        const label = (
          <>
            <UsersRound size={16} />
            <span className="activity-label truncate">
              {m.title} {m.summary && <code>{m.summary}</code>}
            </span>
            <ActionStatus status={m.status} />
          </>
        )
        return m.summary || m.body ? (
          <Disclosure label={label}>
            {m.summary && <Code text={m.summary} />}
            {m.body && <Block m={m.body} />}
          </Disclosure>
        ) : (
          <div className="activity-event">{label}</div>
        )
      }
      return m.outputKey || m.body ? (
        <Disclosure
          label={
            <>
              {m.title}
              <span className="truncate">{m.summary}</span>
            </>
          }
        >
          {m.outputKey ? (
            <ActionOutput id={m.outputKey}>{(text) => <Code text={text} />}</ActionOutput>
          ) : (
            m.body && <Block m={m.body} />
          )}
        </Disclosure>
      ) : (
        <div className="note">
          {m.title} {m.summary}
        </div>
      )
    case "plan":
      return (
        <div className="plan">
          <strong>{m.title}</strong>
          <div>{m.text}</div>
          {m.steps.map((s, i) => (
            <div key={i}>
              {s.state === "complete" ? "✓" : s.state === "active" ? "◉" : "○"} {s.title}
            </div>
          ))}
        </div>
      )
    case "approval":
    case "input":
      return <Interaction m={m} />
    case "code":
      return <Code text={m.text} lang={m.diff ? "diff" : ""} />
    case "preview":
      return <FileButton file={m} />
    case "unsupported":
      return (
        <Disclosure label={m.title}>
          <Code text={m.text} lang="json" />
        </Disclosure>
      )
    default:
      return <div className={"note " + m.kind}>{m.text}</div>
  }
}

function ReplyActions({ row, phone }: { row: Row; phone: boolean }) {
  const sources = phone
    ? [
        ...new Set(
          references(row.message)
            .map((file) => file.path)
            .filter((url): url is string => !!url && /^https:\/\//i.test(url)),
        ),
      ]
    : []
  const { copy, share } = useContext(Actions)
  const tools = useRef<HTMLDivElement>(null)
  // Use the rendered reply for link labels and formatted text, excluding reasoning and controls.
  const spokenText = () =>
    Array.from(tools.current!.parentElement!.querySelectorAll<HTMLElement>(":scope > .prose, :scope > .plain"))
      .map((block) => block.innerText)
      .join("\n")
  const copyReply = () => copy(messageText(row.message))
  return (
    <div ref={tools} className="reply-tools">
      <Icon icon={Copy} label="Copy reply" action={copyReply} />
      <ReadReply text={spokenText} />
      {phone && (
        <>
          <Icon icon={Upload} label="Share reply" action={() => share(messageText(row.message))} />
          <Popover className="reply-actions" label="Reply details" trigger={<Ellipsis size={18} />}>
            {(close) => (
              <div>
                {row.duration != null && <div>Worked for {duration(row.duration)}</div>}
                {row.time && new Date(row.time * 1000).toLocaleString()}
                <button
                  onClick={() => {
                    copyReply()
                    close()
                  }}
                >
                  <Copy size={16} />
                  Copy as Markdown
                </button>
              </div>
            )}
          </Popover>
          {sources.length > 0 && (
            <Popover
              className="reply-sources"
              label="Sources"
              trigger={
                <>
                  <Globe size={15} />
                  Sources
                </>
              }
            >
              {() =>
                sources.map((url) => (
                  <a key={url} href={url} target="_blank" rel="noopener noreferrer">
                    {url}
                  </a>
                ))
              }
            </Popover>
          )}
        </>
      )}
    </div>
  )
}

function EditMessage({ row, cached }: { row: Row; cached?: boolean }) {
  const { edit } = useContext(Actions)
  return edit && !cached ? (
    <Icon label="Edit message" icon={Pencil} action={() => edit(row)} />
  ) : (
    <Placeholder className="icon" />
  )
}

const Entry = memo(function Entry({
  row,
  hit,
  phone,
  cached,
}: { row: Row; hit: boolean; phone: boolean; cached?: boolean }) {
  const [showTime, setShowTime] = useState(false)
  const bubble = phone && row.role === "user" && row.message.kind === "text" && row.time != null
  return (
    <article
      data-row-id={row.id}
      inert={cached}
      className={(row.role === "user" ? "user" : row.final ? "final" : "activity") + (hit ? " hit" : "")}
    >
      {phone && row.final && row.duration != null && row.duration >= 1 && row.message.kind !== "group" && (
        <Disclosure label={"Worked for " + duration(row.duration)}>
          <small>Finished {row.time ? clock(row.time) : "this turn"}</small>
        </Disclosure>
      )}
      {bubble && row.message.kind === "text" ? (
        <button
          className="plain"
          aria-expanded={showTime}
          title="Show sent time"
          onClick={() => setShowTime(!showTime)}
        >
          {row.message.text}
        </button>
      ) : (
        <Block m={row.message} />
      )}
      {row.final && <ReplyActions row={row} phone={phone} />}
      {row.interruption && row.message.kind !== "interruption" && <small>{row.interruption}</small>}
      {((row.final && !phone) || (row.role === "user" && (!bubble || showTime))) && (
        <div className="time">
          {row.duration != null && "Worked for " + duration(row.duration) + "  "}
          {row.time && clock(row.time)}
          {row.role === "user" && row.editable && <EditMessage row={row} cached={cached} />}
        </div>
      )}
    </article>
  )
})

// Anchor to the first visible row rather than a distance from the end.
// A session can receive new messages or load more history while it is closed.
function firstVisible(items: HTMLCollection, top: number) {
  let low = 0,
    high = items.length
  while (low < high) {
    const i = (low + high) >>> 1
    if (items[i].getBoundingClientRect().bottom <= top) low = i + 1
    else high = i
  }
  // Skip the history gap and Load earlier button.
  while (items[low] && !items[low].matches("article, [data-action-id]")) low++
  return items[low] as HTMLElement | undefined
}

function visiblePosition(item: HTMLElement, top: number): Position | undefined {
  const id = item.dataset.rowId
  if (!id) return
  const open = Array.from(item.querySelectorAll("details")).flatMap((d, index) => (d.open ? [index] : []))
  return { id, offset: item.getBoundingClientRect().top - top, open: open.length ? open : undefined }
}

const noRows: Row[] = []

export function Transcript({
  view,
  actionSession,
  foldActions,
  phone,
  rows,
  progress,
  earlier,
  loading,
  search,
  close,
}: {
  phone: boolean
  view: number
  actionSession?: Session
  foldActions: boolean
  rows: Row[]
  progress?: Reading
  earlier: boolean
  loading: boolean
  search: boolean
  close: () => void
}) {
  const { call, error } = useContext(Actions)
  const ref = useRef<HTMLDivElement>(null),
    end = useRef(true),
    revealing = useRef<{ top?: number; cancel: () => void } | undefined>(undefined),
    anchor = useRef<number | null>(null)
  const [away, setAway] = useState(false)
  const [q, setQ] = useState(""),
    [index, setIndex] = useState(0)
  // A prepend can extend the first action group, changing its first row.
  // Retain its React key so the disclosure and its open children stay mounted.
  const groupKeys = useRef(new Set<string>())
  const prefix = useVisibleRows(progress?.prefix ?? noRows, foldActions)
  const cached = useMemo(() => new Set(prefix.map((row) => row.id)), [prefix])
  // Include the preview only in rendering, not search, actions or server splices.
  const presentation = useMemo(() => (prefix.length ? prefix.concat(rows) : rows), [prefix, rows])
  const folding = useFoldActions(foldActions, rows, view, actionSession?.id)
  const displayed = useMemo(
    () =>
      foldActions
        ? groupActions(presentation, true).map((row) =>
            "actions" in row
              ? { ...row, key: row.actions.find((action) => groupKeys.current.has(action.id))?.id ?? row.id }
              : row,
          )
        : presentation,
    [presentation, foldActions],
  )
  useLayoutEffect(() => {
    groupKeys.current.clear()
    if (foldActions) for (const row of displayed) if ("actions" in row) groupKeys.current.add(row.key)
  }, [displayed, foldActions])
  const visible = useRef<{ first: string; node: HTMLElement; y: number } | undefined>(undefined)
  const querying = search && !!q
  const register = useActionDetails(progress?.restoring ? undefined : actionSession, view, foldActions, querying)
  const outputs = useActionOutput(rows, search ? q : "", !!progress?.restoring)
  const { hits } = outputs
  const match = rows[hits[index % hits.length]]?.id
  function trackScroll(el: HTMLElement) {
    if (!el.clientHeight || !rows.length) return
    if (revealing.current) {
      const { top, cancel } = revealing.current
      if (top === undefined || top === el.scrollTop) return
      cancel()
    }
    // A compact preview may fit on screen until the live actions arrive.
    if (progress?.restoring && el.scrollHeight <= el.clientHeight) return
    const wasAtEnd = end.current
    end.current = el.scrollHeight - el.scrollTop - el.clientHeight < 60
    setAway(!end.current)
    if (!progress || document.hidden) return
    if (end.current) {
      if (!wasAtEnd) progress.save()
    } else {
      const top = el.getBoundingClientRect().top
      const item = firstVisible(el.firstElementChild!.children, top)
      if (!item) return
      const actions = item.querySelector(":scope[data-action-group] > details[open] > .details")
      const node = (actions && firstVisible(actions.children, top)) || item
      visible.current = { first: rows[0].id, node, y: node.getBoundingClientRect().top - top + el.scrollTop }
      const position = visiblePosition(item, top)
      if (position) progress.save(position)
    }
  }
  // Only measure the visible range when a tail snapshot is actually saved.
  useLayoutEffect(() => {
    if (!progress) return
    progress.firstVisible = () => {
      const el = ref.current
      if (el?.clientHeight)
        return firstVisible(el.firstElementChild!.children, el.getBoundingClientRect().top)?.dataset.rowId
    }
    return () => {
      progress.firstVisible = undefined
    }
  }, [progress])
  // Position both the cached transcript and the reconciled server transcript.
  // A user can keep scrolling between the two, so read the latest position.
  useLayoutEffect(() => {
    const saved = progress?.position
    if (!saved) {
      end.current = true
      setAway(false)
      return
    }
    if (!rows.length) return
    const el = ref.current!
    const row = rowContaining(presentation, saved.id)
    const wrapper =
      row && displayed.find((r) => r.id === row.id || ("actions" in r && r.actions.includes(row)))
    const item = wrapper && el.querySelector<HTMLElement>(`article[data-row-id="${CSS.escape(wrapper.id)}"]`)
    if (!item) {
      if (progress.restoring) setAway(true)
      else {
        // A stalled or failed page may still contain this bookmark. Keep
        // it for the next attempt unless the whole history was exhausted.
        if (!earlier) progress.save()
        end.current = true
        el.scrollTop = el.scrollHeight
        setAway(false)
      }
      return
    }
    end.current = false
    const cancel = () => {
      observer.disconnect()
      revealing.current = undefined
    }
    revealing.current = { cancel }
    // A disclosure mounts its children asynchronously. Restore outer details
    // before inner ones and measure the offset only once the text is present.
    let index = 0
    const reveal = () => {
      const details = item.querySelectorAll("details")
      while (saved.open && index < saved.open.length) {
        // Until earlier actions mount, the saved index may point to a
        // later group in the same Activity, even if that index exists.
        if (item.querySelector("[data-output-pending]")) break
        const detail = details[saved.open[index]]
        // A cached disclosure can already be open while its toggle event
        // is still pending. Wait for its contents before opening the next.
        if (detail && !detail.querySelector(":scope > .details")) {
          detail.open = true
          return
        }
        index++
      }
      const offset = item.getBoundingClientRect().top - el.getBoundingClientRect().top
      // The saved offset may be deep inside an unloaded command output.
      // Show its header while waiting, without recording the placeholder
      // as a new bookmark. A scroll away cancels this pending adjustment.
      if (item.querySelector("[data-output-pending]")) {
        if (revealing.current?.top === undefined) {
          el.scrollTop += offset
          revealing.current = { top: el.scrollTop, cancel }
          setAway(true)
        }
        return
      }
      cancel()
      el.scrollTop += offset - saved.offset
      trackScroll(el)
    }
    const observer = new MutationObserver(reveal)
    observer.observe(item, { childList: true, subtree: true })
    reveal()
    return cancel
  }, [progress?.key, progress?.restoring, !!rows.length])
  useLayoutEffect(() => {
    const el = ref.current!
    if (anchor.current !== null && !loading) {
      el.scrollTop = el.scrollHeight - anchor.current
      anchor.current = null
    } else if (end.current && match == null) el.scrollTop = el.scrollHeight
    else if (anchor.current === null && !progress?.restoring && match == null) {
      // Automatic pages can arrive while reading. An expanded action can
      // move within its group even when the article itself hasn't moved.
      const saved = visible.current
      if (saved && saved.first !== rows[0]?.id && el.contains(saved.node)) {
        const y = saved.node.getBoundingClientRect().top - el.getBoundingClientRect().top + el.scrollTop
        el.scrollTop += y - saved.y
      }
    }
    if (!end.current && anchor.current === null && match == null) trackScroll(el)
  }, [displayed, loading, match, outputs.values])
  useLayoutEffect(() => {
    if (match == null) return
    const el = ref.current!.querySelector<HTMLElement>(".hit")
    if (!el) return
    function reveal() {
      // Open the matching action without requesting every command's output.
      if (el?.hasAttribute("data-action-group")) {
        el.querySelector("details")!.open = true
        const action = el.querySelector<HTMLElement>(`[data-action-id="${CSS.escape(match!)}"]`)
        action?.querySelectorAll("details").forEach((d) => (d.open = true))
        action?.scrollIntoView({ block: "center" })
      } else el?.querySelectorAll("details").forEach((d) => (d.open = true))
    }
    const observer = new MutationObserver(reveal)
    observer.observe(el, { childList: true, subtree: true })
    el.scrollIntoView({ block: "center" })
    reveal()
    return () => observer.disconnect()
  }, [match, q, foldActions])
  useLayoutEffect(() => {
    const el = ref.current!
    const observer = new ResizeObserver(() => {
      if (end.current) el.scrollTop = el.scrollHeight
    })
    observer.observe(el)
    observer.observe(el.firstElementChild!)
    return () => observer.disconnect()
  }, [])
  const paging = loading && !prefix.length
  return (
    <>
      {search && (
        <div className="find">
          <Search size={17} />
          <input
            autoFocus
            placeholder="Find in chat"
            value={q}
            onChange={(e) => {
              setQ(e.target.value)
              setIndex(0)
            }}
            onKeyDown={(e) => {
              if (e.key === "Enter") setIndex(index + 1)
              if (e.key === "Escape") close()
            }}
          />
          {outputs.searching || (querying && actionSession?.lazyActions && !actionSession.allActions) ? (
            <WorkingIcon label="Searching output" />
          ) : (
            outputs.failed && <small>Some output unavailable</small>
          )}
          <button onClick={() => setIndex(index + 1)}>
            {hits.length ? (index % hits.length) + 1 + " / " + hits.length : "0"} ↓
          </button>
          <Icon icon={X} label="Close search" action={close} />
        </div>
      )}
      <div className="scroll" ref={ref} onScroll={(e) => trackScroll(e.currentTarget)}>
        <div className="column transcript" inert={progress?.restoring}>
          {(earlier || progress?.previewEarlier) && (
            <button
              className="earlier pill"
              disabled={loading || progress?.restoring}
              onClick={() => {
                const el = ref.current!
                anchor.current = el.scrollHeight - el.scrollTop
                call("earlier").catch((e) => error(e.message))
              }}
            >
              <span className={paging ? "placeholder" : undefined}>Load earlier messages</span>
              {paging && <WorkingIcon label="Loading earlier messages" />}
            </button>
          )}
          {progress?.context && (
            <div inert>
              {progress.context.prompt && (
                <article className="user">
                  <div className="plain">{progress.context.prompt}</div>
                </article>
              )}
              {progress.context.update && (
                <article className="activity">
                  <RichText text={progress.context.update} />
                </article>
              )}
              <small>Some intervening activity isn’t loaded.</small>
            </div>
          )}
          <ExpandedActions.Provider value={register}>
            <Outputs.Provider value={outputs}>
              <FoldActions.Provider value={folding}>
                {displayed.map((row) =>
                  "actions" in row ? (
                    <article
                      key={row.key}
                      data-row-id={row.id}
                      data-action-group=""
                      inert={cached.has(row.actions.at(-1)!.id)}
                      className={match && row.actions.some((r) => r.id === match) ? "activity hit" : "activity"}
                    >
                      <ActionGroup actions={row.actions} cached={cached} />
                    </article>
                  ) : (
                    <Entry
                      key={row.id}
                      row={row}
                      phone={phone}
                      hit={match === row.id}
                      cached={cached.has(row.id)}
                    />
                  ),
                )}
              </FoldActions.Provider>
            </Outputs.Provider>
          </ExpandedActions.Provider>
        </div>
      </div>
      {away && (
        <div className="jump">
          <button
            aria-label="Jump to latest"
            className="latest icon"
            onClick={() => {
              const el = ref.current!
              revealing.current?.cancel()
              el.scrollTop = el.scrollHeight
              if (progress?.restoring) progress.save()
              trackScroll(el)
            }}
          >
            <ArrowDown size={18} />
          </button>
        </div>
      )}
    </>
  )
}
