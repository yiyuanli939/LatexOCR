import Foundation

/// Use the local Word installation's MathML converter without launching Word.
enum WordExporter {
    private static let stylesheet = URL(fileURLWithPath:
        "/Applications/Microsoft Word.app/Contents/Resources/mathml2omml.xsl")
    private static let zip = URL(fileURLWithPath: "/usr/bin/zip")

    static var available: Bool {
        FileManager.default.isReadableFile(atPath: stylesheet.path)
            && FileManager.default.isExecutableFile(atPath: zip.path)
    }

    private enum ExportError: LocalizedError {
        case unavailable, invalidEquation, packaging

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return L("Word export requires Microsoft Word in Applications.",
                         "请先将 Microsoft Word 安装到「应用程序」文件夹。")
            case .invalidEquation:
                return L("Couldn’t convert this formula to an editable Word equation.",
                         "无法将此公式转换为可编辑的 Word 公式。")
            case .packaging:
                return L("Couldn’t create the Word document.", "无法创建 Word 文档。")
            }
        }
    }

    private static func equationXML(_ mathML: String) throws -> String {
        // WebKit may serialize nonbreaking spaces with an HTML-only entity.
        let xml = mathML.replacingOccurrences(of: "&nbsp;", with: "&#160;")
        guard !xml.contains("<!DOCTYPE"),
              let source = try? XMLDocument(xmlString: xml, options: .nodeLoadExternalEntitiesNever),
              source.rootElement()?.localName == "math",
              source.rootElement()?.uri == "http://www.w3.org/1998/Math/MathML"
        else { throw ExportError.invalidEquation }

        // KaTeX includes the original LaTeX alongside the presentation tree.
        let annotations = "//*[local-name()='annotation' or local-name()='annotation-xml']"
        for node in try source.nodes(forXPath: annotations) { node.detach() }
        let output = try source.object(byApplyingXSLT: Data(contentsOf: stylesheet), arguments: nil)
        guard let equation = (output as? XMLDocument)?.rootElement(),
              equation.uri == "http://schemas.openxmlformats.org/officeDocument/2006/math",
              equation.localName == "oMath" || equation.localName == "oMathPara",
              equation.stringValue?.isEmpty == false
        else { throw ExportError.invalidEquation }
        return equation.xmlString
    }

    static func export(mathML: String, to url: URL) throws {
        guard available else { throw ExportError.unavailable }
        let equation = try equationXML(mathML)
        let files = FileManager.default
        let directory = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        for folder in ["_rels", "word"] {
            try files.createDirectory(at: directory.appending(path: folder), withIntermediateDirectories: false)
        }

        let parts = [
            "[Content_Types].xml": """
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
              <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
              <Override PartName="/word/document.xml"
                ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
            </Types>
            """,
            "_rels/.rels": """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Target="word/document.xml"
                Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"/>
            </Relationships>
            """,
            "word/document.xml": """
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
              <w:body>
                <w:p>\(equation)</w:p>
                <w:sectPr>
                  <w:pgSz w:w="12240" w:h="15840"/>
                  <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"
                    w:header="720" w:footer="720" w:gutter="0"/>
                </w:sectPr>
              </w:body>
            </w:document>
            """
        ]
        for (name, xml) in parts {
            try Data(xml.utf8).write(to: directory.appending(path: name))
        }

        // Only fixed filenames reach zip. Replacing the destination is the final step.
        let process = Process()
        process.executableURL = zip
        process.currentDirectoryURL = directory
        process.environment = [:]
        process.arguments = ["-q", "-X", "formula.docx"] + parts.keys.sorted()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ExportError.packaging }
        let archive = try Data(contentsOf: directory.appending(path: "formula.docx"))
        try archive.write(to: url, options: .atomic)
    }
}
