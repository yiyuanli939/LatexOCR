import Foundation

enum FormulaFormat: String, CaseIterable, Identifiable {
    case latex, inline, display

    var id: String { rawValue }

    var title: String {
        switch self {
        case .latex: "LaTeX"
        case .inline: "Inline ($)"
        case .display: "Display ($$)"
        }
    }

    func format(_ latex: String) -> String {
        switch self {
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
        return hasText ? result : simplifyMatrix(result)
    }

    private static let textCommands: Set<String> = [
        #"\text"#, #"\textrm"#, #"\textbf"#, #"\textit"#, #"\texttt"#, #"\textsf"#,
        #"\textnormal"#, #"\textup"#, #"\textsc"#, #"\textmd"#, #"\textsl"#, #"\emph"#, #"\operatorname"#,
        #"\mbox"#, #"\hbox"#, #"\fbox"#, #"\tag"#, #"\label"#, #"\ref"#, #"\eqref"#
    ]

    /// A simple centered array with matching fences can use an amsmath
    /// matrix. Keep column rules, custom alignment and nested arrays intact.
    private static func simplifyMatrix(_ latex: String) -> String {
        guard latex.contains(#"\begin{array}"#) else { return latex }
        let special = [
            #"\begin"#, #"\end"#, #"\hline"#, #"\cline"#, #"\hdashline"#, #"\multicolumn"#,
            #"\toprule"#, #"\midrule"#, #"\bottomrule"#, #"\noalign"#, #"\&"#
        ]
        for (left, right, name) in [("(", ")", "pmatrix"), ("[", "]", "bmatrix"), ("|", "|", "vmatrix")] {
            guard let start = latex.range(of: "\\left\(left)\\begin{array}{"),
                  let end = latex.range(of: "\\end{array}\\right\(right)", range: start.upperBound..<latex.endIndex)
            else { continue }
            let array = latex[start.upperBound..<end.lowerBound]
            guard let split = array.firstIndex(of: "}") else { continue }
            let columns = array[..<split]
            let body = String(array[array.index(after: split)...])
            guard (1...10).contains(columns.count), columns.allSatisfy({ $0 == "c" }),
                  !special.contains(where: body.contains),
                  body.components(separatedBy: #"\\"#).allSatisfy({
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

    static func warning(for latex: String) -> String? {
        if latex.trimmingCharacters(in: trim).isEmpty {
            return "No formula found. Try capturing a single equation."
        }
        if latex.contains("```") || latex.contains("<|endoftext|>") {
            return "The result contains extra markup. Check the formula before copying."
        }
        var depth = 0
        for token in tokenize(latex) {
            if restricted.contains(token) || token.hasPrefix("%") {
                return "The result contains a comment or a command outside normal math. Review before copying."
            }
            if delimiters.contains(token) {
                return "Check the math delimiters or capture one formula at a time."
            }
            if token == "{" { depth += 1 }
            if token == "}" { depth -= 1 }
            if depth < 0 { break }
        }
        return depth == 0 ? nil : "The braces don’t match. Check the formula before copying."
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
