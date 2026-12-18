// On a device or simulator: flutter test integration_test/pdf_pages_test.dart
// PDFs mixing page sizes, through the OS renderer and pdf.js.
import 'dart:convert';
import 'dart:io';

import 'package:document_preview/document_preview.dart';
// ignore: implementation_imports
import 'package:document_preview/src/pdf_source.dart' show PdfSource;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// A PDF with one blank page per (width, height) in points.
Future<File> _pdf(String name, List<(int, int)> sizes) async {
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [${[for (var i = 0; i < sizes.length; i++) '${i + 3} 0 R'].join(' ')}] '
        '/Count ${sizes.length} >>',
    for (final (w, h) in sizes)
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $w $h] >>',
  ];
  final pdf = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(pdf.length);
    pdf.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = pdf.length;
  pdf.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    pdf.write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  pdf.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF',
  );
  // create: macOS's temp folder may not exist yet.
  final file = await File(
    '${(await getTemporaryDirectory()).path}/$name',
  ).create(recursive: true);
  return file.writeAsBytes(latin1.encode(pdf.toString()));
}

/// A file from test/fixtures (bundled through example/assets/fixtures).
Future<File> _fixture(String name) async {
  final data = await rootBundle.load('assets/fixtures/$name');
  final file = await File(
    '${(await getTemporaryDirectory()).path}/$name',
  ).create(recursive: true);
  return file.writeAsBytes(data.buffer.asUint8List());
}

Future<void> _waitFor(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'timed out');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Four portrait pages (the first batch), then landscape ones.
  const portrait = (612, 792), landscape = (792, 612);
  final sizes = [for (var i = 0; i < 8; i++) i < 4 ? portrait : landscape];

  for (final pdfJs in [false, true]) {
    group(pdfJs ? 'pdf.js' : 'OS renderer', () {
      setUp(() => DocumentRenderer.debugForcePdfJs = pdfJs);
      tearDown(() => DocumentRenderer.debugForcePdfJs = false);

      testWidgets('renderPdf reports each page its own shape', (_) async {
        final file = await _pdf('mixed_render.pdf', sizes);
        final later = await DocumentRenderer.renderPdf(
          file,
          width: 200,
          firstPage: 3,
          maxPages: 2,
        );
        expect(later!.aspectRatios[0], closeTo(792 / 612, 0.01));
        expect(later.aspectRatios[1], closeTo(612 / 792, 0.01));
      });

      testWidgets(
        'pageSizes gives every page its shape, through an open session',
        (_) async {
          final file = await _pdf('mixed_sizes.pdf', sizes);
          final (source, pages) = (await PdfSource.open(
            file,
            width: 100,
            maxPages: 1,
          ))!;
          expect(pages.pageCount, 8);
          final ratios = await source.pageSizes();
          expect(ratios, hasLength(8));
          for (var i = 0; i < 8; i++) {
            expect(
              ratios![i],
              closeTo(i < 4 ? 792 / 612 : 612 / 792, 0.01),
              reason: 'page $i',
            );
          }
          // A later batch from the same (still open) document.
          final later = await source.render(6, 2, 100);
          expect(later!.aspectRatios, [
            closeTo(612 / 792, 0.01),
            closeTo(612 / 792, 0.01),
          ]);
          await source.dispose();
          expect(await source.render(0, 1, 100), isNull, reason: 'closed');
        },
      );

      for (final (name, count) in [
        ('short_2pages.pdf', 2),
        ('pages1619_small.pdf', 1619),
      ]) {
        testWidgets('$name reports $count pages', (_) async {
          final file = await _fixture(name);
          final first = await DocumentRenderer.renderPdf(
            file,
            width: 100,
            maxPages: 1,
          );
          expect(first!.pageCount, count);
          // The last page renders too, not just the first batch.
          final last = await DocumentRenderer.renderPdf(
            file,
            width: 100,
            firstPage: count - 1,
            maxPages: 1,
          );
          expect(last!.pages, hasLength(1));
          expect(last.pageCount, count);
        });
      }

      testWidgets('the page badge follows mixed-size pages to the end', (
        tester,
      ) async {
        final file = await _pdf('mixed_preview.pdf', sizes);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: DocumentPreview(file: Future.value(file))),
          ),
        );
        await _waitFor(
          tester,
          () => find.text('PAGE 1 OF 8').evaluate().isNotEmpty,
        );
        for (
          var i = 0;
          i < 30 && find.text('PAGE 8 OF 8').evaluate().isEmpty;
          i++
        ) {
          await tester.drag(find.byType(ListView), const Offset(0, -400));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 150)),
          );
          await tester.pump();
        }
        expect(find.text('PAGE 8 OF 8'), findsOneWidget);
      });
    });
  }
}
