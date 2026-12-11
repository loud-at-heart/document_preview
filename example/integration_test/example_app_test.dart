// The example app end to end on a device: home screen, bottom sheet (header, zoom
// hint, search, browsing), password flow, and full screen.
import 'dart:io';

import 'package:document_preview_example/main.dart' as app;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Pumps until [finder] matches (or [gone]: stops matching), up to 30 s.
Future<void> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  bool gone = false,
}) async {
  for (var i = 0; i < 300; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isEmpty == gone) return;
  }
  fail('timed out waiting for $finder${gone ? ' to go' : ''}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('home, bottom sheet, password and full screen', (tester) async {
    // First run: the zoom hint has not been seen.
    final marker = File(
      '${(await getApplicationSupportDirectory()).path}/pinch_hint_seen',
    );
    if (marker.existsSync()) marker.deleteSync();

    app.main();
    await pumpUntil(tester, find.text('Open in'));
    expect(find.text('Full screen'), findsOneWidget);

    // Bottom sheet mode, then the first PDF.
    await tester.tap(find.text('Bottom sheet'));
    await tester.pumpAndSettle();
    // Small screens (CI's emulator): the card can start below the fold.
    await tester.ensureVisible(find.text('sample.pdf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('sample.pdf'));
    await pumpUntil(tester, find.textContaining('PDF ·'));

    // Loaded: the first-time zoom hint, then search and zoom help in the header.
    await pumpUntil(tester, find.text('Pinch to zoom'));
    await tester.tap(find.text('Got it'));
    await pumpUntil(tester, find.text('Pinch to zoom'), gone: true);
    for (var i = 0; i < 20 && !marker.existsSync(); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(marker.existsSync(), isTrue);
    expect(find.byTooltip('Search in document'), findsOneWidget);
    expect(find.byTooltip('How to zoom'), findsOneWidget);
    expect(find.text('Use this file'), findsNothing);

    // The hint replays from its button.
    await tester.tap(find.byTooltip('How to zoom'));
    await pumpUntil(tester, find.text('Pinch to zoom'));
    await tester.tap(find.text('Got it'));
    await pumpUntil(tester, find.text('Pinch to zoom'), gone: true);

    // Search in the sheet finds the text.
    await tester.tap(find.byTooltip('Search in document'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Engineer');
    await pumpUntil(tester, find.text('1/1'));
    await tester.tap(find.byTooltip('Close search'));
    await tester.pumpAndSettle();

    // Next file: the protected PDF. Nothing to search or zoom on the prompt.
    await tester.tap(find.byTooltip('Next file'));
    await pumpUntil(tester, find.text('Password required'));
    expect(find.text('2 / 14'), findsOneWidget);
    expect(find.byTooltip('Search in document'), findsNothing);
    expect(find.byTooltip('How to zoom'), findsNothing);
    expect(find.text('Pinch to zoom'), findsNothing);

    // Unlocked: both appear.
    await tester.enterText(find.byType(TextField), 'secret');
    await tester.testTextInput.receiveAction(
      TextInputAction.go,
    ); // keyboard action
    await pumpUntil(tester, find.byTooltip('Search in document'));
    expect(find.byTooltip('How to zoom'), findsOneWidget);

    // Spreadsheets get the wrap chip; PDFs don't.
    expect(find.text('Wrap cells'), findsNothing);

    // Open full screen: sheet closes, the preview page opens (locked again: new view).
    await tester.tap(find.byTooltip('Open full screen'));
    await pumpUntil(tester, find.byTooltip('Back'));
    await pumpUntil(tester, find.text('Password required'));
    expect(find.byTooltip('Search'), findsNothing);
    await tester.enterText(find.byType(TextField), 'secret');
    await tester.testTextInput.receiveAction(
      TextInputAction.go,
    ); // keyboard action
    await pumpUntil(tester, find.byTooltip('Search'));

    await tester.tap(find.byTooltip('Back'));
    await pumpUntil(tester, find.byTooltip('Back'), gone: true);
    expect(find.text('sample.pdf'), findsOneWidget); // back on the gallery
  });
}
