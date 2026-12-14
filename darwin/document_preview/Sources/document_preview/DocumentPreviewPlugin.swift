#if os(iOS)
import Flutter
import UIKit
#else
import AppKit
import FlutterMacOS
#endif
import PDFKit
import QuickLookThumbnailing

/// PDFs through PDFKit, so the package needs no PDF engine of its own; one source for
/// iOS and macOS (sharedDarwinSource). Android twin:
/// DocumentPreviewPlugin.kt, same methods and results:
///
/// - `capabilities()` -> `{password: true, search: true}`.
/// - `renderPdf(path, width, firstPage, maxPages, password)` -> `{pageCount, pages,
///   aspectRatios}` for that run of pages, as JPEGs.
/// - `searchPdf(path, password, query, caseSensitive, wholeWord, firstPage, maxPages)` ->
///   `{pageCount, matches: [{page, rects}]}`, rects flat `[left, top, right, bottom, ...]`
///   as fractions of the page.
/// - `pageSizes(path, password)` -> `{pageCount, aspectRatios}` for every page.
/// - `closePdf(session)`: the PDF calls take an optional `session`; with one, the
///   document stays open for that session's next calls (a preview's page batches).
/// - `thumbnail(path, width, height)` -> Quick Look JPEG (legacy .doc).
///
/// Protected files fail with `PASSWORD_REQUIRED` / `PASSWORD_INCORRECT`; other failures
/// resolve to nil.
public class DocumentPreviewPlugin: NSObject, FlutterPlugin {
    private static let defaultPages = 10
    /// PDF work runs here, one call at a time: a session's document is never drawn from
    /// two threads at once.
    private static let queue = DispatchQueue(label: "document_preview.pdf", qos: .userInitiated)
    /// Open documents by session, most recently used last; used on `queue` only.
    private static var sessions: [(id: Int, path: String, password: String?, document: PDFDocument)] = []
    private static let sessionLimit = 4

    public static func register(with registrar: FlutterPluginRegistrar) {
        #if os(iOS)
        let messenger = registrar.messenger()
        #else
        let messenger = registrar.messenger
        #endif
        let channel = FlutterMethodChannel(name: "document_preview", binaryMessenger: messenger)
        registrar.addMethodCallDelegate(DocumentPreviewPlugin(), channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "capabilities": return result(["password": true, "search": true])
        case "thumbnail": return Self.thumbnail(call.arguments, result: result)
        case "closePdf":
            let session = (call.arguments as? [String: Any])?["session"] as? Int
            Self.queue.async {
                Self.sessions.removeAll { $0.id == session }
                DispatchQueue.main.async { result(nil) }
            }
            return
        case "renderPdf", "searchPdf", "pageSizes": break
        default: return result(FlutterMethodNotImplemented)
        }
        guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
            return result(FlutterError(code: "INVALID_ARGS", message: "path is required", details: nil))
        }
        let password = args["password"] as? String
        let firstPage = max(args["firstPage"] as? Int ?? 0, 0)
        let maxPages = max(args["maxPages"] as? Int ?? Self.defaultPages, 1)
        // thumbnail(of:) takes points; the screen must be read on the main thread.
        let width = CGFloat(args["width"] as? Int ?? 720) / Self.screenScale
        let query = args["query"] as? String ?? ""
        let caseSensitive = args["caseSensitive"] as? Bool ?? false
        let wholeWord = args["wholeWord"] as? Bool ?? false
        let session = args["session"] as? Int
        Self.queue.async {
            let reply: Any?
            switch Self.document(path: path, password: password, session: session) {
            case let document as PDFDocument:
                switch call.method {
                case "renderPdf":
                    reply = Self.render(document, width: width, firstPage: firstPage, maxPages: maxPages)
                case "pageSizes":
                    reply = Self.pageSizes(document)
                default:
                    reply = Self.search(document, query: query, caseSensitive: caseSensitive,
                                        wholeWord: wholeWord, firstPage: firstPage, maxPages: maxPages)
                }
            case let other: reply = other // FlutterError or nil
            }
            DispatchQueue.main.async { result(reply) }
        }
    }

    /// The session's open document, or [open] it (kept for the session when there is one).
    private static func document(path: String, password: String?, session: Int?) -> Any? {
        if let session, let i = sessions.firstIndex(where: { $0.id == session }) {
            let entry = sessions.remove(at: i)
            if entry.path == path && entry.password == password {
                sessions.append(entry) // most recently used
                return entry.document
            }
        }
        let opened = open(path: path, password: password)
        if let session, let document = opened as? PDFDocument {
            sessions.append((session, path, password, document))
            if sessions.count > sessionLimit { sessions.removeFirst() }
        }
        return opened
    }

    private static func pageSizes(_ document: PDFDocument) -> [String: Any] {
        let ratios: [Double] = (0..<document.pageCount).map { index in
            guard let bounds = document.page(at: index)?.bounds(for: .mediaBox), bounds.width > 0 else { return 1.414 }
            return Double(bounds.height / bounds.width)
        }
        return ["pageCount": document.pageCount, "aspectRatios": ratios]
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
        let scale = Self.screenScale
        let size = CGSize(width: CGFloat(args["width"] as? Int ?? 198) / scale,
                          height: CGFloat(args["height"] as? Int ?? 270) / scale)
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: size,
                                                   scale: scale, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumbnail, error in
            #if os(iOS)
            let jpeg = thumbnail?.uiImage.jpegData(compressionQuality: 0.85)
            #else
            let jpeg = thumbnail.flatMap { Self.jpeg($0.nsImage, quality: 0.85) }
            #endif
            if jpeg == nil { NSLog("[DocumentPreview] Thumbnail failed: \(error?.localizedDescription ?? "no image")") }
            DispatchQueue.main.async { result(jpeg.map { FlutterStandardTypedData(bytes: $0) }) }
        }
    }

    private static func render(_ document: PDFDocument, width: CGFloat, firstPage: Int, maxPages: Int) -> [String: Any]? {
        var aspectRatios: [Double] = []
        let end = min(document.pageCount, firstPage + maxPages)
        let pages: [FlutterStandardTypedData] = (min(firstPage, end)..<end).compactMap { index in
            guard let page = document.page(at: index) else { return nil }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0 else { return nil }
            let size = CGSize(width: width, height: width * bounds.height / bounds.width)
            let image = page.thumbnail(of: size, for: .mediaBox)
            #if os(iOS)
            guard let jpeg = image.jpegData(compressionQuality: 0.9) else { return nil }
            #else
            guard let jpeg = Self.jpeg(image, quality: 0.9) else { return nil }
            #endif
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

    #if os(iOS)
    private static var screenScale: CGFloat { UIScreen.main.scale }
    #else
    private static var screenScale: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }

    private static func jpeg(_ image: NSImage, quality: Double) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
    #endif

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
