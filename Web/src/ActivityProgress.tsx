import { Loader } from "lucide-react"
import { duration } from "./types"
import { Timer } from "./ui"

export function ActivityProgress({
  running,
  start,
  elapsed,
}: {
  running: boolean
  start?: number
  elapsed?: number
}) {
  if (running)
    return (
      <>
        <Loader size={15} className="spin" role="img" aria-label="In progress" />
        {start != null && (
          <span className="run-status">
            <Timer start={start} />
          </span>
        )}
      </>
    )
  return elapsed != null ? <span className="run-status">{duration(elapsed)}</span> : null
}
