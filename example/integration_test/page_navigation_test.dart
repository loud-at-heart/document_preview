// On a device or simulator: flutter test integration_test/page_navigation_test.dart
// DocumentPreviewController's pages and zoom on real renderers: PDF (OS renderer
// and pdf.js) and PPTX slides in the bundled page.
import 'dart:convert';
import 'dart:io';

import 'package:document_preview/document_preview.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

Future<File> _sample(String name) async {
  final data = await rootBundle.load('assets/$name');
  // A fresh macOS sandbox has no cache folder yet.
  return (File(
    '${(await getTemporaryDirectory()).path}/$name',
  )..createSync(recursive: true)).writeAsBytes(data.buffer.asUint8List());
}

/// A PDF of [pages] tall pages (200 x 400 pt), each saying "Page n".
Future<File> _pdf(int pages) async {
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [${[for (var i = 0; i < pages; i++) '${4 + 2 * i} 0 R'].join(' ')}] /Count $pages >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    for (var i = 0; i < pages; i++) ...[
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 400] /Contents ${5 + 2 * i} 0 R '
          '/Resources << /Font << /F1 3 0 R >> >> >>',
      () {
        final content = 'BT /F1 20 Tf 40 200 Td (Page ${i + 1}) Tj ET';
        return '<< /Length ${content.length} >>\nstream\n$content\nendstream';
      }(),
    ],
  ];
  final pdf = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (i, body) in objects.indexed) {
    offsets.add(pdf.length);
    pdf.write('${i + 1} 0 obj\n$body\nendobj\n');
  }
  final xref = pdf.length;
  pdf.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    pdf.write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  pdf.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF',
  );
  // A fresh macOS sandbox has no cache folder yet.
  return (File(
    '${(await getTemporaryDirectory()).path}/pages_$pages.pdf',
  )..createSync(recursive: true)).writeAsBytes(latin1.encode(pdf.toString()));
}

/// Real time passes (pump alone doesn't wait in a live binding).
Future<void> _waitFor(
  WidgetTester tester,
  bool Function() done, {
  int seconds = 30,
  String? reason,
}) async {
  for (var i = 0; i < seconds * 10 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
  expect(done(), isTrue, reason: reason ?? 'timed out');
  await tester.pump(); // draws what made it true
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final pdfJs in [false, true]) {
    testWidgets(
      'PDF (${pdfJs ? 'pdf.js' : 'OS renderer'}): jump, zoom, page changes',
      (tester) async {
        DocumentRenderer.debugForcePdfJs = pdfJs;
        addTearDown(() => DocumentRenderer.debugForcePdfJs = false);
        final controller = DocumentPreviewController();
        final changes = <int>[];
        final file = await _pdf(6);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DocumentPreview(
                file: Future.value(file),
                controller: controller,
                onPageChanged: (page, _) => changes.add(page),
              ),
            ),
          ),
        );
        await _waitFor(tester, () => controller.pageCount == 6);
        expect(controller.currentPage, 1);
        expect(find.text('PAGE 1 OF 6'), findsOneWidget);

        await tester.runAsync(() => controller.jumpToPage(4, animate: false));
        await _waitFor(tester, () => controller.currentPage == 4);
        expect(find.text('PAGE 4 OF 6'), findsOneWidget);
        // Animated: runs on pumped frames, so not awaited here.
        final animated = controller.jumpToPage(2);
        await _waitFor(tester, () => controller.currentPage == 2);
        await tester.pumpAndSettle();
        await animated;
        expect(changes, containsAllInOrder([1, 4, 2]));

        double scale() => tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value
            .getMaxScaleOnAxis();
        await tester.runAsync(controller.zoomIn);
        await tester.pump();
        expect(scale(), closeTo(1.25, 1e-6));
        await tester.runAsync(controller.resetZoom);
        await tester.pump();
        expect(scale(), 1);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );
  }

  testWidgets('PPTX: one page per slide, jump, zoom', (tester) async {
    final controller = DocumentPreviewController();
    final changes = <(int, int)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DocumentPreview(
            file: _sample('sample.pptx'),
            controller: controller,
            onPageChanged: (page, count) => changes.add((page, count)),
          ),
        ),
      ),
    );
    await _waitFor(tester, () => controller.pageCount == 2);
    expect(controller.currentPage, 1, reason: 'both slides fit: the first');
    expect(changes.first, (1, 2));

    // Zoomed in, the slides no longer fit: the jump scrolls to the second.
    // The macOS web view can't zoom, so both slides stay in view there.
    if (Platform.isMacOS) {
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      return;
    }
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(controller.zoomIn);
    }
    // Let the zoom finish first: on a slow simulator it can still be settling,
    // and moving the view as it does.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    await tester.runAsync(() => controller.jumpToPage(2, animate: false));
    await _waitFor(
      tester,
      () => controller.currentPage == 2,
      reason: '$changes',
    );
    await tester.runAsync(() => controller.jumpToPage(1, animate: false));
    await _waitFor(
      tester,
      () => controller.currentPage == 1,
      reason: '$changes',
    );
    await tester.runAsync(controller.resetZoom);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
