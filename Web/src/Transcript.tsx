import { SiteLink, siteURL } from "./SiteLink"
import { references } from "./references"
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
  Image as ImageIcon,
  Loader,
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
  type Message,
  type Row,
  type WebAction,
  type FileRef,
} from "./types"
import { Popover } from "./Popover"
import { Icon, Timer } from "./ui"

import { Actions } from "./actions"
import { CommandOutput, Outputs, useCommandOutput } from "./CommandOutput"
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
        remarkPlugins={[remarkGfm, remarkMath]}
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
          <Globe size={16} role="img" aria-label="Web activity" />
          <span className="activity-label truncate">
            {actions.length}
            {preview && <> · {preview}</>}
          </span>
          {status && <small className="run-status">{status}</small>}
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
export function useVisibleRows(rows: Row[]) {
  const tail = rows.at(-1)?.message
  const start = tail?.kind === "reasoning" && tail.running ? tail.start : undefined
  const [tick, refresh] = useState(0)
  const revealAt = start != null ? start * 1000 + 1000 : 0
  const waiting = revealAt > Date.now()
  useEffect(() => {
    if (!waiting) return
    const timer = setTimeout(() => refresh((n) => n + 1), revealAt - Date.now())
    return () => clearTimeout(timer)
  }, [waiting, revealAt, tick])

  return useMemo(() => {
    function visible(m: Message): boolean {
      return m.kind !== "reasoning" || (m.running ? !waiting : m.duration == null || m.duration >= 1)
    }
    function project(entries: Row[]) {
      const result: Row[] = []
      for (const row of entries) {
        const m = row.message
        if (!visible(m)) continue
        if (m.kind === "group" && !m.items.every(visible)) {
          const items = m.items.filter(visible)
          if (items.length) result.push({ ...row, message: { ...m, items } })
        } else if (m.kind === "activities") {
          const rows = project(m.rows)
          if (rows.length) result.push({ ...row, message: { ...m, rows } })
        } else result.push(row)
      }
      return result
    }
    return project(rows)
  }, [rows, waiting])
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
    case "run":
      return (
        <Disclosure
          label={
            <>
              <SquareTerminal size={16} />
              <span className="activity-label truncate">
                {m.status === "running" ? "Running" : "Ran"} <code>{m.summary}</code>
              </span>
              <small className="run-status">{m.status}</small>
            </>
          }
        >
          <Code text={m.command} lang="bash" />
          {m.outputKey ? <CommandOutput id={m.outputKey} /> : m.output && <pre>{m.output}</pre>}
          {m.exit != null && <small>Exit code {m.exit}</small>}
        </Disclosure>
      )
    case "reasoning": {
      const steps = m.steps.filter((text) => text.trim())
      const label = m.running ? (
        <>
          Thinking <Timer start={m.start} />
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
                              b.status
                            )}
                          </div>
                        ))
                      : b.status}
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
      return (
        <Disclosure label={"Activity · " + m.rows.length}>
          {m.rows.map((row) => (
            <Block key={row.id} m={row.message} />
          ))}
        </Disclosure>
      )
    case "detail":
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
            {m.status && <small className="run-status">{m.status}</small>}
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
      return m.body ? (
        <Disclosure
          label={
            <>
              {m.title}
              <span className="truncate">{m.summary}</span>
            </>
          }
        >
          <Block m={m.body} />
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
  const copyReply = () => copy(messageText(row.message))
  return (
    <div className="reply-tools">
      <Icon icon={Copy} label="Copy reply" action={copyReply} />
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

const Entry = memo(function Entry({ row, hit, phone }: { row: Row; hit: boolean; phone: boolean }) {
  const [showTime, setShowTime] = useState(false)
  const bubble = phone && row.role === "user" && row.message.kind === "text" && row.time != null
  return (
    <article
      data-row-id={row.id}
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
        </div>
      )}
    </article>
  )
})

// Anchor to the first visible row rather than a distance from the end.
// A session can receive new messages or load more history while it is closed.
function visiblePosition(el: HTMLElement): Position | undefined {
  const items = el.firstElementChild!.children
  const top = el.getBoundingClientRect().top
  let low = 0,
    high = items.length
  while (low < high) {
    const i = (low + high) >>> 1
    if (items[i].getBoundingClientRect().bottom <= top) low = i + 1
    else high = i
  }
  // The Load earlier button may be the first visible element.
  const item = (items[low]?.matches("article") ? items[low] : items[low + 1]) as HTMLElement | undefined
  const id = item?.dataset.rowId
  if (!item || !id) return
  const open = Array.from(item.querySelectorAll("details")).flatMap((d, index) => (d.open ? [index] : []))
  return { id, offset: item.getBoundingClientRect().top - top, open: open.length ? open : undefined }
}

export function Transcript({
  phone,
  rows,
  progress,
  earlier,
  loading,
  search,
  close,
}: {
  phone: boolean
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
  const outputs = useCommandOutput(rows, search ? q : "", !!progress?.restoring)
  const { hits } = outputs
  const match = hits[index % hits.length]
  function trackScroll(el: HTMLElement) {
    if (!el.clientHeight || !rows.length) return
    if (revealing.current) {
      const { top, cancel } = revealing.current
      if (top === undefined || top === el.scrollTop) return
      cancel()
    }
    const wasAtEnd = end.current
    end.current = el.scrollHeight - el.scrollTop - el.clientHeight < 60
    setAway(!end.current)
    if (!progress || document.hidden) return
    if (end.current) {
      if (!wasAtEnd) progress.save()
    } else {
      const position = visiblePosition(el)
      if (position) progress.save(position)
    }
  }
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
    const row = rowContaining(rows, saved.id)
    const item = row && el.querySelector<HTMLElement>(`article[data-row-id="${CSS.escape(row.id)}"]`)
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
        const detail = details[saved.open[index++]]
        if (detail && !detail.open) {
          detail.open = true
          return
        }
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
    if (!end.current && !loading && match == null) trackScroll(el)
  }, [rows, loading, match, outputs.values])
  useLayoutEffect(() => {
    if (match == null) return
    const el = ref.current!.querySelector<HTMLElement>(".hit")
    if (!el) return
    function reveal() {
      el?.querySelectorAll("details").forEach((d) => (d.open = true))
    }
    const observer = new MutationObserver(reveal)
    observer.observe(el, { childList: true, subtree: true })
    reveal()
    el.scrollIntoView({ block: "center" })
    return () => observer.disconnect()
  }, [match, q])
  useLayoutEffect(() => {
    const el = ref.current!
    const observer = new ResizeObserver(() => {
      if (end.current) el.scrollTop = el.scrollHeight
    })
    observer.observe(el)
    observer.observe(el.firstElementChild!)
    return () => observer.disconnect()
  }, [])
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
          {outputs.searching ? (
            <Loader size={16} aria-label="Searching output" />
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
          {earlier && (
            <button
              className="earlier pill"
              disabled={loading || progress?.restoring}
              onClick={() => {
                const el = ref.current!
                anchor.current = el.scrollHeight - el.scrollTop
                call("earlier").catch((e) => error(e.message))
              }}
            >
              {loading ? <Loader size={16} /> : "Load earlier messages"}
            </button>
          )}
          <Outputs.Provider value={outputs}>
            {rows.map((row, i) => (
              <Entry key={row.id} row={row} phone={phone} hit={match === i} />
            ))}
          </Outputs.Provider>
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
