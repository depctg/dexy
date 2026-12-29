import { Minimize2 } from "lucide-react"
import { ActivityTime, Working } from "./ActivityProgress"

export function Compression({
  status,
  start,
  duration,
}: {
  status?: string
  start?: number
  duration?: number
}) {
  const running = status === "running"
  const label =
    status === "completed" ? "Compressed context" : "Context compression" + (status ? " " + status : "")
  return (
    <div className="activity-event">
      <Minimize2 size={16} aria-hidden="true" />
      {running ? <Working>Compressing context</Working> : label}
      <ActivityTime running={running} start={start} elapsed={duration} />
    </div>
  )
}
