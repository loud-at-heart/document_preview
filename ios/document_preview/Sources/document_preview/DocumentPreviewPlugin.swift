import Flutter
import PDFKit
import QuickLookThumbnailing
import UIKit

/// Renders PDF pages to JPEG with PDFKit so the preview needs no PDF package.
/// `renderPdf(path, width, firstPage, maxPages)` resolves with `{pageCount, pages, aspectRatios}`
/// for that run of pages, or nil when the
/// file can't be rendered. `thumbnail(path, width, height)` resolves with a Quick Look
/// JPEG (used for legacy .doc). Android twin: DocumentPreviewPlugin.kt.
public class DocumentPreviewPlugin: NSObject, FlutterPlugin {
    private static let defaultPages = 10

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "document_preview", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(DocumentPreviewPlugin(), channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        if call.method == "thumbnail" { return Self.thumbnail(call.arguments, result: result) }
        guard call.method == "renderPdf" else { return result(FlutterMethodNotImplemented) }
        guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
            return result(FlutterError(code: "INVALID_ARGS", message: "path is required", details: nil))
        }
        // thumbnail(of:) takes points; UIScreen must be read on the main thread.
        let width = CGFloat(args["width"] as? Int ?? 720) / UIScreen.main.scale
        let firstPage = max(args["firstPage"] as? Int ?? 0, 0)
        let maxPages = max(args["maxPages"] as? Int ?? Self.defaultPages, 1)
        DispatchQueue.global(qos: .userInitiated).async {
            let rendered = Self.renderPdf(path: path, width: width, firstPage: firstPage, maxPages: maxPages)
            DispatchQueue.main.async { result(rendered) }
        }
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
    private static func renderPdf(path: String, width: CGFloat, firstPage: Int, maxPages: Int) -> [String: Any]? {
        guard let document = PDFDocument(url: URL(fileURLWithPath: path)) else {
            NSLog("[DocumentPreview] PDFKit could not open %@", path)
            return nil
        }
        guard !document.isLocked, document.pageCount > 0 else {
            NSLog("[DocumentPreview] PDF locked or empty: %@", path)
            return nil
        }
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
        if pages.isEmpty { NSLog("[DocumentPreview] No pages rendered: %@", path) }
        return pages.isEmpty ? nil : ["pageCount": document.pageCount, "pages": pages, "aspectRatios": aspectRatios]
    }
}
