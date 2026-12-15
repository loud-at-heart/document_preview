// Android, iOS and macOS side of the platform split; web: platform_web.dart.
// Import as `import 'platform_native.dart' if (dart.library.js_interop) 'platform_web.dart';`.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

export 'dart:io' show Directory, File, FileSystemException, Platform;

/// [bytes] in a new temp folder as [name] (its extension tells the OS renderers the
/// type), for the renderers that read files. Remove with [deleteTempFile].
Future<File> writeTempFile(Uint8List bytes, String? name) async {
  final dir = await Directory.systemTemp.createTemp('document_preview');
  final base = (name ?? '').split(RegExp(r'[/\\]')).last;
  return File('${dir.path}/${base.isEmpty ? 'document' : base}').writeAsBytes(bytes);
}

Future<void> deleteTempFile(File file) async {
  try {
    await file.parent.delete(recursive: true);
  } on FileSystemException {
    // already gone
  }
}

/// The bundled page in a browser iframe: web only (see platform_web.dart).
class WebPage {
  static Future<WebPage> hidden() => throw UnsupportedError('web only');
  static Widget view(void Function(WebPage page) onLoad) => throw UnsupportedError('web only');
  Future<Object?> call(String body, [Map<String, Object?> args = const {}]) =>
      throw UnsupportedError('web only');
  void dispose() {}
}
