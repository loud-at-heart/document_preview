import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'pdf_source.dart';
import 'platform_native.dart' if (dart.library.js_interop) 'platform_web.dart';
import 'text.dart';

/// Bundled page that renders DOCX/RTF with docx-preview / rtf.js.
const documentPreviewHtml = 'packages/document_preview/assets/document_preview.html';

void logPreview(String message) => debugPrint('[document_preview] $message');

/// JS function of the bundled page that draws [type], or null when the page can't.
String? webRenderer(DocumentType? type) => switch (type) {
  DocumentType.docx => 'renderDocx',
  DocumentType.rtf => 'renderRtf',
  DocumentType.xlsx || DocumentType.xls || DocumentType.csv => 'renderSheet',
  DocumentType.pptx => 'renderPptx',
  _ => null,
};

/// Renders PDF pages to JPEG bytes and searches PDF text with the OS renderer
/// (Android PdfRenderer, iOS and macOS PDFKit), falling back to the bundled pdf.js where
/// the OS can't (password-protected PDFs and text search before Android 15). On web,
/// which has no files, use [DocumentPreview.bytes] and [DocumentThumbnail.loadBytes].
abstract final class DocumentRenderer {
  static const _channel = MethodChannel('document_preview');

  /// Draws and searches every PDF with the bundled pdf.js, as on Android before 15.
  /// For tests and debugging only.
  static bool debugForcePdfJs = false;

  /// Renders up to [maxPages] pages from the 0-based [firstPage], [width] pixels wide.
  /// [aspectRatios] are height / width of the returned pages; [pageCount] is the
  /// whole document's. Every page is held as a JPEG, so page through long documents
  /// in batches rather than asking for all of them at once.
  ///
  /// Null when [file] isn't a PDF or can't be rendered. A protected PDF throws
  /// [DocumentPasswordException] until the right [password] is given.
  static Future<PdfPages?> renderPdf(
    File file, {
    required int width,
    int firstPage = 0,
    int maxPages = 10,
    String? password,
  }) async {
    final opened = await PdfSource.open(
      file,
      password: password,
      width: width,
      firstPage: firstPage,
      maxPages: maxPages,
    );
    if (opened == null) return null;
    await opened.$1.dispose();
    return opened.$2;
  }

  /// Finds [query] in the PDF's text: same rules as [DocumentPreviewController.search].
  /// Searches [maxPages] pages from the 0-based [firstPage] (all by default), so long
  /// documents can be searched in batches. Null when [file] isn't a PDF or can't be
  /// searched; a protected PDF throws [DocumentPasswordException].
  static Future<PdfSearchResult?> searchPdf(
    File file,
    String query, {
    String? password,
    bool caseSensitive = false,
    bool wholeWord = false,
    int firstPage = 0,
    int maxPages = 1 << 20,
  }) async {
    if (!await isPdfFile(file)) return null;
    final source = PdfSource.forSearch(file, password: password);
    try {
      return await source.search(
        query,
        caseSensitive: caseSensitive,
        wholeWord: wholeWord,
        first: firstPage,
        count: maxPages,
      );
    } finally {
      await source.dispose();
    }
  }

  /// First-page thumbnail of a legacy DOC from Quick Look (iOS, macOS), as JPEG bytes.
  /// Null on Android (no renderer) or when Quick Look can't draw it. [size] is in pixels.
  static Future<Uint8List?> quickLookThumbnail(File file, {required Size size}) async {
    if (!Platform.isIOS && !Platform.isMacOS) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('thumbnail', {
        'path': file.path,
        'width': size.width.round(),
        'height': size.height.round(),
      });
    } on PlatformException catch (e) {
      logPreview('Quick Look thumbnail failed: $e');
      return null;
    } on MissingPluginException {
      return null; // native side needs a full rebuild
    }
  }

  /// First page, sheet or slide of a DOCX/RTF/XLSX/XLS/CSV/PPTX as JPEG bytes:
  /// rendered off-screen by the bundled page (same as the preview) and
  /// screenshotted. Null for other files or on failure. The page is laid out
  /// [width] px wide, 16px gutters.
  static Future<Uint8List?> snapshotDocument(File file, {double width = 300}) async {
    final bytes = await file.readAsBytes();
    final render = webRenderer(detectDocumentType(bytes, fileName: file.path));
    if (render == null) return null;

    final viewport = Size(width, width * 1.5);
    final done = Completer<Uint8List?>();
    final webView = HeadlessInAppWebView(
      initialFile: documentPreviewHtml,
      initialSize: viewport,
      onLoadStop: (controller, _) async {
        if (done.isCompleted) return; // onLoadStop can fire twice
        try {
          final result = await controller.callAsyncJavaScript(
            functionBody:
                '''
              if (!await $render(b64, width)) return null;
              const page = firstPage();
              const zoom = parseFloat(document.getElementById('container').style.zoom || '1');
              return [zoom, page.offsetHeight / page.offsetWidth];
            ''',
            arguments: {'b64': base64Encode(bytes), 'width': width},
          );
          final values = (result?.value as List?)?.cast<num>();
          if (values == null) return done.complete(null);
          // fitToWidth centres the page with 16px gutters below a 12px (zoomed) top gap.
          final top = 12 * values[0].toDouble();
          final pageWidth = width - 32;
          final pageHeight = min(pageWidth * values[1].toDouble(), viewport.height - top);
          await Future<void>.delayed(const Duration(milliseconds: 500)); // let images paint
          done.complete(
            await controller.takeScreenshot(
              screenshotConfiguration: ScreenshotConfiguration(
                rect: InAppWebViewRect(x: 16, y: top, width: pageWidth, height: pageHeight),
                compressFormat: CompressFormat.JPEG,
                quality: 85,
              ),
            ),
          );
        } catch (e) {
          logPreview('Snapshot failed: $e');
          if (!done.isCompleted) done.complete(null);
        }
      },
    );
    try {
      await webView.run();
      return await done.future.timeout(const Duration(seconds: 20), onTimeout: () => null);
    } finally {
      await webView.dispose();
    }
  }
}

/// Whether [bytes] start with the `%PDF-` header.
bool isPdf(Uint8List bytes) =>
    bytes.length >= 5 && String.fromCharCodes(bytes.sublist(0, 5)) == '%PDF-';

/// Sniffs the `%PDF-` header: files don't always keep a `.pdf` extension, and a
/// failed download can leave an HTML error page behind.
Future<bool> isPdfFile(File file) async {
  try {
    final header = await file.openRead(0, 5).expand((bytes) => bytes).toList();
    return String.fromCharCodes(header) == '%PDF-';
  } on FileSystemException {
    return false;
  }
}
