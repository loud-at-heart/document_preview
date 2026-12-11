import Flutter
import PDFKit
import QuickLookThumbnailing
import UIKit

/// PDFs through PDFKit, so the package needs no PDF engine of its own. Android twin:
/// DocumentPreviewPlugin.kt, same methods and results:
///
/// - `capabilities()` -> `{password: true, search: true}`.
/// - `renderPdf(path, width, firstPage, maxPages, password)` -> `{pageCount, pages,
///   aspectRatios}` for that run of pages, as JPEGs.
/// - `searchPdf(path, password, query, caseSensitive, wholeWord, firstPage, maxPages)` ->
///   `{pageCount, matches: [{page, rects}]}`, rects flat `[left, top, right, bottom, ...]`
///   as fractions of the page.
/// - `thumbnail(path, width, height)` -> Quick Look JPEG (legacy .doc).
///
/// Protected files fail with `PASSWORD_REQUIRED` / `PASSWORD_INCORRECT`; other failures
/// resolve to nil.
public class DocumentPreviewPlugin: NSObject, FlutterPlugin {
    private static let defaultPages = 10

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "document_preview", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(DocumentPreviewPlugin(), channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "capabilities": return result(["password": true, "search": true])
        case "thumbnail": return Self.thumbnail(call.arguments, result: result)
        case "renderPdf", "searchPdf": break
        default: return result(FlutterMethodNotImplemented)
        }
        guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
            return result(FlutterError(code: "INVALID_ARGS", message: "path is required", details: nil))
        }
        let password = args["password"] as? String
        let firstPage = max(args["firstPage"] as? Int ?? 0, 0)
        let maxPages = max(args["maxPages"] as? Int ?? Self.defaultPages, 1)
        // thumbnail(of:) takes points; UIScreen must be read on the main thread.
        let width = CGFloat(args["width"] as? Int ?? 720) / UIScreen.main.scale
        let query = args["query"] as? String ?? ""
        let caseSensitive = args["caseSensitive"] as? Bool ?? false
        let wholeWord = args["wholeWord"] as? Bool ?? false
        DispatchQueue.global(qos: .userInitiated).async {
            let reply: Any?
            switch Self.open(path: path, password: password) {
            case let document as PDFDocument:
                reply = call.method == "renderPdf"
                    ? Self.render(document, width: width, firstPage: firstPage, maxPages: maxPages)
                    : Self.search(document, query: query, caseSensitive: caseSensitive,
                                  wholeWord: wholeWord, firstPage: firstPage, maxPages: maxPages)
            case let other: reply = other // FlutterError or nil
            }
            DispatchQueue.main.async { result(reply) }
        }
    }

    /// The unlocked PDFDocument; nil when it can't be read; a FlutterError when locked.
    private static func open(path: String, password: String?) -> Any? {
        guard let document = PDFDocument(url: URL(fileURLWithPath: path)) else {
            NSLog("[DocumentPreview] PDFKit could not open %@", path)
            return nil
        }
        if document.isLocked {
            guard let password, !password.isEmpty else {
                return FlutterError(code: "PASSWORD_REQUIRED", message: "PDF is password protected", details: nil)
            }
            guard document.unlock(withPassword: password) else {
                return FlutterError(code: "PASSWORD_INCORRECT", message: "Incorrect PDF password", details: nil)
            }
        }
        return document.pageCount > 0 ? document : nil
    }

    /// First-page thumbnail via Quick Look (the Files app's renderer), used for legacy .doc,
    /// which has no other renderer. Width/height in pixels; nil when Quick Look can't draw it.
    private static func thumbnail(_ arguments: Any?, result: @escaping FlutterResult) {
        guard let args = arguments as? [String: Any], let path = args["path"] as? String else {
            return result(FlutterError(code: "INVALID_ARGS", message: "path is required", details: nil))
        }
        let scale = UIScreen.main.scale
        let size = CGSize(width: CGFloat(args["width"] as? Int ?? 198) / scale,
                          height: CGFloat(args["height"] as? Int ?? 270) / scale)
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: size,
                                                   scale: scale, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumbnail, error in
            let jpeg = thumbnail?.uiImage.jpegData(compressionQuality: 0.85)
            if jpeg == nil { NSLog("[DocumentPreview] Thumbnail failed: \(error?.localizedDescription ?? "no image")") }
            DispatchQueue.main.async { result(jpeg.map { FlutterStandardTypedData(bytes: $0) }) }
        }
    }

    // ponytail: reopens the document per call; cache it if batch latency shows up.
    private static func render(_ document: PDFDocument, width: CGFloat, firstPage: Int, maxPages: Int) -> [String: Any]? {
        var aspectRatios: [Double] = []
        let end = min(document.pageCount, firstPage + maxPages)
        let pages: [FlutterStandardTypedData] = (min(firstPage, end)..<end).compactMap { index in
            guard let page = document.page(at: index) else { return nil }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0 else { return nil }
            let size = CGSize(width: width, height: width * bounds.height / bounds.width)
            let image = page.thumbnail(of: size, for: .mediaBox)
            guard let jpeg = image.jpegData(compressionQuality: 0.9) else { return nil }
            aspectRatios.append(Double(bounds.height / bounds.width))
            return FlutterStandardTypedData(bytes: jpeg)
        }
        if pages.isEmpty { NSLog("[DocumentPreview] No pages rendered") }
        return pages.isEmpty ? nil : ["pageCount": document.pageCount, "pages": pages, "aspectRatios": aspectRatios]
    }

    private static func search(_ document: PDFDocument, query: String, caseSensitive: Bool, wholeWord: Bool,
                               firstPage: Int, maxPages: Int) -> [String: Any] {
        var matches: [[String: Any]] = []
        let end = min(document.pageCount, firstPage + maxPages)
        for index in min(firstPage, end)..<end {
            guard let page = document.page(at: index), let text = page.string else { continue }
            let box = page.bounds(for: .mediaBox)
            guard box.width > 0, box.height > 0 else { continue }
            for range in findMatches(text as NSString, query: query, caseSensitive: caseSensitive, wholeWord: wholeWord) {
                // One rectangle per line the match spans; PDF space is bottom-up.
                let lines = page.selection(for: range)?.selectionsByLine() ?? []
                let rects = lines.flatMap { line -> [Double] in
                    let r = line.bounds(for: page)
                    return [(r.minX - box.minX) / box.width, (box.maxY - r.maxY) / box.height,
                            (r.maxX - box.minX) / box.width, (box.maxY - r.minY) / box.height].map(Double.init)
                }
                matches.append(["page": index, "rects": rects])
            }
        }
        return ["pageCount": document.pageCount, "matches": matches]
    }

    private static let wordCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))

    private static func isWordChar(_ unit: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return wordCharacters.contains(scalar)
    }

    /// Non-overlapping matches, same rules as every other platform: case-insensitive
    /// unless [caseSensitive]; with [wholeWord] no letter, digit or underscore may touch
    /// either side.
    static func findMatches(_ text: NSString, query: String, caseSensitive: Bool, wholeWord: Bool) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        var options: NSString.CompareOptions = [.literal]
        if !caseSensitive { options.insert(.caseInsensitive) }
        var found: [NSRange] = []
        var from = 0
        while from < text.length {
            let range = text.range(of: query, options: options, range: NSRange(location: from, length: text.length - from))
            if range.location == NSNotFound { break }
            let end = range.location + range.length
            let isWhole = (range.location == 0 || !isWordChar(text.character(at: range.location - 1)))
                && (end >= text.length || !isWordChar(text.character(at: end)))
            if !wholeWord || isWhole { found.append(range) }
            from = end
        }
        return found
    }
}
