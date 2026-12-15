import XCTest
@testable import LatexOCR

final class WordExporterTests: XCTestCase {
    private let destination = FileManager.default.temporaryDirectory
        .appending(path: "Word export \(UUID().uuidString).docx")

    override func setUpWithError() throws {
        try XCTSkipUnless(WordExporter.available, "Microsoft Word is required for this export.")
        try Data("existing file".utf8).write(to: destination)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: destination)
    }

    @MainActor
    func testExportReplacesExistingFileWithEditableFraction() async throws {
        let preview = try await FormulaRenderer().render(#"\frac{2}{x}"#)
        try WordExporter.export(mathML: preview.mathML, to: destination)

        let unpack = Process()
        let output = Pipe()
        unpack.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unpack.arguments = ["-p", destination.path, "word/document.xml"]
        unpack.standardOutput = output
        try unpack.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        unpack.waitUntilExit()
        XCTAssertEqual(unpack.terminationStatus, 0)
        let document = try XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever)
        let fractions = try document.nodes(forXPath: "//*[local-name()='oMath']/*[local-name()='f']")
        let fraction = try XCTUnwrap(fractions.first)
        XCTAssertEqual(fraction.uri, "http://schemas.openxmlformats.org/officeDocument/2006/math")
        XCTAssertEqual(try fraction.nodes(forXPath: "*[local-name()='num']").first?.stringValue, "2")
        XCTAssertEqual(try fraction.nodes(forXPath: "*[local-name()='den']").first?.stringValue, "x")
        XCTAssertFalse(document.xmlString.contains(#"\frac"#))
    }

    func testInvalidMarkupPreservesExistingFile() throws {
        for input in ["<math><mi>x</math>", "<html/>",
                      #"<math xmlns="http://www.w3.org/1998/Math/MathML"/>"#] {
            XCTAssertThrowsError(try WordExporter.export(mathML: input, to: destination))
        }
        XCTAssertEqual(try Data(contentsOf: destination), Data("existing file".utf8))
    }
}
