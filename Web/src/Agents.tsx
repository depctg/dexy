import { Bot, UsersRound } from "lucide-react"
import { isRunningAgent, type Agent, type Row, type Session } from "./types"
import { useSideChat } from "./useSideChat"

export function Agents({
  session,
  selected,
  select,
}: {
  session: Session
  selected?: string
  select: (id?: string) => void
}) {
  const agents = session.agents || []
  const running = agents.filter(isRunningAgent)
  function button(name: string, status: string, id?: string) {
    return (
      <button key={id ?? "main"} aria-pressed={selected === id} onClick={() => select(id)}>
        <Bot size={17} />
        <span className="truncate" title={name}>
          {name}
        </span>
        <small>
          {status === "running" && <i className="dot online" />}
          {status}
        </small>
      </button>
    )
  }
  return (
    <aside className="agents" aria-label="Agents">
      <div className="file-label">
        <UsersRound size={17} /> Agents
      </div>
      {button("Main agent", session.turn || session.pending ? "running" : "idle")}
      {running.map((agent) => button(agent.name, agent.status, agent.id))}
      {agents
        .filter((agent) => !isRunningAgent(agent))
        .map((agent) => button(agent.name, agent.status, agent.id))}
    </aside>
  )
}

// Older sessions may only contain an agent's path. Keep those events readable
// even when there is no child thread to open or the thread has been deleted.
export function agentEvents(rows: Row[], id: string): Row[] {
  return rows.flatMap((row) => {
    if (row.message.kind === "activities") return agentEvents(row.message.rows, id)
    return (row.message.kind === "detail" || row.message.kind === "lazyAction") && row.message.agentIDs?.includes(id) ? [row] : []
  })
}

export function useAgent(target?: string, thread?: string) {
  return useSideChat("observe", target, thread)
}

export function AgentHeader({
  agent,
  child,
  back,
}: {
  agent: Agent
  child: ReturnType<typeof useAgent>
  back: () => void
}) {
  const { state, error, retry } = child
  const failure = error || state?.issue
  let status = failure
  if (!agent.hasThread) status = "Showing saved activity."
  else if (!failure && !state?.connected) status = "Opening agent conversation…"
  else if (!failure && state?.refreshFailed) status = "Couldn’t refresh the conversation. Retrying…"
  return (
    <>
      <div className="agent-heading">
        <button onClick={back}>← Main agent</button>
        <strong className="truncate">{agent.name}</strong>
        <small>Read only</small>
      </div>
      {status && (
        <div className="banner" role="status">
          {status}
          {failure && <button onClick={retry}>Retry</button>}
        </div>
      )}
    </>
  )
}
