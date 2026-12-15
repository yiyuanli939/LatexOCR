import WebKit

struct FormulaPreview {
    let image: CGImage
    let mathML: String
    let ink: CGImage

    init(image: CGImage, mathML: String) {
        self.image = image
        self.mathML = mathML
        ink = Self.isolateInk(image) ?? image
    }

    // WebKit snapshots include a white page. Use luminance as a stencil for
    // display in both appearances. Verification still sees the original pixels.
    private static func isolateInk(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        guard let gray = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                   bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        gray.setFillColor(gray: 1, alpha: 1)
        gray.fill(rect)
        gray.draw(image, in: rect)
        guard let provider = gray.makeImage()?.dataProvider,
              let mask = CGImage(maskWidth: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8,
                                 bytesPerRow: w, provider: provider, decode: nil, shouldInterpolate: true),
              let output = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        output.clip(to: rect, mask: mask)
        output.setFillColor(gray: 0, alpha: 1)
        output.fill(rect)
        return output.makeImage()
    }
}

enum PreviewError: LocalizedError {
    case unavailable, invalid
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Couldn’t load the local preview."
        case .invalid: return "KaTeX couldn’t render this expression. Check the LaTeX before copying."
        }
    }
}

/// Render the same pixels used for both the preview and visual comparison.
/// Untrusted OCR text is passed as data, never interpolated into JavaScript.
@MainActor
final class FormulaRenderer {
    private let view: WKWebView

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 512), configuration: configuration)
        if let url = Bundle.main.url(forResource: "preview", withExtension: "html", subdirectory: "KaTeX") {
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    func render(_ latex: String) async throws -> FormulaPreview {
        for _ in 0..<250 where view.isLoading {
            try await Task.sleep(for: .milliseconds(20))
        }
        try Task.checkCancellation()
        let result = try await view.callAsyncJavaScript("""
            if (typeof katex === 'undefined') return null;
            const element = document.getElementById('formula');
            element.style.transform = 'none';
            try {
                katex.render(expression, element, {
                    trust: false, throwOnError: true, displayMode: true,
                    maxSize: 15, maxExpand: 800, output: 'htmlAndMathml'
                });
            } catch (_) { return { invalid: true }; }
            // WebKit can resolve fonts.ready before its first layout requests
            // math fonts. Explicitly load the bundled faces before measuring.
            await Promise.all(Array.from(document.fonts, face => face.load()));
            element.getBoundingClientRect();
            await document.fonts.ready;
            const scale = Math.min(1, 1278 / element.scrollWidth, 510 / element.scrollHeight);
            element.style.transform = 'scale(' + scale + ')';
            const math = element.querySelector('math');
            return {
                width: Math.ceil(element.scrollWidth * scale),
                height: Math.ceil(element.scrollHeight * scale),
                mathML: math ? math.outerHTML : ''
            };
            """, arguments: ["expression": latex], in: nil, contentWorld: .page)
        try Task.checkCancellation()
        guard let values = result as? [String: Any] else { throw PreviewError.unavailable }
        guard let width = values["width"] as? Double, let height = values["height"] as? Double,
              width > 1, height > 1, let mathML = values["mathML"] as? String
        else { throw PreviewError.invalid }
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(x: 0, y: 0, width: width, height: height)
        config.afterScreenUpdates = true
        let snapshot = try await view.takeSnapshot(configuration: config)
        guard let image = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { throw PreviewError.unavailable }
        return FormulaPreview(image: image, mathML: mathML)
    }
}
