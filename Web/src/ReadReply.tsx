import { useContext, useEffect, useState } from "react"
import { Square, Volume2 } from "lucide-react"
import { Actions } from "./actions"
import { Icon } from "./ui"

const speech = window.speechSynthesis
const supported =
  typeof window.SpeechSynthesisUtterance === "function" &&
  typeof speech?.speak === "function" &&
  typeof speech.cancel === "function"

// Speech synthesis shares one queue across all replies in this window.
let current: { part: SpeechSynthesisUtterance; stop: () => void } | undefined

function utterance(text: string) {
  const part = new SpeechSynthesisUtterance(text)
  const language = /\p{Script=Han}/u.test(text) ? "zh" : /[a-z]/i.test(text) ? "en" : navigator.language
  const local = speech.getVoices?.().filter((v) => v.localService && v.lang.split(/[-_]/)[0] === language)
  const voice = local?.find((v) => v.default || v.lang === navigator.language) ?? local?.[0]
  if (voice) part.voice = voice
  part.lang = voice?.lang ?? language
  return part
}

export function ReadReply({ text }: { text: () => string }) {
  const { error } = useContext(Actions)
  const [stop, setStop] = useState<() => void>()
  useEffect(() => stop, [stop])

  function read() {
    current?.stop()
    // Keep individual utterances short. Submit only the next part on completion.
    const parts = text()
      .trim()
      .match(/.{1,180}(?:[。！？.!?；;，,\s]|$)|.{1,180}/gu)
    if (!parts) return error("There is no reply text to read.")
    let index = 0
    function finish() {
      current = undefined
      setStop(undefined)
    }
    function failed() {
      finish()
      error("Couldn’t read aloud. Check the available voices on your device.")
    }
    function next() {
      const chunk = parts?.[index++]
      if (!chunk) return finish()
      try {
        const part = utterance(chunk)
        current = { part, stop: cancel }
        part.onend = () => current?.part === part && next()
        part.onerror = () => current?.part === part && failed()
        speech.speak(part)
      } catch {
        failed()
      }
    }
    function cancel() {
      if (current?.stop !== cancel) return
      finish()
      speech.cancel()
    }
    setStop(() => cancel)
    next()
  }
  return (
    <Icon
      icon={stop ? Square : Volume2}
      label={!supported ? "Read aloud unavailable in this browser" : stop ? "Stop reading" : "Read aloud"}
      disabled={!supported}
      action={stop ?? read}
    />
  )
}
