import type { ReactNode } from "react"
import { LoaderCircle } from "lucide-react"
import { duration } from "./types"
import { Timer } from "./ui"

export function WorkingIcon({ label, size = 15 }: { label?: string; size?: number }) {
  return <LoaderCircle size={size} className="spin" role={label ? "img" : undefined} aria-label={label} />
}

export function Working({ children }: { children: ReactNode }) {
  return (
    <>
      <WorkingIcon label="In progress" />
      <span className="working-label">{children}</span>
    </>
  )
}

export function ActionStatus({ status }: { status?: string }) {
  if (!status) return null
  return <small className="run-status">{status === "running" ? <Working>{status}</Working> : status}</small>
}

export function ActivityTime({
  running,
  start,
  elapsed,
}: {
  running: boolean
  start?: number
  elapsed?: number
}) {
  if (running && start != null)
    return (
      <span className="run-status">
        <Timer start={start} minimum={elapsed} />
      </span>
    )
  return elapsed != null ? <span className="run-status">{duration(elapsed)}</span> : null
}
