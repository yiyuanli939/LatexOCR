import CoreGraphics
import XCTest
@testable import LatexOCR

final class VerificationTests: XCTestCase {
    func testFormulaFencesAndDelimiters() {
        let expression = #"\frac{a_1}{b^2}+\text{two words}"#
        for wrapped in [
            "$\(expression)$", "$$\n\(expression)\n$$", "\\(\(expression)\\)",
            "\u{FEFF} ```LaTeX\r\n\\[ \(expression) \\]\r\n``` "
        ] {
            XCTAssertEqual(FormulaCleaner.clean(wrapped), expression)
        }
    }

    func testEscapesAndMathematicalText() {
        let expression = #"\left\{ x<|y| : \; \text{cost is \$4 at 50\%} \right\}"#
        XCTAssertEqual(FormulaCleaner.clean("$\(expression)$"), expression)
        XCTAssertNil(FormulaCleaner.warning(for: expression))
        let matrix = #"\begin{pmatrix}a&b\\[3pt]c&d\end{pmatrix}"#
        XCTAssertEqual(FormulaCleaner.clean(matrix), matrix)
        XCTAssertNil(FormulaCleaner.warning(for: matrix))
    }

    func testCompactMathSpacing() {
        let input = #"\int_ {0} ^ {1} x ^ {2} d x = \frac {1}{6 0}"#
        let expected = #"\int_{0}^{1}x^{2}dx=\frac{1}{60}"#
        XCTAssertEqual(FormulaCleaner.compact(input), expected)
        XCTAssertEqual(FormulaCleaner.compact(expected), expected)
        XCTAssertEqual(FormulaCleaner.compact(#"\partial u + \sin x \, d x"#), #"\partial u+\sin x\,dx"#)
        XCTAssertEqual(FormulaCleaner.compact(#"x \ y \quad z + 4 \%"#), #"x\ y\quad z+4\%"#)
    }

    func testRemoveOnlyRedundantFractionAndRootGroups() {
        let input = #"p={\frac{1}{2+{\frac{3}{4+{\sqrt{5}}}}}}"#
        XCTAssertEqual(FormulaCleaner.compact(input), #"p=\frac{1}{2+\frac{3}{4+\sqrt{5}}}"#)
        XCTAssertEqual(FormulaCleaner.compact(#"\sum_{i}^{n}{\frac{a}{b}}"#), #"\sum_{i}^{n}\frac{a}{b}"#)
        for source in [
            #"x^{\frac{1}{2}}"#, #"\frac{\sqrt{a}}{\frac{x}{y}}"#, #"\hat{\sqrt{x}}"#,
            #"{\frac{1}{2}+3}"#, #"{\sqrt{x}}^2"#, #"y={\frac{a}{b}"#, #"\text{a={\sqrt{y}}}"#
        ] {
            XCTAssertEqual(FormulaCleaner.compact(source), source)
        }
    }

    func testPreserveTextAndComments() {
        let input = #"\text { a {nested group} and \{b\} } + \operatorname* {arg min} _ {i}"#
        let expected = #"\text{ a {nested group} and \{b\} }+\operatorname*{arg min}_{i}"#
        XCTAssertEqual(FormulaCleaner.compact(input), expected)
        let commented = "x % leave this here\n + y"
        XCTAssertEqual(FormulaCleaner.compact(commented), commented)
        let verbatim = #"\verb|a  b|"#
        XCTAssertEqual(FormulaCleaner.compact(verbatim), verbatim)
    }

    func testSimpleMatrixNormalization() {
        let input = #"B = \left( \begin{array}{c c} a & - 2 \\ 3 & 4 \end{array} \right)"#
        XCTAssertEqual(FormulaCleaner.compact(input), #"B=\begin{pmatrix}a&-2\\3&4\end{pmatrix}"#)
        let cases = #"f=\left\{\begin{array}{ll}2-t&t<1\\t^2&t\geq 1\end{array}\right."#
        XCTAssertEqual(FormulaCleaner.compact(cases), #"f=\begin{cases}2-t&t<1\\t^2&t\geq 1\end{cases}"#)
        for array in [
            #"\left\{\begin{array}{ll}a&b\end{array}\right."#,
            #"\left\{\begin{array}{lr}a&b\\c&d\end{array}\right."#,
            #"\left[\begin{array}{c|c}a&b\end{array}\right]"#,
            #"\left(\begin{array}{ll}a&b\end{array}\right)"#,
            #"\left(\begin{array}{cc}a&b\\c\end{array}\right)"#,
            #"\left(\begin{array}{c}a\\\hline b\end{array}\right)"#,
            #"\left(\begin{array}{c}x\end{array}\right]"#
        ] {
            XCTAssertEqual(FormulaCleaner.compact(array), array)
        }
    }

    func testMultipleExpressionsAreNotMerged() {
        for input in [#"$a$ and $b$"#, #"\[a\]\[b\]"#] {
            XCTAssertEqual(FormulaCleaner.clean(input), input)
            XCTAssertNotNil(FormulaCleaner.warning(for: input))
        }
    }

    func testFlagMalformedOrRestrictedContent() {
        for input in [" ", "}{", #"\frac{x}{y"#, "x$", #"\input{file}"#, #"\write18{...}"#, "x%y"] {
            XCTAssertNotNil(FormulaCleaner.warning(for: input), input)
        }
        XCTAssertNil(FormulaCleaner.warning(for: #"\infty + \int_0^1 t\,dt"#))
    }

    func testProseInFormulaOutput() {
        for output in [
            #"\begin{array}{l}OCRTests:[test]\\:[LatexOCRTests]\\\end{array}"#,
            #"OCRTests: [test] : [LatexOCRTests]"#,
            #"\begin{array}{c}\text{BuildTarget}: \left[\text{debug}\right]\\\text{Destination}\end{array}"#,
            #"\text{Select an image to continue.}"#,
            #"\text{Please open the file before trying again}"#,
            "This is ordinary prose."
        ] {
            XCTAssertTrue(FormulaCleaner.looksLikeProse(output), output)
        }
    }

    func testProseCheckPreservesMathAndScientificNotation() {
        for output in [
            "x", "ABCDEF", "ATP ADP NADH FADH", "Hydroxychloroquine",
            #"\mathrm{NaCl}"#, #"\text{Blood pressure}"#, #"\mathrm{HbA1c} < 7\%"#,
            #"\text{standard error of the mean}"#, #"\text{left ventricular ejection fraction}"#,
            #"Na:[Cl]"#, #"\text{Ratio}:[\mathrm{ATP}]:[\mathrm{ADP}]"#,
            #"\begin{array}{l}ABCD\\EFGH\\IJKL\end{array}"#,
            #"\begin{array}{cc}\text{Observed count}&\text{Expected count}\end{array}"#,
            #"f:[a,b]\to\mathbb R"#, #"\operatorname{Var}(\text{Number of events observed})"#,
            #"\text{Conservation of angular momentum}: L=I\omega"#,
            #"\frac{\text{probability of the event}}{\text{total sample size}}"#,
            #"\int_a^b f(t)\,dt"#, "ΔE = mc²"
        ] {
            XCTAssertFalse(FormulaCleaner.looksLikeProse(output), output)
        }
    }

    func testFormatsRoundTrip() {
        let latex = #"\sqrt{x}"#
        XCTAssertEqual(FormulaFormat.latex.format(latex), latex)
        XCTAssertEqual(FormulaFormat.inline.format(latex), "$\\sqrt{x}$")
        XCTAssertEqual(FormulaFormat.display.format(latex), "$$\n\\sqrt{x}\n$$")
        for format in [FormulaFormat.latex, .inline, .display] {
            XCTAssertEqual(FormulaCleaner.clean(format.format(latex) ?? ""), latex)
        }
    }

    @MainActor
    func testPlainTextFromRenderedMath() async throws {
        let renderer = FormulaRenderer()
        for (source, expected) in [
            (#"E=mc^2"#, "E = mc²"),
            (#"\alpha_1+\beta^2\leq\sqrt{x+1}"#, "α₁ + β² ≤ √(x + 1)"),
            (#"\frac{x+1}{y-2}=\frac{1}{\frac{2}{3}}"#, "(x + 1)/(y − 2) = 1/(2/3)"),
            (#"\frac12x+\left(\frac{a}{b}\right)^2"#, "(1/2)x + (a/b)²"),
            (#"\int_0^1 x^2\,dx=\frac13"#, "∫₀¹ x² dx = 1/3"),
            (#"\frac{d^2 y}{dx^2}=\sin x"#, "d²y/dx² = sin x"),
            (#"\sum_{i=1}^n x_i"#, "∑ᵢ₌₁ⁿ xᵢ"),
            (#"e^{-x^2}+\sqrt[3]{x+1}"#, "e^(−x²) + ∛(x + 1)"),
            (#"\begin{bmatrix}a&b\\c&d\end{bmatrix}"#, "[a, b; c, d]"),
            (#"\begin{aligned}a&=b+c\\&=d\end{aligned}"#, "a = b + c\n= d"),
            (#"\text{价格 \$12 at 50\%}"#, "价格 $12 at 50%")
        ] {
            let preview = try await renderer.render(source)
            XCTAssertEqual(preview.plainText, expected, source)
        }
    }

    @MainActor
    func testUnsupportedPlainTextDoesNotDamageOtherFormats() async throws {
        let preview = try await FormulaRenderer().render(#"x+\cancel{y}"#)
        XCTAssertEqual(preview.plainText, "")
        XCTAssertTrue(preview.mathML.contains("menclose"))
        XCTAssertGreaterThan(preview.ink.width, 0)
    }

    func testVisualComparisonHandlesPaddingPolarityAndScale() throws {
        let source = try drawing()
        let rendering = try drawing(scale: 2, padding: 19, dark: true)
        let match = try XCTUnwrap(VisualVerifier.similarity(source: source, rendered: rendering))
        let subscriptImage = try drawing(scale: 2, padding: 19, dark: true, superscript: false)
        let mismatch = try XCTUnwrap(VisualVerifier.similarity(source: source, rendered: subscriptImage))
        XCTAssertGreaterThan(match, 0.97)
        XCTAssertLessThan(mismatch, match - 0.1)
        let blank = try drawing(blank: true)
        XCTAssertNil(VisualVerifier.similarity(source: blank, rendered: rendering))
    }

    // Approximate "I" and a small raised/lowered glyph without depending on fonts.
    private func drawing(
        scale: Int = 1, padding: Int = 5, dark: Bool = false,
        superscript: Bool = true, blank: Bool = false
    ) throws -> CGImage {
        let side = 32 + 2 * padding
        let context = try XCTUnwrap(CGContext(
            data: nil, width: side * scale, height: side * scale, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.setFillColor(gray: dark ? 0 : 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        if !blank {
            context.translateBy(x: CGFloat(padding), y: CGFloat(padding))
            context.setFillColor(gray: dark ? 1 : 0, alpha: 1)
            context.fill(CGRect(x: 5, y: 4, width: 4, height: 24))
            context.fill(CGRect(x: 0, y: 4, width: 14, height: 3))
            context.fill(CGRect(x: 0, y: 25, width: 14, height: 3))
            context.fill(CGRect(x: 18, y: superscript ? 22 : 0, width: 6, height: 10))
        }
        return try XCTUnwrap(context.makeImage())
    }
}
