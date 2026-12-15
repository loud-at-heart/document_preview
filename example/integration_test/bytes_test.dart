// Every format from bytes (DocumentPreview.bytes), the input web uses. On web it is
// the per-format smoke test (pdf.js, the bundled page in an iframe, the text reader):
//   chromedriver --port=4444 &
//   flutter drive -d chrome --driver=test_driver/integration_test.dart \
//     --target=integration_test/bytes_test.dart
// Elsewhere (flutter test integration_test/bytes_test.dart) the bytes go through a
// temp file to the OS renderers.
import 'package:document_preview/document_preview.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

Future<Uint8List> _bytes(String name) async =>
    (await rootBundle.load('assets/$name')).buffer.asUint8List();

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

  const queries = {
    'sample.pdf': 'Engineer',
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
    'sample.doc': 'Engineer',
    'sample.ppt': 'title',
  };
  for (final MapEntry(key: name, value: query) in queries.entries) {
    testWidgets('previews and searches $name', (tester) async {
      final controller = DocumentPreviewController();
      var done = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DocumentPreview(
              bytes: _bytes(name),
              fileName: name,
              controller: controller,
              onLoadingDone: () => done = true,
            ),
          ),
        ),
      );
      await _waitFor(tester, () => done);
      expect(find.text('Preview not available'), findsNothing);
      final legacy = name.endsWith('.doc') || name.endsWith('.ppt');
      // iOS opens DOC/PPT in WKWebView, which isn't searchable; elsewhere they are text.
      if (legacy && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        return;
      }
      if (legacy) {
        expect(find.textContaining('Text-only preview'), findsOneWidget);
      }
      await _waitFor(tester, () => controller.canSearch);
      await tester.runAsync(() => controller.search(query));
      await _waitFor(tester, () => !controller.isSearching);
      expect(controller.matchCount, greaterThan(0), reason: '$query in $name');
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
  }

  testWidgets(
    'protected PDF from bytes: wrong password, right one, then search',
    (tester) async {
      final controller = DocumentPreviewController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DocumentPreview(
              bytes: _bytes('sample_protected.pdf'),
              fileName: 'sample_protected.pdf',
              password: 'nope', // wrong: the prompt says so
              controller: controller,
            ),
          ),
        ),
      );
      await _waitFor(
        tester,
        () => find.text('Incorrect password. Try again.').evaluate().isNotEmpty,
      );
      await tester.enterText(find.byType(TextField), 'secret');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await _waitFor(tester, () => controller.canSearch);
      await tester.runAsync(() => controller.search('Engineer'));
      await _waitFor(tester, () => !controller.isSearching);
      expect(controller.matchCount, greaterThan(0));
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets('PDF thumbnail from bytes', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentThumbnail(
          loadBytes: () => _bytes('sample.pdf'),
          fileName: 'sample.pdf',
          fallback: const Text('fallback'),
        ),
      ),
    );
    await _waitFor(tester, () => find.byType(Image).evaluate().isNotEmpty);
  });
}
