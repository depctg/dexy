import { useId, useState } from "react"
import { MessageCircleQuestion } from "lucide-react"
import type { Message } from "./types"

type Questions = Extract<Message, { kind: "input" }>["questions"]
type Draft = { option?: string; text?: string }

export function QuestionForm({
  questions,
  followUp,
  respond,
}: {
  followUp: boolean
  questions: Questions
  respond: (data: { answers: Record<string, string> }) => void
}) {
  const group = useId()
  const [drafts, setDrafts] = useState(new Map<string, Draft>())
  const answers = Object.fromEntries(
    questions.map(({ id }) => {
      const draft = drafts.get(id)
      return [id, draft?.option ?? draft?.text ?? ""]
    }),
  )
  const ready = questions.every(({ id }) => answers[id].trim())
  return (
    <form
      className="questions"
      onSubmit={(event) => {
        event.preventDefault()
        if (ready) respond({ answers })
      }}
    >
      {questions.map((q, i) => {
        const name = group + "-" + i
        const draft = drafts.get(q.id)
        const custom = draft?.text !== undefined && draft.option === undefined
        const update = (value: Draft) => setDrafts(new Map(drafts).set(q.id, value))
        const write = (text = draft?.text ?? "") => update({ text })
        return (
          <fieldset key={q.id}>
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
            {q.options.map((option) => (
              <label className="option" key={option.label}>
                <input
                  type="radio"
                  name={name}
                  checked={draft?.option === option.label}
                  onChange={() => update({ ...draft, option: option.label })}
                />
                <span>
                  {option.label}
                  {option.detail && <small>{option.detail}</small>}
                </span>
              </label>
            ))}
            {q.other && q.options.length > 0 && (
              <label className="option">
                <input type="radio" name={name} checked={custom} onChange={() => write()} />
                Other
              </label>
            )}
            {(q.other || !q.options.length) && (
              <input
                type={q.secret ? "password" : "text"}
                autoComplete="off"
                placeholder="Your answer"
                aria-label={"Your answer to " + q.question}
                value={custom ? draft.text : ""}
                onClick={() => write()}
                onChange={(event) => write(event.target.value)}
              />
            )}
          </fieldset>
        )
      })}
      <div className="buttons">
        {followUp && <small>Sends a chat reply</small>}
        <button className="solid" disabled={!ready}>
          Submit
        </button>
      </div>
    </form>
  )
}
