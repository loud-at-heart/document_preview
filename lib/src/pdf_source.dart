import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'platform_native.dart' if (dart.library.js_interop) 'platform_web.dart';
import 'renderer.dart';

/// Thrown when a PDF needs a password: none was given ([incorrect] false) or the one
/// given is wrong ([incorrect] true).
class DocumentPasswordException implements Exception {
  const DocumentPasswordException({required this.incorrect});

  final bool incorrect;

  @override
  String toString() =>
      'DocumentPasswordException: ${incorrect ? 'incorrect password' : 'password required'}';
}

/// A search match in a PDF: its 0-based [page], and the matched text's rectangles as
/// fractions of the page (0 to 1, origin top left), one per line it spans.
@immutable
class PdfTextMatch {
  const PdfTextMatch(this.page, this.rects);

  final int page;
  final List<Rect> rects;

  @override
  bool operator ==(Object other) =>
      other is PdfTextMatch && other.page == page && listEquals(other.rects, rects);

  @override
  int get hashCode => Object.hash(page, Object.hashAll(rects));

  @override
  String toString() => 'PdfTextMatch(page $page, $rects)';
}

typedef PdfPages = ({List<Uint8List> pages, List<double> aspectRatios, int pageCount});
typedef PdfSearchResult = ({List<PdfTextMatch> matches, int pageCount});

const _channel = MethodChannel('document_preview');

({bool password, bool search})? _capabilities;

/// Whether the OS renderer opens protected PDFs and searches text: always on iOS;
/// Android 15+, or 12+ with SDK extension 13.
Future<({bool password, bool search})> pdfCapabilities() async {
  // ponytail: the value is cached, not the Future, so it never outlives a zone (tests).
  if (_capabilities case final caps?) return caps;
  try {
    final caps = await _channel.invokeMapMethod<String, bool>('capabilities');
    return _capabilities = (password: caps?['password'] ?? false, search: caps?['search'] ?? false);
  } on MissingPluginException {
    return (password: false, search: false); // native side needs a full rebuild
  }
}

bool _isPasswordError(PlatformException e) =>
    e.code == 'PASSWORD_REQUIRED' || e.code == 'PASSWORD_INCORRECT';

/// An open PDF, drawn by the OS renderer or, where that can't open it (a protected PDF
/// before Android 15, any PDF on web), by the bundled pdf.js in a headless WebView
/// (an iframe on web). pdf.js also searches PDFs the OS renderer draws but can't search.
class PdfSource {
  PdfSource._(this.file, this.password, this._renderer, this._session);

  /// Null when opened from bytes ([openBytes]): pdf.js does everything.
  final File? file;
  final String? password;

  /// Keeps the file open natively between this source's calls; closed by [dispose].
  final int _session;
  static var _sessions = 0;

  /// pdf.js drawing the pages, or null for the OS renderer.
  final _PdfJs? _renderer;

  /// pdf.js for search only, opened on the first search where the OS can't.
  Future<_PdfJs?>? _searcher;

  bool _disposed = false;

  /// Opens [file] and draws pages [firstPage] to [firstPage] + [maxPages], [width] pixels
  /// wide. Null when it isn't a PDF or can't be drawn. Throws [DocumentPasswordException].
  static Future<(PdfSource, PdfPages)?> open(
    File file, {
    String? password,
    required int width,
    int firstPage = 0,
    int maxPages = 10,
  }) async {
    if (!await isPdfFile(file)) {
      logPreview('Not a PDF: ${file.path}');
      return null;
    }
    final session = ++_sessions;
    if (!DocumentRenderer.debugForcePdfJs) {
      try {
        final pages = await _nativeRender(file, password, width, firstPage, maxPages, session);
        if (pages == null) unawaited(_closeSession(session));
        return pages == null ? null : (PdfSource._(file, password, null, session), pages);
      } on PlatformException catch (e) {
        if (!_isPasswordError(e)) {
          unawaited(_closeSession(session));
          return null;
        }
        if ((await pdfCapabilities()).password) {
          throw DocumentPasswordException(incorrect: e.code == 'PASSWORD_INCORRECT');
        }
        logPreview('Protected PDF and no OS support for passwords: using pdf.js');
      } on MissingPluginException {
        logPreview('Render failed: document_preview channel not registered (needs a full rebuild)');
        return null;
      }
    }
    return _openJs(file, await file.readAsBytes(), password, width, firstPage, maxPages, session);
  }

  /// [open] for a PDF in memory, with pdf.js: how web opens PDFs (no file paths there).
  static Future<(PdfSource, PdfPages)?> openBytes(
    Uint8List bytes, {
    String? password,
    required int width,
    int firstPage = 0,
    int maxPages = 10,
  }) async {
    if (!isPdf(bytes)) return null;
    return _openJs(null, bytes, password, width, firstPage, maxPages, ++_sessions);
  }

  static Future<(PdfSource, PdfPages)?> _openJs(
    File? file,
    Uint8List bytes,
    String? password,
    int width,
    int firstPage,
    int maxPages,
    int session,
  ) async {
    final js = await _PdfJs.open(bytes, password);
    if (js == null) return null;
    final pages = await js.render(firstPage, maxPages, width);
    if (pages == null) {
      await js.dispose();
      return null;
    }
    return (PdfSource._(file, password, js, session), pages);
  }

  /// For search only: nothing is opened until the first [search].
  factory PdfSource.forSearch(File file, {String? password}) =>
      PdfSource._(file, password, null, ++_sessions);

  /// Pages [first] to [first] + [count]; null on failure.
  Future<PdfPages?> render(int first, int count, int width) async {
    if (_disposed) return null;
    final js = _renderer;
    if (js != null) return js.render(first, count, width);
    try {
      return await _nativeRender(file!, password, width, first, count, _session);
    } on PlatformException catch (e) {
      logPreview('Render failed: $e');
      return null;
    }
  }

  /// Every page's height / width, so pages not yet drawn can be laid out at their
  /// own size. Null on failure.
  Future<List<double>?> pageSizes() async {
    if (_disposed) return null;
    final js = _renderer;
    if (js != null) return js.pageSizes();
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('pageSizes', {
        'path': file!.path,
        'password': password,
        'session': _session,
      });
      final ratios = (result?['aspectRatios'] as List?)?.cast<num>();
      return ratios == null ? null : [for (final r in ratios) r.toDouble()];
    } on PlatformException catch (e) {
      logPreview('Page sizes failed: $e');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Matches on pages [first] to [first] + [count] (all pages by default). Null when
  /// the PDF can't be searched. Throws [DocumentPasswordException].
  Future<PdfSearchResult?> search(
    String query, {
    bool caseSensitive = false,
    bool wholeWord = false,
    int first = 0,
    int count = 1 << 20,
  }) async {
    if (_disposed) return null;
    final native =
        _renderer == null && !DocumentRenderer.debugForcePdfJs && (await pdfCapabilities()).search;
    if (native) {
      try {
        final result = await _channel.invokeMapMethod<String, dynamic>('searchPdf', {
          'path': file!.path,
          'password': password,
          'query': query,
          'caseSensitive': caseSensitive,
          'wholeWord': wholeWord,
          'firstPage': first,
          'maxPages': count,
          'session': _session,
        });
        return result == null ? null : _searchResult(result);
      } on PlatformException catch (e) {
        if (_isPasswordError(e)) {
          throw DocumentPasswordException(incorrect: e.code == 'PASSWORD_INCORRECT');
        }
        logPreview('Search failed: $e');
        return null;
      }
    }
    final js =
        _renderer ??
        await (_searcher ??= () async {
          final js = await _PdfJs.open(await file!.readAsBytes(), password);
          if (_disposed) await js?.dispose(); // disposed while opening
          return _disposed ? null : js;
        }());
    return js?.search(query, caseSensitive, wholeWord, first, count);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (file != null) await _closeSession(_session);
    await _renderer?.dispose();
    await (await _searcher)?.dispose();
  }
}

/// Lets the native side close the session's file; harmless if it never opened one.
Future<void> _closeSession(int session) async {
  if (DocumentRenderer.debugForcePdfJs) return;
  try {
    await _channel.invokeMethod<void>('closePdf', {'session': session});
  } on PlatformException catch (e) {
    logPreview('Close failed: $e');
  } on MissingPluginException {
    // native side needs a full rebuild; nothing is open
  }
}

Future<PdfPages?> _nativeRender(
  File file,
  String? password,
  int width,
  int first,
  int count,
  int session,
) async {
  final result = await _channel.invokeMapMethod<String, dynamic>('renderPdf', {
    'path': file.path,
    'width': width,
    'firstPage': first,
    'maxPages': count,
    'password': password,
    'session': session,
  });
  final pages = (result?['pages'] as List?)?.cast<Uint8List>() ?? const <Uint8List>[];
  if (pages.isEmpty) {
    logPreview('Render returned no pages for ${file.path}');
    return null;
  }
  final ratios = (result?['aspectRatios'] as List?)?.cast<num>() ?? const <num>[];
  return (
    pages: pages,
    aspectRatios: [for (final r in ratios) r.toDouble()],
    pageCount: (result?['pageCount'] as num?)?.toInt() ?? first + pages.length,
  );
}

PdfSearchResult _searchResult(Map<dynamic, dynamic> result) {
  List<Rect> rects(List<dynamic> flat) => [
    for (var i = 0; i + 3 < flat.length; i += 4)
      Rect.fromLTRB(
        (flat[i] as num).toDouble(),
        (flat[i + 1] as num).toDouble(),
        (flat[i + 2] as num).toDouble(),
        (flat[i + 3] as num).toDouble(),
      ),
  ];
  return (
    pageCount: (result['pageCount'] as num?)?.toInt() ?? 0,
    matches: [
      for (final m in (result['matches'] as List? ?? const []).cast<Map<dynamic, dynamic>>())
        PdfTextMatch((m['page'] as num).toInt(), rects(m['rects'] as List? ?? const [])),
    ],
  );
}

/// pdf.js in the bundled page (pdfOpen, pdfRender, pdfSearch in
/// assets/document_preview.html): a headless WebView, or a hidden iframe on web.
class _PdfJs {
  _PdfJs._(this._call, this.dispose);

  /// Runs an async function body in the page; throws the page's error.
  final Future<Object?> Function(String body, Map<String, Object?> args) _call;
  final Future<void> Function() dispose;

  static Future<_PdfJs> _start() async {
    if (kIsWeb) {
      final page = await WebPage.hidden();
      return _PdfJs._(page.call, () async => page.dispose());
    }
    final ready = Completer<InAppWebViewController>();
    final webView = HeadlessInAppWebView(
      initialFile: documentPreviewHtml,
      initialSize: const Size(100, 100),
      onLoadStop: (controller, _) {
        if (!ready.isCompleted) ready.complete(controller); // onLoadStop can fire twice
      },
      onConsoleMessage: (_, message) => logPreview('pdf.js: ${message.message}'),
    );
    try {
      await webView.run();
      final controller = await ready.future.timeout(const Duration(seconds: 20));
      return _PdfJs._((body, args) async {
        final result = await controller.callAsyncJavaScript(functionBody: body, arguments: args);
        if (result?.error case final error?) throw StateError(error);
        return result?.value;
      }, webView.dispose);
    } catch (_) {
      await webView.dispose();
      rethrow;
    }
  }

  /// Null when pdf.js can't read the file. Throws [DocumentPasswordException].
  static Future<_PdfJs?> open(Uint8List bytes, String? password) async {
    _PdfJs? js;
    try {
      js = await _start();
      final value = await js._call('return await pdfOpen(b64, password);', {
        'b64': base64Encode(bytes),
        'password': password,
      }) as Map?;
      final passwordState = value?['password'];
      if (passwordState != null) {
        throw DocumentPasswordException(incorrect: passwordState == 'incorrect');
      }
      if (value?['pageCount'] == null) throw StateError('pdf.js could not open the file');
      return js;
    } catch (e) {
      await js?.dispose();
      if (e is DocumentPasswordException) rethrow;
      logPreview('pdf.js failed: $e');
      return null;
    }
  }

  Future<PdfPages?> render(int first, int count, int width) async {
    try {
      final value = await _call('return await pdfRender(first, count, width);', {
        'first': first,
        'count': count,
        'width': width,
      }) as Map?;
      final pages = (value?['pages'] as List? ?? const []).cast<Map<dynamic, dynamic>>();
      if (pages.isEmpty) return null;
      return (
        pages: [for (final p in pages) base64Decode(p['jpeg'] as String)],
        aspectRatios: [for (final p in pages) (p['aspectRatio'] as num).toDouble()],
        pageCount: (value?['pageCount'] as num?)?.toInt() ?? first + pages.length,
      );
    } catch (e) {
      logPreview('pdf.js render failed: $e');
      return null;
    }
  }

  Future<PdfSearchResult?> search(
    String query,
    bool caseSensitive,
    bool wholeWord,
    int first,
    int count,
  ) async {
    try {
      final value = await _call(
        'return await pdfSearch(query, caseSensitive, wholeWord, first, count);',
        {
          'query': query,
          'caseSensitive': caseSensitive,
          'wholeWord': wholeWord,
          'first': first,
          'count': count,
        },
      ) as Map?;
      return value == null ? null : _searchResult(value);
    } catch (e) {
      logPreview('pdf.js search failed: $e');
      return null;
    }
  }

  Future<List<double>?> pageSizes() async {
    try {
      final value = await _call('return await pdfSizes();', const {});
      return [for (final r in (value as List? ?? const [])) (r as num).toDouble()];
    } catch (e) {
      logPreview('pdf.js page sizes failed: $e');
      return null;
    }
  }
}
