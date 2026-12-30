import type { Plugin } from "unified"
import type { Link } from "mdast"
import type { State, Tokenizer } from "micromark-util-types"
import { folder } from "./types"

declare module "micromark-util-types" {
  interface TokenTypeMap {
    visualize: "visualize"
  }
}

const prefix = "\uE200visualize\uE202"

// Keep JSON opaque to Markdown escapes, emphasis and automatic URL detection.
// A partial marker falls back to ordinary text until the next stream update.
const tokenize: Tokenizer = (effects, ok, nok) => {
  let index = 0
  const read: State = (code) => {
    if (code === null || code < 0) return nok(code)
    if (index < prefix.length) {
      if (code !== prefix.charCodeAt(index++)) return nok(code)
    } else if (code === 0xe200) return nok(code)
    effects.consume(code)
    if (code !== 0xe201) return read
    effects.exit("visualize")
    return ok
  }
  return (code) => {
    effects.enter("visualize")
    return read(code)
  }
}

function preview(marker: string): Link | undefined {
  try {
    const path = JSON.parse(marker.slice(prefix.length, -1))?.path
    if (
      typeof path !== "string" ||
      path !== path.trim() ||
      /^(?:[a-z][\w+.-]*:|\/\/)|[\\\x00-\x1f\x7f]/i.test(path) ||
      !/\.[a-z0-9]{1,12}$/i.test(path)
    )
      return
    return {
      type: "link",
      url: path.split("/").map(encodeURIComponent).join("/"),
      children: [{ type: "text", value: "Preview " + folder(path) }],
    }
  } catch {
    return
  }
}

export const remarkVisualizations: Plugin = function () {
  const data = this.data()
  ;(data.micromarkExtensions ??= []).push({ text: { 0xe200: { tokenize } } })
  ;(data.fromMarkdownExtensions ??= []).push({
    enter: {
      visualize(token) {
        const value = this.sliceSerialize(token)
        const nested = this.stack.some((node) => node.type === "link" || node.type === "linkReference")
        this.enter((nested ? undefined : preview(value)) ?? { type: "inlineCode", value }, token)
      },
    },
    exit: {
      visualize(token) {
        this.exit(token)
      },
    },
  })
}
