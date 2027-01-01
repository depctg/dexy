import { useRef, useState } from "react"
import { ArrowRight, Check, MessageCircleQuestion } from "lucide-react"
import type { Message } from "./types"

type Prompt = Extract<Message, { kind: "input" }>
type Draft = { option?: string; text?: string }

export function QuestionForm({
  prompt: { questions, answers, resolution },
  followUp,
  respond,
}: {
  followUp: boolean
  prompt: Prompt
  respond: (data: { answers: Record<string, string> }) => void
}) {
  const form = useRef<HTMLFormElement>(null)
  const [drafts, setDrafts] = useState(new Map<string, Draft>())
  const replies = Object.fromEntries(
    questions.map(({ id }) => {
      const draft = drafts.get(id)
      return [id, draft?.option ?? draft?.text ?? ""]
    }),
  )
  const submit = (values = replies) => {
    const missing = questions.findIndex(({ id }) => !values[id].trim())
    if (missing < 0) respond({ answers: values })
    else form.current?.querySelectorAll("fieldset")[missing]?.focus()
  }
  const custom = questions.some(({ id, options }) => !options.length || drafts.get(id)?.text !== undefined)
  return (
    <form
      className="questions"
      ref={form}
      onSubmit={(event) => {
        event.preventDefault()
        submit()
      }}
    >
      {questions.map((q, i) => {
        const draft = drafts.get(q.id)
        const update = (value: Draft) => setDrafts(new Map(drafts).set(q.id, value))
        const answer = answers && (q.secret ? "••••••" : answers[q.id])
        return (
          <fieldset key={q.id} tabIndex={-1}>
            <legend>
              <span>
                <MessageCircleQuestion size={17} />
                {q.header || "Question"}
                {questions.length > 1 && (
                  <small>
                    {i + 1} of {questions.length}
                  </small>
                )}
              </span>
              <strong>{q.question}</strong>
            </legend>
            {resolution ? (
              answer && <div className="plain">{answer}</div>
            ) : (
              <>
                {q.options.map(({ label, detail }) => {
                  const selected = questions.length > 1 && draft?.option === label
                  return (
                    <button
                      type="button"
                      className="option"
                      key={label}
                      aria-pressed={questions.length > 1 ? selected : undefined}
                      onClick={() => {
                        update({ option: label })
                        submit({ ...replies, [q.id]: label })
                      }}
                    >
                      <span>
                        {label}
                        {detail && <small>{detail}</small>}
                      </span>
                      {selected ? <Check size={17} /> : <ArrowRight size={17} />}
                    </button>
                  )
                })}
                {(q.other || !q.options.length) && (
                  <input
                    type={q.secret ? "password" : "text"}
                    autoComplete="off"
                    placeholder="Your answer"
                    aria-label={"Your answer to " + q.question}
                    value={draft?.text ?? ""}
                    onChange={(event) => update({ text: event.target.value })}
                  />
                )}
              </>
            )}
          </fieldset>
        )
      })}
      {!resolution && (
        <div className="buttons">
          {followUp && <small>Sends a chat reply</small>}
          {custom && (
            <button className="solid" disabled={!questions.every(({ id }) => replies[id].trim())}>
              Submit
            </button>
          )}
        </div>
      )}
    </form>
  )
}
