import { useCallback, useEffect, useRef, useState } from "react"
import { transcriptOptions, type Call, type Row, type Session } from "./types"
import { Connection } from "./connection"

type SideChat = { thread: string; state?: Session; rows: Row[]; error?: string }

// Side conversations have their own socket. They never replace the main
// chat's selection, draft, pending interactions or reconnect target.
export function useSideChat(mode: "observe" | "btw", target?: string, thread?: string, forkSource?: string) {
  const [data, setData] = useState<SideChat>()
  const [attempt, setAttempt] = useState(0)
  const connection = useRef<Connection | null>(null)
  useEffect(() => {
    if (!target || !thread) {
      setData(undefined)
      return
    }
    setData({ thread, rows: [] })
    function failed(reason?: string) {
      const error =
        mode === "observe"
          ? "Couldn’t open the agent conversation."
          : reason || "This temporary chat disconnected. Return to the original chat to start another."
      if (connection.current === client)
        setData((current) => (current && !current.error ? { ...current, error } : current))
    }
    const client = new Connection(
      (packet) => {
        if (connection.current !== client || packet.event !== "state") return
        if (mode === "btw" && packet.state.id === thread) return
        setData((current) => {
          const rows = packet.reset || !current ? [] : current.rows.slice()
          rows.splice(packet.at, packet.remove, ...packet.rows)
          return { thread, state: packet.state, rows }
        })
      },
      async () => {
        try {
          await client.call("select", { target })
          if (connection.current !== client) return
          if (mode === "observe")
            await client.call("observe", { thread, view: 0, ...transcriptOptions() })
          else
            await client.call("fork", {
              thread,
              forkSource,
              temporary: true,
              ...transcriptOptions(),
              fold: localStorage.fold === "true",
            })
        } catch (e) {
          failed((e as Error).message)
        }
      },
      failed,
    )
    connection.current = client
    return () => {
      connection.current = null
      client.ws.close()
    }
  }, [mode, target, thread, forkSource, attempt])
  const current = data?.thread === thread ? data : undefined
  const destination = mode === "observe" ? thread : current?.state?.id
  const call = useCallback<Call>(
    (op, fields) => {
      if (!connection.current || !destination) return Promise.reject(new Error("Disconnected"))
      if (mode === "observe" && op !== "earlier" && op !== "preview" && op !== "output" && op !== "actions")
        return Promise.reject(new Error("This conversation is read-only."))
      return connection.current.call(op, { ...fields, thread: destination })
    },
    [mode, destination],
  )
  return { ...current, call, retry: () => setAttempt((n) => n + 1) }
}
