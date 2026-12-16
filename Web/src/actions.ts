import { createContext } from "react"
import type { Call, FileRef } from "./types"

export const Actions = createContext<{
  call: Call
  copy: (text: string) => Promise<boolean>
  share: (text: string, title?: string) => Promise<void>
  preview: (file: FileRef) => void
  locked: boolean
  error: (message: string) => void
}>(null!)
