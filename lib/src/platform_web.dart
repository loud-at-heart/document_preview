// Web side of the platform split; Android, iOS and macOS: platform_native.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'renderer.dart' show documentPreviewHtml;

// ponytail: dart:io's names, so the public `File` APIs compile on web, which has no
// files. Nothing here is ever called on web; documents come in as bytes.
abstract class File {
  String get path;
  Uri get uri;
  Directory get parent;
  Future<Uint8List> readAsBytes();
  Stream<List<int>> openRead([int? start, int? end]);
}

abstract class Directory {
  Uri get uri;
}

abstract final class Platform {
  static const isAndroid = false;
  static const isIOS = false;
  static const isMacOS = false;
}

class FileSystemException implements Exception {}

Future<File> writeTempFile(Uint8List bytes, String? name) => throw UnsupportedError('no files on web');

Future<void> deleteTempFile(File file) async {}

/// The bundled page (assets/document_preview.html) in a same-origin iframe: the
/// renderers run in the browser itself, no WebView plugin involved.
class WebPage {
  WebPage._(this._frame);

  final web.HTMLIFrameElement _frame;

  static String get _url => ui_web.assetManager.getAssetUrl(documentPreviewHtml);

  /// An invisible page, for pdf.js work (rendering PDF pages, search).
  static Future<WebPage> hidden() {
    final frame = web.HTMLIFrameElement();
    frame.style.cssText = 'position:fixed;width:1px;height:1px;border:0;opacity:0;pointer-events:none';
    final loaded = Completer<WebPage>();
    frame.addEventListener(
      'load',
      ((web.Event _) {
        if (!loaded.isCompleted) loaded.complete(WebPage._(frame));
      }).toJS,
    );
    frame.src = _url;
    web.document.body!.append(frame);
    return loaded.future;
  }

  /// The page as a widget; [onLoad] once it has loaded.
  static Widget view(void Function(WebPage page) onLoad) => HtmlElementView.fromTagName(
    tagName: 'iframe',
    onElementCreated: (element) {
      final frame = element as web.HTMLIFrameElement;
      frame.style.cssText = 'border:0;width:100%;height:100%';
      frame.addEventListener('load', ((web.Event _) => onLoad(WebPage._(frame))).toJS);
      frame.src = _url;
    },
  );

  /// Runs [body] as an async function in the page, with [args] as its variables, and
  /// returns its JSON-able result: the iframe twin of callAsyncJavaScript. Throws
  /// [StateError] with the page's error.
  Future<Object?> call(String body, [Map<String, Object?> args = const {}]) async {
    final function = _frame.contentWindow!.callMethod<JSFunction>(
      'eval'.toJS,
      '(function (json) {'
              '  const { ${args.keys.join(', ')} } = JSON.parse(json);'
              '  return (async () => { $body\n})().then('
              '    (v) => JSON.stringify({ v: v === undefined ? null : v }),'
              '    (e) => JSON.stringify({ e: String((e && e.stack) || e) }));'
              '})'
          .toJS,
    );
    final result = await (function.callAsFunction(null, jsonEncode(args).toJS)! as JSPromise<JSString>)
        .toDart;
    final decoded = jsonDecode(result.toDart) as Map<String, Object?>;
    if (decoded.containsKey('e')) throw StateError('${decoded['e']}');
    return decoded['v'];
  }

  void dispose() => _frame.remove();
}
