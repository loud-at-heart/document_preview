// On a device or simulator: flutter test integration_test/search_password_test.dart
// Covers what unit tests fake: the OS renderers, pdf.js in a WebView, and the
// bundled page's search in every format.
import 'dart:io';

import 'package:document_preview/document_preview.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

Future<File> _sample(String name) async {
  final data = await rootBundle.load('assets/$name');
  // create: macOS's temp folder may not exist yet.
  final file = await File(
    '${(await getTemporaryDirectory()).path}/$name',
  ).create(recursive: true);
  return file.writeAsBytes(data.buffer.asUint8List());
}

/// Real time passes (pump alone doesn't wait in a live binding).
Future<void> _waitFor(
  WidgetTester tester,
  bool Function() done, {
  int seconds = 30,
}) async {
  for (var i = 0; i < seconds * 10 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'timed out');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // JS numbers arrive as doubles from WKWebView: pdf.js results are read as num.
  // Each engine: the OS renderer where it supports passwords and search, and
  // pdf.js (always used for these before Android 15).
  for (final pdfJs in [false, true]) {
    final engine = pdfJs ? 'pdf.js' : 'OS renderer';
    group(engine, () {
      setUp(() => DocumentRenderer.debugForcePdfJs = pdfJs);
      tearDown(() => DocumentRenderer.debugForcePdfJs = false);

      testWidgets('protected PDF: required, incorrect, then rendered', (
        _,
      ) async {
        final file = await _sample('sample_protected.pdf');
        await expectLater(
          DocumentRenderer.renderPdf(file, width: 300),
          throwsA(
            isA<DocumentPasswordException>().having(
              (e) => e.incorrect,
              'incorrect',
              false,
            ),
          ),
        );
        await expectLater(
          DocumentRenderer.renderPdf(file, width: 300, password: 'nope'),
          throwsA(
            isA<DocumentPasswordException>().having(
              (e) => e.incorrect,
              'incorrect',
              true,
            ),
          ),
        );
        final rendered = await DocumentRenderer.renderPdf(
          file,
          width: 300,
          password: 'secret',
        );
        expect(rendered!.pages, isNotEmpty);
        expect(rendered.aspectRatios.first, greaterThan(1)); // portrait
      });

      testWidgets('searches PDF text with match case and whole word', (
        _,
      ) async {
        final file = await _sample('sample.pdf');
        final hits = await DocumentRenderer.searchPdf(file, 'engineer');
        expect(hits!.matches, isNotEmpty);
        for (final m in hits.matches) {
          for (final r in m.rects) {
            expect(
              r.left >= 0 && r.right <= 1 && r.left < r.right,
              isTrue,
              reason: '$r',
            );
            expect(
              r.top >= 0 && r.bottom <= 1 && r.top < r.bottom,
              isTrue,
              reason: '$r',
            );
          }
        }
        final exact = await DocumentRenderer.searchPdf(
          file,
          'engineer',
          caseSensitive: true,
        );
        expect(exact!.matches, isEmpty);
        final part = await DocumentRenderer.searchPdf(
          file,
          'engine',
          wholeWord: true,
        );
        expect(part!.matches, isEmpty);
        final protected = await DocumentRenderer.searchPdf(
          await _sample('sample_protected.pdf'),
          'Engineer',
          password: 'secret',
        );
        expect(protected!.matches.length, hits.matches.length);
      });

      testWidgets('preview: password prompt, then search highlights', (
        tester,
      ) async {
        final controller = DocumentPreviewController();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DocumentPreview(
                file: _sample('sample_protected.pdf'),
                controller: controller,
              ),
            ),
          ),
        );
        await _waitFor(
          tester,
          () => find.text('Password required').evaluate().isNotEmpty,
        );
        await tester.enterText(find.byType(TextField), 'secret');
        await tester.testTextInput.receiveAction(
          TextInputAction.go,
        ); // keyboard action
        await _waitFor(tester, () => controller.canSearch);
        await tester.runAsync(() => controller.search('Engineer'));
        await _waitFor(tester, () => !controller.isSearching);
        expect(controller.matchCount, greaterThan(0));
        expect(controller.currentMatch, 0);
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
    });
  }

  // The bundled page: word processors (DOM marks), sheets (cells), slides
  // (pptx-renderer's search).
  const queries = {
    'sample.docx': 'Engineer',
    'sample.docm': 'Engineer',
    'sample.rtf': 'Engineer',
    'sample.xlsx': 'Engineer',
    'sample.xlsm': 'Engineer',
    'sample.xls': 'Engineer',
    'sample.csv': 'Engineer',
    'sample.tsv': 'Engineer',
    'sample.pptx': 'Quarterly',
    'sample.pptm': 'Quarterly',
  };
  for (final MapEntry(key: name, value: query) in queries.entries) {
    testWidgets('searches $name', (tester) async {
      final controller = DocumentPreviewController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DocumentPreview(file: _sample(name), controller: controller),
          ),
        ),
      );
      await _waitFor(tester, () => controller.canSearch);
      await tester.runAsync(() => controller.search(query));
      await _waitFor(tester, () => !controller.isSearching);
      expect(controller.matchCount, greaterThan(0), reason: '$query in $name');
      final count = controller.matchCount;
      await tester.runAsync(controller.next);
      expect(controller.currentMatch, count > 1 ? 1 : 0);

      await tester.runAsync(
        () => controller.search(query.toLowerCase(), caseSensitive: true),
      );
      await _waitFor(tester, () => !controller.isSearching);
      expect(controller.matchCount, lessThan(count), reason: 'match case');

      await tester.runAsync(
        () => controller.search('zzqqxx-not-there', caseSensitive: false),
      );
      await _waitFor(tester, () => !controller.isSearching);
      expect(controller.matchCount, 0);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
  }
}
