import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from "react"
import { Actions } from "./actions"
import { messageText, type Row } from "./types"

// Output belongs to the mounted transcript, not to the cross-chat preview
// cache. Closed Run rows need only their summary until opened or searched.
export function useCommandOutput(rows: Row[], query: string, restoring: boolean) {
  const { call } = useContext(Actions)
  const [values, setValues] = useState(new Map<string, string | null>())
  const [batchSize, setBatchSize] = useState(100)
  const pending = useRef(new Set<string>())
  const load = useCallback(
    async (keys: string[]) => {
      const batch = keys.filter((key) => !pending.current.has(key))
      if (!batch.length || restoring) return
      batch.forEach((key) => pending.current.add(key))
      const result = await call("output", { keys: batch }).catch(() => null)
      batch.forEach((key) => pending.current.delete(key))
      if (result?.split && batch.length > 1) {
        // Let the current search retry the remaining keys in smaller batches.
        setBatchSize(Math.floor(batch.length / 2))
        return
      }
      setValues((old) => {
        const next = new Map(old)
        for (const key of batch) next.set(key, result?.split ? null : result?.outputs[key] ?? null)
        return next
      })
    },
    [call, restoring],
  )

  const { hits, missing, failed } = useMemo(() => {
    const missing: string[] = []
    let failed = false
    const output = (key: string) => {
      const value = values.get(key)
      if (value === undefined && missing.length < batchSize) missing.push(key)
      if (value === null) failed = true
      return value ?? ""
    }
    const text = query.toLowerCase()
    const hits = text
      ? rows.flatMap((r, i) => (messageText(r.message, output).toLowerCase().includes(text) ? [i] : []))
      : []
    return { hits, missing, failed }
  }, [rows, query, values, batchSize])

  // Search fetches batches once, regardless of subsequent keystrokes.
  useEffect(() => {
    if (missing.length) void load(missing)
  }, [missing, load])
  return { hits, searching: !!missing.length, failed, values, load }
}

export const Outputs = createContext<ReturnType<typeof useCommandOutput>>(null!)

export function CommandOutput({ id }: { id: string }) {
  const { values, load } = useContext(Outputs)
  const value = values.get(id)
  useEffect(() => {
    if (value === undefined) void load([id])
  }, [id, value, load])
  if (value === undefined) return <small>Loading output…</small>
  if (value === null) return <button onClick={() => load([id])}>Retry loading output</button>
  return value ? <pre>{value}</pre> : null
}
