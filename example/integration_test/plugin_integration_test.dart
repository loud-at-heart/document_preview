import 'dart:io';

import 'package:document_preview/document_preview.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

Future<File> _sample(String name) async {
  final data = await rootBundle.load('assets/$name');
  // create: macOS's temp folder may not exist yet.
  final file = await File(
    '${(await getTemporaryDirectory()).path}/$name',
  ).create(recursive: true);
  return file.writeAsBytes(data.buffer.asUint8List());
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('renders a PDF natively', (_) async {
    final rendered = await DocumentRenderer.renderPdf(
      await _sample('sample.pdf'),
      width: 300,
    );
    expect(rendered, isNotNull);
    expect(rendered!.pages, isNotEmpty);
    expect(rendered.aspectRatios, hasLength(rendered.pages.length));
    final last = await DocumentRenderer.renderPdf(
      await _sample('sample.pdf'),
      width: 300,
      firstPage: rendered.pageCount - 1,
    );
    expect(last!.pages, hasLength(1));
  });

  for (final name in [
    'sample.docx',
    'sample.docm',
    'sample.rtf',
    'sample.xlsx',
    'sample.xlsm',
    'sample.xls',
    'sample.csv',
    'sample.tsv',
    'sample.pptx',
    'sample.pptm',
  ]) {
    testWidgets('snapshots the first page of $name', (_) async {
      expect(
        await DocumentRenderer.snapshotDocument(await _sample(name)),
        isNotNull,
      );
    });
  }

  testWidgets('skips non-PDF in renderPdf', (_) async {
    expect(
      await DocumentRenderer.renderPdf(
        await _sample('sample.docx'),
        width: 300,
      ),
      isNull,
    );
  });
}
