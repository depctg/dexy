import Foundation
import Textual

struct PreparedMarkdown: MarkupParser {
    private static let formulaPattern = try! NSRegularExpression(pattern: [
        #"(?<![\\$])\$\$(?!\$)((?:(?!~~~)[^\x60])+?)(?<!\\)\$\$(?!\$)"#,
        #"(?<![\\$])\$(?![\s$])((?:\\\$|[^$\x60\r\n])+?)(?<![\\\s])\$(?![\d$])"#,
        #"(?<![\\$])\\\[((?:(?!~~~)[^\x60])+?)(?<!\\)\\\]"#,
        #"(?<![\\$])\\\(([^\x60\r\n]+?)(?<!\\)\\\)"#
    ].joined(separator: "|"))

    let content: MarkdownBody

    func attributedString(for input: String) throws -> AttributedString {
        guard let source = content.mathSource else { return content.text }
        let matches = Self.formulaPattern.matches(in: source, range: NSRange(source.startIndex..., in: source))
        guard !matches.isEmpty else { return content.text }
        let reserved = Set(source.unicodeScalars.map(\.value))
        var markerValue: UInt32 = 0xF0000
        var formulas: [Character: Formula] = [:]
        var masked = ""
        var remaining = source.startIndex

        // Keep TeX punctuation out of Markdown parsing until the document structure is known.
        for match in matches {
            guard let fullRange = Range(match.range, in: source),
                  let group = (1...4).first(where: { match.range(at: $0).location != NSNotFound }),
                  let bodyRange = Range(match.range(at: group), in: source) else { continue }
            while reserved.contains(markerValue) { markerValue += 1 }
            guard markerValue <= 0xFFFFD, let scalar = Unicode.Scalar(markerValue) else { return content.text }
            let marker = Character(scalar)
            markerValue += 1
            formulas[marker] = Formula(source: source[fullRange], expression: source[bodyRange], isDisplay: group == 1 || group == 3)
            masked += source[remaining..<fullRange.lowerBound]
            masked.append(marker)
            remaining = fullRange.upperBound
        }
        masked += source[remaining...]

        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        guard let markup = try? AttributedString(markdown: masked, options: options) else { return content.text }
        let safeMarkup = markup.transformingAttributes(\.imageURL) { $0.value = nil }
        let allowedLinks = Set(content.text.runs.compactMap(\.link))
        let sanitized = safeMarkup.transformingAttributes(\.link) { attribute in
            if let url = attribute.value, !allowedLinks.contains(url) { attribute.value = nil }
        }
        guard Set(sanitized.runs.compactMap(\.link)) == allowedLinks else { return content.text }

        let parser = AttributedStringMarkdownParser.inlineMarkdown(syntaxExtensions: [.math])
        var output = AttributedString()
        for run in sanitized.runs {
            let characters = sanitized[run.range].characters
            var start = characters.startIndex
            for index in characters.indices {
                guard let formula = formulas[characters[index]] else { continue }
                output += AttributedString(String(characters[start..<index]), attributes: run.attributes)
                if !run.preservesLiteralText, let attachment = formula.attachment(using: parser) {
                    output += AttributedString("\u{FFFC}", attributes: run.attributes.attachment(attachment))
                } else {
                    output += AttributedString(String(formula.source), attributes: run.attributes)
                }
                start = characters.index(after: index)
            }
            output += AttributedString(String(characters[start...]), attributes: run.attributes)
        }
        return output
    }

    private struct Formula {
        let source: Substring
        let expression: Substring
        let isDisplay: Bool

        @MainActor
        func attachment(using parser: AttributedStringMarkdownParser) -> AnyAttachment? {
            let delimiter = isDisplay ? "$$" : "$"
            var escaped = delimiter
            for scalar in expression.unicodeScalars {
                switch scalar.value {
                case 33...47, 58...64, 91...96, 123...126: escaped.append("\\")
                default: break
                }
                escaped.unicodeScalars.append(scalar)
            }
            escaped += delimiter
            return (try? parser.attributedString(for: escaped))?.runs.first?.attachment
        }
    }
}

private extension AttributedString.Runs.Run {
    var preservesLiteralText: Bool {
        if let intent = self.inlinePresentationIntent, !intent.intersection([.code, .inlineHTML, .blockHTML]).isEmpty {
            return true
        }
        if case .codeBlock = self.presentationIntent?.components.first?.kind { return true }
        return false
    }
}
