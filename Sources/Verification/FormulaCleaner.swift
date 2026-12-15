import Foundation

enum FormulaFormat: String, CaseIterable, Identifiable {
    case latex, inline, display, plainText, mathML, png

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .inline: L("Inline", "行内")
        case .display: L("Display", "行间")
        case .plainText: L("Text", "纯文本")
        case .png: "PNG"
        case .latex, .mathML: title
        }
    }

    var title: String {
        switch self {
        case .latex: "LaTeX"
        case .inline: L("Inline ($)", "行内公式 ($)")
        case .display: L("Display ($$)", "行间公式 ($$)")
        case .plainText: L("Plain Text", "纯文本")
        case .mathML: "MathML"
        case .png: L("Transparent PNG", "透明背景 PNG")
        }
    }

    /// The output pane and the pasteboard share one representation. Only
    /// the raw LaTeX is editable and stored in history.
    func format(_ latex: String, preview: FormulaPreview? = nil) -> String? {
        switch self {
        case .plainText: preview?.plainText.isEmpty == false ? preview?.plainText : nil
        case .mathML: preview?.mathML.isEmpty == false ? preview?.mathML : nil
        case .png: nil
        case .latex: latex
        case .inline: "$\(latex)$"
        case .display: "$$\n\(latex)\n$$"
        }
    }
}

enum FormulaCleaner {
    // Keep escaped characters such as \$, \{, \% and \\ together. This is a
    // preflight check for OCR results, not a TeX parser or a security boundary.
    private static let tokens = try! NSRegularExpression(
        pattern: #"%[^\r\n]*|\\[a-zA-Z]+|\\\X|[$]{1,2}|[ \t]+|\X"#
    )
    private static let pairs = ["$": "$", "$$": "$$", #"\("#: #"\)"#, #"\["#: #"\]"#]
    private static let delimiters = Set(pairs.keys).union(pairs.values)
    private static let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))

    static func clean(_ raw: String) -> String {
        var latex = raw.trimmingCharacters(in: trim)
        latex = latex.replacingOccurrences(
            of: #"(?is)\A```(?:latex|tex|math)?[ \t]*\r?\n(.*?)\r?\n[ \t]*```\z"#,
            with: "$1", options: .regularExpression
        ).trimmingCharacters(in: trim)

        // Only unwrap an entire formula. Removing the ends of "$x$ and $y$"
        // would turn the intervening text into math.
        let markers = tokenize(latex).filter { delimiters.contains($0) }
        if markers.count == 2, let open = markers.first, let close = pairs[open],
           markers.last == close, latex.hasPrefix(open), latex.hasSuffix(close) {
            latex = String(latex.dropFirst(open.count).dropLast(close.count)).trimmingCharacters(in: trim)
        }
        return latex
    }

    /// GLM inserts spaces between math tokens, including the digits of a
    /// number. Only apply this to OCR output, never to the user's edits.
    static func compact(_ latex: String) -> String {
        let parts = tokenize(latex)
        guard parts.joined() == latex,
              !parts.contains(where: { $0.hasPrefix("%") || $0 == #"\verb"# || restricted.contains($0) })
        else { return latex }
        var result = ""
        var previous = ""
        var textDepth = 0
        var hasText = false
        var pendingSpace = false
        for token in parts {
            if textDepth > 0 {
                if token == "{" { textDepth += 1 }
                if token == "}" { textDepth -= 1 }
            } else if token.hasPrefix(" ") || token.hasPrefix("\t") {
                pendingSpace = true
                continue
            } else {
                if token == "{", textCommands.contains(previous) {
                    textDepth = 1
                    hasText = true
                }
                // A control word such as \partial must never run into the
                // following letter. Control symbols (\ , \, etc.) are atomic.
                if pendingSpace, previous.hasPrefix("\\"), previous.last?.isLetter == true,
                   token.first?.isLetter == true || token.first?.isNumber == true {
                    result.append(" ")
                }
            }
            pendingSpace = false
            result += token
            // Starred forms such as \operatorname* take the same text argument.
            if token != "*" || !textCommands.contains(previous) { previous = token }
        }
        return hasText ? result : simplifyMatrix(simplifyGroups(result))
    }

    /// Paddle often emits an extra group around a complete fraction or root.
    /// Only unwrap at the start of a term, never in place of a required argument.
    private static func simplifyGroups(_ latex: String) -> String {
        guard latex.contains(#"{\frac{"#) || latex.contains(#"{\sqrt{"#) else { return latex }
        let parts = tokenize(latex)
        var stack = [Int]()
        var mate = [Int: Int]()
        for (i, token) in parts.enumerated() {
            if token == "{" { stack.append(i) }
            if token == "}" {
                guard let start = stack.popLast() else { return latex }
                mate[start] = i
                mate[i] = start
            }
        }
        guard stack.isEmpty else { return latex }
        func startsTerm(_ i: Int) -> Bool {
            if i == 0 || ["=", "+", "-", "(", "["].contains(parts[i - 1]) { return true }
            // A completed script can precede a factor, as in \sum_{i}^{n}{\frac{a}{b}}.
            guard parts[i - 1] == "}", let start = mate[i - 1], start > 0 else { return false }
            return parts[start - 1] == "^" || parts[start - 1] == "_"
        }
        var output = parts
        for i in parts.indices where parts[i] == "{" && startsTerm(i) {
            guard let end = mate[i], i + 2 < end, parts[i + 2] == "{", let first = mate[i + 2],
                  end + 1 == parts.count || !["^", "_", "'"].contains(parts[end + 1])
            else { continue }
            switch parts[i + 1] {
            case #"\sqrt"# where first + 1 == end: break
            case #"\frac"# where first + 1 < end && parts[first + 1] == "{" && mate[first + 1] == end - 1: break
            default: continue
            }
            output[i] = ""
            output[end] = ""
        }
        return output.joined()
    }

    private static let textCommands: Set<String> = [
        #"\text"#, #"\textrm"#, #"\textbf"#, #"\textit"#, #"\texttt"#, #"\textsf"#,
        #"\textnormal"#, #"\textup"#, #"\textsc"#, #"\textmd"#, #"\textsl"#, #"\emph"#, #"\operatorname"#,
        #"\mbox"#, #"\hbox"#, #"\fbox"#, #"\tag"#, #"\label"#, #"\ref"#, #"\eqref"#
    ]

    /// Simple fenced arrays can use amsmath matrix or cases spacing.
    /// Keep column rules, custom alignment and nested arrays intact.
    private static func simplifyMatrix(_ latex: String) -> String {
        guard latex.contains(#"\begin{array}"#) else { return latex }
        let special = [
            #"\begin"#, #"\end"#, #"\hline"#, #"\cline"#, #"\hdashline"#, #"\multicolumn"#,
            #"\toprule"#, #"\midrule"#, #"\bottomrule"#, #"\noalign"#, #"\&"#
        ]
        let environments = [("(", ")", "pmatrix"), ("[", "]", "bmatrix"),
                            ("|", "|", "vmatrix"), (#"\{"#, ".", "cases")]
        for (left, right, name) in environments {
            guard let start = latex.range(of: "\\left\(left)\\begin{array}{"),
                  let end = latex.range(of: "\\end{array}\\right\(right)", range: start.upperBound..<latex.endIndex)
            else { continue }
            let array = latex[start.upperBound..<end.lowerBound]
            guard let split = array.firstIndex(of: "}") else { continue }
            let columns = array[..<split]
            let body = String(array[array.index(after: split)...])
            let rows = body.components(separatedBy: #"\\"#)
            let simple = name == "cases" ? columns == "ll" && rows.count >= 2 :
                (1...10).contains(columns.count) && columns.allSatisfy({ $0 == "c" })
            guard simple,
                  !special.contains(where: body.contains),
                  rows.allSatisfy({
                      !$0.isEmpty && $0.split(separator: "&", omittingEmptySubsequences: false).count == columns.count
                  })
            else { continue }
            return latex.replacingCharacters(
                in: start.lowerBound..<end.upperBound,
                with: "\\begin{\(name)}\(body)\\end{\(name)}"
            )
        }
        return latex
    }

    /// Some OCR models wrap ordinary labels and sentences in a one-column
    /// LaTeX array. Err on the side of keeping a possible formula.
    static func looksLikeProse(_ latex: String) -> Bool {
        guard latex.utf8.count >= 14 else { return false }
        let text = latex
            .replacingOccurrences(of: #"\\begin\s*\{array\}\s*\{\s*[lcr]\s*\}|\\end\s*\{array\}"#,
                                  with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\\\\|\\(?:text(?:rm|tt|bf|sf|it|normal)?|mathrm|mathtt|mbox|left|right|quad|qquad)\b|[{}]"#,
                                  with: " ", options: .regularExpression)

        // Any remaining commands, operators, digits, Greek letters, units with
        // slashes, matrix separators or function parentheses are ambiguous.
        guard text.range(of: #"[^A-Za-z\s:,.!\[\]]"#, options: .regularExpression) == nil else { return false }
        let words = text.split { !$0.isLetter }
        let descriptive = words.filter { $0.count >= 4 && $0.filter(\.isLowercase).count >= 3 }
        guard descriptive.count >= 2 else { return false }

        if text.range(of: #":\s*\[\s*[A-Za-z]{3,}\s*\]"#, options: .regularExpression) != nil {
            return words.count >= 3 && descriptive.contains { $0.count >= 8 }
        }
        guard !text.contains("["), !text.contains("]"), !text.contains(":") else { return false }
        // Short unpunctuated phrases can be variable labels, e.g. "mean
        // squared error of prediction".
        let end = text.trimmingCharacters(in: trim).last
        let minimumWords = end == "." || end == "!" ? 4 : 6
        return words.count >= minimumWords && text.filter(\.isLowercase).count >= 12
    }

    static func warning(for latex: String) -> String? {
        if latex.trimmingCharacters(in: trim).isEmpty {
            return L("No formula found. Try capturing a single equation.", "未识别出公式。请只框选一个公式。")
        }
        if latex.contains("```") || latex.contains("<|endoftext|>") {
            return L("The result contains extra markup. Check the formula before copying.",
                     "结果中有多余的标记。请核对公式后再复制。")
        }
        var depth = 0
        for token in tokenize(latex) {
            if restricted.contains(token) || token.hasPrefix("%") {
                return L("The result contains a comment or a command outside normal math. Review before copying.",
                         "结果中有注释或非数学命令。请核对后再复制。")
            }
            if delimiters.contains(token) {
                return L("Check the math delimiters or capture one formula at a time.",
                         "请检查公式定界符，或一次只框选一个公式。")
            }
            if token == "{" { depth += 1 }
            if token == "}" { depth -= 1 }
            if depth < 0 { break }
        }
        return depth == 0 ? nil : L("The braces don’t match. Check the formula before copying.",
                                     "花括号不成对。请核对公式后再复制。")
    }

    private static func tokenize(_ latex: String) -> [String] {
        let range = NSRange(latex.startIndex..., in: latex)
        return tokens.matches(in: latex, range: range).compactMap {
            guard let match = Range($0.range, in: latex) else { return nil }
            return String(latex[match])
        }
    }

    private static let restricted: Set<String> = [
        #"\input"#, #"\include"#, #"\includegraphics"#, #"\usepackage"#, #"\documentclass"#,
        #"\immediate"#, #"\write"#, #"\openout"#, #"\openin"#, #"\read"#, #"\special"#,
        #"\csname"#, #"\catcode"#, #"\def"#, #"\edef"#, #"\gdef"#, #"\xdef"#, #"\let"#,
        #"\newcommand"#, #"\renewcommand"#, #"\providecommand"#, #"\require"#, #"\directlua"#,
        #"\href"#, #"\url"#, #"\htmlClass"#, #"\htmlStyle"#, #"\htmlId"#, #"\htmlData"#
    ]
}
