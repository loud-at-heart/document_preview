// The bytes input, on the VM and in Chrome (flutter test --platform chrome).
import 'dart:convert';
import 'dart:typed_data';

import 'package:document_preview/document_preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('never found $finder');
}

void main() {
  testWidgets('null bytes: unavailable', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: DocumentPreview(bytes: Future<Uint8List?>.value())),
    );
    await _pumpUntil(tester, find.text('Preview not available'));
  });

  testWidgets('bytes of an unknown format: unavailable', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentPreview(
          bytes: Future.value(Uint8List.fromList(utf8.encode('not a document'))),
          fileName: 'notes.bin',
        ),
      ),
    );
    await _pumpUntil(tester, find.text('Preview not available'));
  });

  testWidgets('thumbnail from bytes it cannot draw keeps the fallback', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentThumbnail(
          loadBytes: () async => Uint8List.fromList(utf8.encode('not a document')),
          fileName: 'notes.bin',
          fallback: const Text('fallback'),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    expect(find.text('fallback'), findsOneWidget);
  });

  test('a preview takes exactly one of file and bytes', () {
    expect(() => DocumentPreview(), throwsAssertionError);
    expect(() => DocumentThumbnail(fallback: const SizedBox()), throwsAssertionError);
  });
}
