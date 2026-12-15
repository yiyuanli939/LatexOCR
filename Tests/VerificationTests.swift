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
        for array in [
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

    func testFormatsRoundTrip() {
        let latex = #"\sqrt{x}"#
        XCTAssertEqual(FormulaFormat.latex.format(latex), latex)
        XCTAssertEqual(FormulaFormat.inline.format(latex), "$\\sqrt{x}$")
        XCTAssertEqual(FormulaFormat.display.format(latex), "$$\n\\sqrt{x}\n$$")
        for format in FormulaFormat.allCases {
            XCTAssertEqual(FormulaCleaner.clean(format.format(latex)), latex)
        }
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
