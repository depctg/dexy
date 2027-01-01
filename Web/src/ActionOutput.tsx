import {
  type ReactNode,
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
} from "react"
import { Actions } from "./actions"
import { rowText, type Row } from "./types"

// Output belongs to the mounted transcript, not to the cross-chat preview
// cache. Commands and tools need only their summary until opened or searched.
export function useActionOutput(rows: Row[], query: string, restoring: boolean) {
  const { call } = useContext(Actions)
  const [values, setValues] = useState(new Map<string, string | null>())
  const [batchSize, setBatchSize] = useState(100)
  const requested = useRef(new Set<string>())
  const busy = useRef(false)
  const [revision, schedule] = useState(0)
  const load = useCallback((key: string) => {
    if (requested.current.has(key)) return
    requested.current.add(key)
    schedule((n) => n + 1)
  }, [])

  const { hits, missing, failed } = useMemo(() => {
    const missing: string[] = []
    let failed = false
    const output = (key: string) => {
      const value = values.get(key)
      if (value === undefined && missing.length < batchSize) missing.push(key)
      if (value === null) failed = true
      return value ?? ""
    }
    const search = { output }
    const text = query.toLowerCase()
    const hits = text
      ? rows.flatMap((r, i) => (rowText(r, search).toLowerCase().includes(text) ? [i] : []))
      : []
    return { hits, missing, failed }
  }, [rows, query, values, batchSize])

  // Keep the queue locked until React has committed the response. A nested
  // disclosure can mount between the network reply and that commit.
  useEffect(() => {
    busy.current = false
  }, [values, batchSize])

  // Search can reveal an entire folded turn at once. Coalesce its requests
  // with expanded rows, with only one batch on the wire at a time.
  useEffect(() => {
    if (busy.current || restoring) return
    const keys = [...new Set([...requested.current, ...missing])]
      .filter((key) => values.get(key) == null)
      .slice(0, batchSize)
    if (!keys.length) return
    busy.current = true
    call("output", { keys })
      .catch(() => null)
      .then((result) => {
        if (result?.split && keys.length > 1) {
          setBatchSize(Math.floor(keys.length / 2))
          return
        }
        keys.forEach((key) => requested.current.delete(key))
        setValues((old) => {
          const next = new Map(old)
          for (const key of keys) next.set(key, result?.split ? null : (result?.outputs[key] ?? null))
          return next
        })
      })
  }, [missing, revision, call, restoring, batchSize, values])
  return { hits, searching: !!missing.length, failed, values, load, restoring }
}

export const Outputs = createContext<ReturnType<typeof useActionOutput>>(null!)

export function ActionOutput({ id, children }: { id: string; children?: (text: string) => ReactNode }) {
  const { values, load, searching, restoring } = useContext(Outputs)
  const value = values.get(id)
  useEffect(() => {
    if (!restoring && !searching && value === undefined) load(id)
  }, [id, value, load, searching, restoring])
  if (value === undefined) return <small data-output-pending>Loading output…</small>
  if (value === null)
    return (
      <button data-output-pending onClick={() => load(id)}>
        Retry loading output
      </button>
    )
  if (!value) return null
  return children ? children(value) : <pre>{value}</pre>
}
