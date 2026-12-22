import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:document_preview/document_preview.dart';
import 'package:document_preview/src/preview.dart' show PdfMatchPainter, highlightedRuns, cssColor;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// 1x1 PNG: stands in for rendered page JPEGs.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

const _channel = MethodChannel('document_preview');

/// The native side, faked: a 3-page PDF protected by "secret", with "needle" on
/// pages 0 and 2.
class FakeNative {
  final calls = <MethodCall>[];
  bool protected = true;
  int pageCount = 3;

  /// Each page's height / width.
  List<double> Function() ratios = () => List.filled(3, 1.4);

  /// When set, renders after the first batch wait for it.
  Completer<void>? laterBatches;

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    final args = (call.arguments as Map?) ?? const {};
    void checkPassword() {
      if (!protected || args['password'] == 'secret') return;
      throw PlatformException(
        code: args['password'] == null ? 'PASSWORD_REQUIRED' : 'PASSWORD_INCORRECT',
      );
    }

    switch (call.method) {
      case 'capabilities':
        return {'password': true, 'search': true};
      case 'renderPdf':
        checkPassword();
        final first = args['firstPage'] as int;
        if (first > 0) await laterBatches?.future;
        final count = (pageCount - first).clamp(0, args['maxPages'] as int);
        return {
          'pageCount': pageCount,
          'pages': [for (var i = 0; i < count; i++) _png],
          'aspectRatios': ratios().sublist(first, first + count),
        };
      case 'pageSizes':
        checkPassword();
        return {'pageCount': pageCount, 'aspectRatios': ratios()};
      case 'closePdf':
        return null;
      case 'searchPdf':
        checkPassword();
        if ((args['query'] as String).toLowerCase() != 'needle') {
          return {'pageCount': 3, 'matches': <Object>[]};
        }
        final first = args['firstPage'] as int;
        final end = first + (args['maxPages'] as int);
        return {
          'pageCount': 3,
          'matches': [
            for (final page in [0, 2])
              if (page >= first && page < end)
                {
                  'page': page,
                  'rects': [0.1, 0.2, 0.3, 0.25],
                },
          ],
        };
    }
    return null;
  }
}

late FakeNative native;
late File pdf;

Widget _app(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme,
  home: Scaffold(body: SizedBox(width: 400, height: 700, child: child)),
);

/// Pumps until [finder] shows, letting real file IO complete in between.
Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('never found $finder');
}

void main() {
  setUpAll(() {
    pdf = File('example/assets/sample.pdf'); // only its %PDF- header is read; pages are faked
  });

  setUp(() {
    native = FakeNative();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      native.handle,
    );
  });

  testWidgets('bytes: drawn by the OS renderer from a temp file, removed on dispose', (
    tester,
  ) async {
    native.protected = false;
    await tester.pumpWidget(
      _app(DocumentPreview(bytes: Future.value(pdf.readAsBytesSync()), fileName: 'report.pdf')),
    );
    await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
    final path =
        native.calls.firstWhere((c) => c.method == 'renderPdf').arguments['path'] as String;
    expect(path, endsWith('/report.pdf'));
    expect(File(path).existsSync(), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    expect(File(path).existsSync(), isFalse);
  });

  testWidgets('a new file or bytes reloads the preview; a rebuild with the same one does not', (
    tester,
  ) async {
    native.protected = false;
    final first = Future.value(pdf.readAsBytesSync());
    Widget preview(Future<Uint8List?> bytes, {Color? accent}) =>
        _app(DocumentPreview(bytes: bytes, fileName: 'a.pdf', accentColor: accent));
    await tester.pumpWidget(preview(first));
    await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
    final opened = native.calls.length;

    await tester.pumpWidget(preview(first, accent: Colors.red)); // same document
    await tester.pump();
    expect(find.text('PAGE 1 OF 3'), findsOneWidget);
    expect(find.text('Generating preview...'), findsNothing);
    expect(native.calls.length, opened);

    await tester.pumpWidget(preview(Future.value(null))); // another one
    await _pumpUntil(tester, find.text('Preview not available'));
    expect(find.text('PAGE 1 OF 3'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  });

  group('password', () {
    testWidgets('asks, rejects a wrong password, opens with the right one', (tester) async {
      var done = 0;
      await tester.pumpWidget(
        _app(DocumentPreview(file: Future.value(pdf), onLoadingDone: () => done++)),
      );
      await _pumpUntil(tester, find.text('Password required'));
      expect(done, 1);
      expect(find.text('Incorrect password. Try again.'), findsNothing);

      await tester.enterText(find.byType(TextField), 'wrong');
      await tester.pumpAndSettle(); // the arrow animates in
      await tester.tap(find.byTooltip('Open'));
      await _pumpUntil(tester, find.text('Incorrect password. Try again.'));

      await tester.enterText(find.byType(TextField), 'secret');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
      expect(find.text('Password required'), findsNothing);
      expect(done, 1, reason: 'reported once');
      expect(
        native.calls
            .where((c) => c.method == 'renderPdf')
            .map((c) => c.arguments['password'])
            .take(3),
        [null, 'wrong', 'secret'],
      );
    });

    testWidgets('an empty password is not submitted', (tester) async {
      await tester.pumpWidget(_app(DocumentPreview(file: Future.value(pdf))));
      await _pumpUntil(tester, find.text('Password required'));
      final renders = native.calls.length;
      expect(find.byTooltip('Open'), findsNothing, reason: 'arrow only once typed');
      await tester.enterText(find.byType(TextField), 'x');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Open'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Open'), findsNothing, reason: 'hidden again when cleared');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      expect(native.calls.length, renders);
      expect(find.text('Password required'), findsOneWidget);
    });

    testWidgets('the password field can be revealed', (tester) async {
      await tester.pumpWidget(_app(DocumentPreview(file: Future.value(pdf))));
      await _pumpUntil(tester, find.text('Password required'));
      bool obscured() => tester.widget<EditableText>(find.byType(EditableText)).obscureText;
      expect(obscured(), isTrue);
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pump();
      expect(obscured(), isFalse);
    });

    testWidgets('a given password opens straight away', (tester) async {
      await tester.pumpWidget(_app(DocumentPreview(file: Future.value(pdf), password: 'secret')));
      await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
    });

    testWidgets('passwordBuilder replaces the prompt', (tester) async {
      DocumentPasswordRequest? request;
      await tester.pumpWidget(
        _app(
          DocumentPreview(
            file: Future.value(pdf),
            password: 'wrong',
            passwordBuilder: (_, r) {
              request = r;
              return const Text('custom prompt');
            },
          ),
        ),
      );
      await _pumpUntil(tester, find.text('custom prompt'));
      expect(request!.incorrect, isTrue);
      expect(find.byType(TextField), findsNothing);
      request!.submit('secret');
      await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
    });

    testWidgets('texts are customisable', (tester) async {
      await tester.pumpWidget(
        _app(
          DocumentPreview(
            file: Future.value(pdf),
            passwordTitle: 'Geschützt',
            passwordMessage: 'Passwort eingeben',
            passwordHint: 'Passwort',
            passwordSubmitLabel: 'Öffnen',
          ),
        ),
      );
      await _pumpUntil(tester, find.text('Geschützt'));
      expect(find.text('Passwort eingeben'), findsOneWidget);
      expect(find.text('Passwort'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'x');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Öffnen'), findsOneWidget, reason: 'the arrow button');
    });

    testWidgets('the prompt follows DocumentPreviewTheme and passwordIcon', (tester) async {
      final buttonStyle = IconButton.styleFrom(backgroundColor: Colors.green);
      await tester.pumpWidget(
        _app(
          DocumentPreview(file: Future.value(pdf), passwordIcon: const Icon(Icons.key)),
          theme: ThemeData(
            extensions: [
              DocumentPreviewTheme(
                iconBackgroundColor: Colors.red,
                passwordFieldDecoration: const InputDecoration(
                  filled: true,
                  fillColor: Colors.amber,
                ),
                passwordButtonStyle: buttonStyle,
                titleStyle: const TextStyle(color: Colors.purple),
              ),
            ],
          ),
        ),
      );
      await _pumpUntil(tester, find.text('Password required'));
      expect(find.byIcon(Icons.key), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline), findsNothing);
      final decoration = tester.widget<TextField>(find.byType(TextField)).decoration!;
      expect(decoration.fillColor, Colors.amber);
      expect(decoration.labelText, 'Password', reason: 'label still added');
      expect(decoration.suffixIcon, isNotNull);
      await tester.enterText(find.byType(TextField), 'x');
      await tester.pumpAndSettle();
      final submit = find.ancestor(
        of: find.byIcon(Icons.arrow_forward),
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(submit).style, buttonStyle);
      expect(tester.widget<Text>(find.text('Password required')).style!.color, Colors.purple);
    });

    testWidgets('icon background follows the theme', (tester) async {
      await tester.pumpWidget(
        _app(
          DocumentPreview(file: Future.value(null)),
          theme: ThemeData(
            extensions: const [DocumentPreviewTheme(iconBackgroundColor: Colors.red)],
          ),
        ),
      );
      await _pumpUntil(tester, find.text('Preview not available'));
      final circle = tester.widget<Container>(
        find
            .ancestor(of: find.byIcon(Icons.description_outlined), matching: find.byType(Container))
            .first,
      );
      expect((circle.decoration! as BoxDecoration).color, Colors.red);
    });

    test('renderPdf and searchPdf throw DocumentPasswordException', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await expectLater(
        DocumentRenderer.renderPdf(pdf, width: 100),
        throwsA(isA<DocumentPasswordException>().having((e) => e.incorrect, 'incorrect', false)),
      );
      await expectLater(
        DocumentRenderer.searchPdf(pdf, 'needle', password: 'x'),
        throwsA(isA<DocumentPasswordException>().having((e) => e.incorrect, 'incorrect', true)),
      );
      final result = await DocumentRenderer.searchPdf(pdf, 'needle', password: 'secret');
      expect(result!.matches.map((m) => m.page), [0, 2]);
      expect(result.matches.first.rects.single, const Rect.fromLTRB(0.1, 0.2, 0.3, 0.25));
    });

    testWidgets('DocumentThumbnail shows the fallback without the password', (tester) async {
      await tester.pumpWidget(
        _app(DocumentThumbnail(load: () async => pdf, fallback: const Text('fallback'))),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(find.text('fallback'), findsOneWidget);
      await tester.pumpWidget(
        _app(
          DocumentThumbnail(
            key: const ValueKey('with password'),
            load: () async => pdf,
            password: 'secret',
            fallback: const Text('fallback'),
          ),
        ),
      );
      await _pumpUntil(tester, find.byType(Image));
    });
  });

  group('builders', () {
    testWidgets('loadingBuilder, pageIndicatorBuilder', (tester) async {
      native.protected = false;
      await tester.pumpWidget(
        _app(
          DocumentPreview(
            file: Future.value(pdf),
            loadingBuilder: (_) => const Text('loading…'),
            pageIndicatorBuilder: (_, page, count) => Text('$page/$count'),
          ),
        ),
      );
      expect(find.text('loading…'), findsOneWidget);
      expect(find.text('Generating preview...'), findsNothing);
      await _pumpUntil(tester, find.text('1/3'));
      expect(find.text('loading…'), findsNothing);
    });

    testWidgets('unavailableBuilder and unavailableIcon', (tester) async {
      await tester.pumpWidget(
        _app(
          DocumentPreview(
            file: Future.value(null),
            unavailableBuilder: (_) => const Text('nothing here'),
          ),
        ),
      );
      await _pumpUntil(tester, find.text('nothing here'));
      await tester.pumpWidget(
        _app(
          DocumentPreview(
            key: const ValueKey(2),
            file: Future.value(null),
            unavailableIcon: const Icon(Icons.block),
          ),
        ),
      );
      await _pumpUntil(tester, find.byIcon(Icons.block));
      expect(find.text('Preview not available'), findsOneWidget);
    });
  });

  group('theme', () {
    testWidgets('defaults follow the app colour scheme, light and dark', (tester) async {
      for (final brightness in Brightness.values) {
        final theme = ThemeData(colorSchemeSeed: Colors.teal, brightness: brightness);
        late DocumentPreviewTheme resolved;
        await tester.pumpWidget(
          _app(
            Builder(
              builder: (context) {
                resolved = DocumentPreviewTheme.of(context);
                return const SizedBox();
              },
            ),
            theme: theme,
          ),
        );
        await tester.pumpAndSettle(); // MaterialApp animates theme changes
        expect(resolved.backgroundColor, theme.colorScheme.surfaceContainerLow);
        expect(resolved.progressColor, theme.colorScheme.primary);
        expect(resolved.titleStyle!.color, theme.colorScheme.onSurface);
        expect(
          resolved.pageIndicatorColor,
          theme.colorScheme.inverseSurface.withValues(alpha: 0.8),
        );
      }
    });

    testWidgets('an app extension overrides only what it sets', (tester) async {
      final theme = ThemeData(
        extensions: const [DocumentPreviewTheme(backgroundColor: Colors.black, borderRadius: 0)],
      );
      native.protected = false;
      await tester.pumpWidget(_app(DocumentPreview(file: Future.value(pdf)), theme: theme));
      final box = tester.widget<ColoredBox>(
        find.descendant(of: find.byType(DocumentPreview), matching: find.byType(ColoredBox)).first,
      );
      expect(box.color, Colors.black);
      final clip = tester.widget<ClipRRect>(
        find.descendant(of: find.byType(DocumentPreview), matching: find.byType(ClipRRect)).first,
      );
      expect(clip.borderRadius, BorderRadius.zero);
      final spinner = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(spinner.color, theme.colorScheme.primary, reason: 'unset fields keep defaults');
      await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
    });

    testWidgets('accentColor wins over the theme', (tester) async {
      await tester.pumpWidget(
        _app(DocumentPreview(file: Completer<File?>().future, accentColor: Colors.pink)),
      );
      expect(
        tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator)).color,
        Colors.pink,
      );
    });

    test('copyWith, lerp, equality', () {
      const a = DocumentPreviewTheme(borderRadius: 0, highlightColor: Color(0xFF000000));
      const b = DocumentPreviewTheme(borderRadius: 10, highlightColor: Color(0xFFFFFFFF));
      expect(a.copyWith(borderRadius: 10).borderRadius, 10);
      expect(a.copyWith(borderRadius: 10).highlightColor, a.highlightColor);
      final mid = a.lerp(b, 0.5);
      expect(mid.borderRadius, 5);
      expect(mid.highlightColor, Color.lerp(a.highlightColor, b.highlightColor, 0.5));
      expect(a, const DocumentPreviewTheme(borderRadius: 0, highlightColor: Color(0xFF000000)));
      expect(
        a.hashCode,
        const DocumentPreviewTheme(borderRadius: 0, highlightColor: Color(0xFF000000)).hashCode,
      );
      expect(a == b, isFalse);
    });

    test('cssColor', () {
      expect(cssColor(const Color(0x80FF0010)), 'rgba(255, 0, 16, 0.502)');
    });
  });

  group('search', () {
    testWidgets('PDF: counts, highlights, steps with wrap-around, clears', (tester) async {
      native.protected = false;
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(DocumentPreview(file: Future.value(pdf), controller: controller)),
      );
      expect(controller.canSearch, isFalse);
      await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
      expect(controller.canSearch, isTrue);

      await tester.runAsync(() => controller.search('NEEDLE'));
      await tester.pump();
      expect(controller.matchCount, 2);
      expect(controller.currentMatch, 0);
      expect(controller.isSearching, isFalse);
      final painter = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<PdfMatchPainter>()
          .first;
      expect(painter.matches.single.page, 0);
      expect(painter.current, painter.matches.single);

      await controller.next();
      expect(controller.currentMatch, 1);
      await controller.next();
      expect(controller.currentMatch, 0, reason: 'wraps forward');
      await controller.previous();
      expect(controller.currentMatch, 1, reason: 'wraps back');

      final search = native.calls.lastWhere((c) => c.method == 'searchPdf');
      expect(search.arguments['caseSensitive'], isFalse);
      await tester.runAsync(
        () => controller.search('needle', caseSensitive: true, wholeWord: true),
      );
      expect(
        native.calls.lastWhere((c) => c.method == 'searchPdf').arguments,
        containsPair('wholeWord', true),
      );
      expect(controller.caseSensitive, isTrue);

      controller.clear();
      await tester.pump();
      expect(controller.matchCount, 0);
      expect(controller.currentMatch, -1);
      expect(
        tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((p) => p.painter)
            .whereType<PdfMatchPainter>(),
        isEmpty,
      );
    });

    testWidgets('a query set before loading runs once the document opens', (tester) async {
      native.protected = false;
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      await controller.search('needle');
      expect(controller.matchCount, 0);
      await tester.pumpWidget(
        _app(DocumentPreview(file: Future.value(pdf), controller: controller)),
      );
      for (var i = 0; i < 100 && controller.matchCount == 0; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(controller.matchCount, 2);
    });

    testWidgets('no matches; nothing to step through', (tester) async {
      native.protected = false;
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(DocumentPreview(file: Future.value(pdf), controller: controller)),
      );
      await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
      await tester.runAsync(() => controller.search('hay'));
      expect(controller.matchCount, 0);
      await controller.next();
      expect(controller.currentMatch, -1);
    });

    testWidgets('text-only page (legacy PPT off iOS): highlights and counts', (tester) async {
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          DocumentPreview(
            file: Future.value(File('example/assets/sample.ppt')),
            controller: controller,
          ),
        ),
      );
      await _pumpUntil(tester, find.textContaining('Text-only preview'));
      await tester.runAsync(() => controller.search('page'));
      await tester.pump();
      expect(controller.matchCount, greaterThanOrEqualTo(3));
      final theme = DocumentPreviewTheme.of(tester.element(find.byType(DocumentPreview)));
      final spans = <TextSpan>[];
      for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
        rich.text.visitChildren((span) {
          if (span is TextSpan) spans.add(span);
          return true;
        });
      }
      final current = spans.where((s) => s.style?.backgroundColor == theme.currentHighlightColor);
      final others = spans.where((s) => s.style?.backgroundColor == theme.highlightColor);
      expect(current.map((s) => s.text!.toLowerCase()), ['page']);
      expect(others.length, controller.matchCount - 1);
      await controller.next();
      await tester.pumpAndSettle();
      expect(controller.currentMatch, 1);
    });

    testWidgets('text-only page is lazy; far matches scroll into view; thumb draggable', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(300, 160);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          DocumentPreview(
            file: Future.value(File('example/assets/sample.ppt')),
            controller: controller,
          ),
        ),
      );
      await _pumpUntil(tester, find.textContaining('Text-only preview'));
      // Only what's on screen is laid out, and the thumb has a controller to drag with.
      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(tester.widget<RawScrollbar>(find.byType(RawScrollbar)).controller, isNotNull);
      await tester.runAsync(() => controller.search('page'));
      await tester.pump();
      final last = controller.matchCount - 1;
      final shown = tester.runAsync(() => controller.previous()); // wraps to the last match
      await tester.pumpAndSettle();
      await shown;
      expect(controller.currentMatch, last);
      final theme = DocumentPreviewTheme.of(tester.element(find.byType(DocumentPreview)));
      final current = find.byWidgetPredicate((w) {
        var found = false;
        if (w is RichText) {
          w.text.visitChildren((span) {
            found |= span is TextSpan && span.style?.backgroundColor == theme.currentHighlightColor;
            return !found;
          });
        }
        return found;
      });
      expect(current, findsOneWidget);
      final view = tester.getRect(find.byType(CustomScrollView));
      expect(view.overlaps(tester.getRect(current)), isTrue);
    });

    testWidgets('a second preview with the same controller takes it over; dispose detaches', (
      tester,
    ) async {
      native.protected = false;
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(DocumentPreview(file: Future.value(pdf), controller: controller)),
      );
      await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
      expect(controller.canSearch, isTrue);
      await tester.pumpWidget(_app(const SizedBox()));
      expect(controller.canSearch, isFalse);
    });
  });

  group('pages', () {
    testWidgets('page batches share one native session, closed with the preview', (tester) async {
      native
        ..protected = false
        ..pageCount = 10
        ..ratios = (() => List.filled(10, 0.2)); // short pages: all 10 on screen, 3 batches
      await tester.pumpWidget(_app(DocumentPreview(file: Future.value(pdf))));
      await _pumpUntil(tester, find.text('PAGE 1 OF 10'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      final renders = native.calls.where((c) => c.method == 'renderPdf').toList();
      expect(renders.length, greaterThanOrEqualTo(2), reason: 'more than one batch');
      final session = (renders.first.arguments as Map)['session'] as int;
      for (final c in native.calls.where((c) => c.method != 'capabilities')) {
        expect((c.arguments as Map)['session'], session, reason: c.method);
      }
      expect(native.calls.where((c) => c.method == 'closePdf'), isEmpty);

      await tester.pumpWidget(_app(const SizedBox()));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      final close = native.calls.where((c) => c.method == 'closePdf').single;
      expect((close.arguments as Map)['session'], session);
    });

    testWidgets('pages not yet drawn take their own size, not the first page\'s', (tester) async {
      // Four short pages, then tall ones; batches after the first are held back.
      native
        ..protected = false
        ..pageCount = 8
        ..ratios = (() => [for (var i = 0; i < 8; i++) i < 4 ? 0.25 : 2.0])
        ..laterBatches = Completer<void>();
      await tester.pumpWidget(_app(DocumentPreview(file: Future.value(pdf))));
      await _pumpUntil(tester, find.text('PAGE 1 OF 8'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(native.calls.where((c) => c.method == 'pageSizes'), hasLength(1));
      final pages = tester
          .widgetList<AspectRatio>(
            find.descendant(of: find.byType(ListView), matching: find.byType(AspectRatio)),
          )
          .map((a) => a.aspectRatio)
          .toList();
      expect(pages.length, greaterThan(4), reason: 'page 5 is built, not yet drawn');
      expect(pages.take(4), everyElement(closeTo(4.0, 1e-9)), reason: 'short: 1 / 0.25');
      expect(pages[4], closeTo(0.5, 1e-9), reason: 'tall page 5 at its own size: 1 / 2.0');
      native.laterBatches!.complete();
    });

    testWidgets('controller: page count, jump, notifications, onPageChanged', (tester) async {
      native
        ..protected = false
        ..pageCount = 10
        ..ratios = (() => List.filled(10, 1.4));
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      final changes = <(int, int)>[];
      var notified = 0;
      controller.addListener(() => notified++);
      await tester.pumpWidget(
        _app(
          DocumentPreview(
            file: Future.value(pdf),
            controller: controller,
            onPageChanged: (page, count) => changes.add((page, count)),
          ),
        ),
      );
      expect((controller.currentPage, controller.pageCount), (0, 0), reason: 'loading');
      await _pumpUntil(tester, find.text('PAGE 1 OF 10'));
      expect((controller.currentPage, controller.pageCount), (1, 10));
      expect(changes, [(1, 10)]);

      notified = 0;
      await controller.jumpToPage(6, animate: false);
      await tester.pump();
      expect(controller.currentPage, 6);
      expect(find.text('PAGE 6 OF 10'), findsOneWidget);
      expect(changes.last, (6, 10));
      expect(notified, greaterThan(0));

      final animated = controller.jumpToPage(2);
      await tester.pumpAndSettle();
      await animated;
      expect(controller.currentPage, 2);

      await controller.jumpToPage(99, animate: false); // clamped
      await tester.pump();
      expect(controller.currentPage, 10);
      await controller.jumpToPage(-3, animate: false);
      await tester.pump();
      expect(controller.currentPage, 1);
      expect(changes.map((c) => c.$1), containsAllInOrder([1, 6, 2, 10, 1]));
    });

    testWidgets('controller: zoom in and out within 1x to 5x, reset', (tester) async {
      native.protected = false;
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(DocumentPreview(file: Future.value(pdf), controller: controller)),
      );
      await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
      double scale() => tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value
          .getMaxScaleOnAxis();
      await controller.zoomOut();
      expect(scale(), 1, reason: 'not below fit');
      await controller.zoomIn();
      expect(scale(), closeTo(1.25, 1e-9));
      final matrix = tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value;
      // Zoomed around the middle of the preview: it moves by 0.25 of half its size.
      final size = tester.getSize(find.byType(DocumentPreview));
      expect(matrix.getTranslation().x, closeTo(-size.width / 8, 1e-9));
      expect(matrix.getTranslation().y, closeTo(-size.height / 8, 1e-9));
      for (var i = 0; i < 20; i++) {
        await controller.zoomIn();
      }
      expect(scale(), closeTo(5, 1e-9), reason: 'capped');
      await controller.zoomOut();
      expect(scale(), closeTo(4, 1e-9));
      await controller.resetZoom();
      expect(scale(), 1);
    });

    test('currentDocumentPage follows pages of different heights', () {
      // Pages 100, 600, 100 high; 10 gaps and padding. Page 2 spans 120..720.
      int page(double offset) => currentDocumentPage(
        offset: offset,
        viewport: 200,
        contentExtent: 840, // 10 + 100 + 10 + 600 + 10 + 100 + 10
        pageCount: 3,
        padding: 10,
        gap: 10,
        pageHeights: const [100, 600, 100],
      );
      expect(page(0), 1); // middle at 100
      expect(page(50), 2); // middle at 150
      expect(page(600), 2); // middle at 700
      expect(page(640), 3); // middle at 740
      expect(page(-500), 1);
      expect(page(9000), 3);
      // Last pages too short to reach the middle: the end still shows the last one.
      int short(double offset) => currentDocumentPage(
        offset: offset,
        viewport: 400,
        contentExtent: 840,
        pageCount: 3,
        padding: 10,
        gap: 10,
        pageHeights: const [600, 100, 100],
      );
      expect(short(300), 1); // middle at 500, inside page 1 (10..610)
      expect(short(420), 2); // middle at 620
      expect(short(440), 3); // the end (840 - 400)
    });
  });

  group('DocumentSearchBar', () {
    testWidgets('typing searches; counter; arrows and Enter step; menu options; close', (
      tester,
    ) async {
      native.protected = false;
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      var closed = false;
      await tester.pumpWidget(
        _app(
          Column(
            children: [
              DocumentSearchBar(controller: controller, onClose: () => closed = true),
              Expanded(
                child: DocumentPreview(file: Future.value(pdf), controller: controller),
              ),
            ],
          ),
        ),
      );
      await _pumpUntil(tester, find.text('PAGE 1 OF 3'));
      expect(find.text('Find in document'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'needle');
      await tester.pump(const Duration(milliseconds: 300)); // debounce
      await _pumpUntil(tester, find.text('1/2'));
      // The query stays readable: the counter is outside the field.
      expect(tester.widget<TextField>(find.byType(TextField)).decoration!.suffixText, isNull);
      await tester.tap(find.byTooltip('Next match'));
      await tester.pump();
      expect(find.text('2/2'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous match'));
      await tester.pump();
      expect(find.text('1/2'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(find.text('2/2'), findsOneWidget, reason: 'Enter goes to the next match');

      await tester.tap(find.byTooltip('Search options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Whole words'));
      await _pumpUntil(tester, find.text('1/2'));
      expect(controller.wholeWord, isTrue);
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isTrue);

      await tester.enterText(find.byType(TextField), 'hay');
      await tester.pump(const Duration(milliseconds: 300));
      await _pumpUntil(tester, find.text('0/0'));
      final theme = Theme.of(tester.element(find.byType(DocumentSearchBar)));
      expect(tester.widget<Text>(find.text('0/0')).style!.color, theme.colorScheme.error);
      expect(find.text('hay'), findsOneWidget, reason: 'query still visible');
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.keyboard_arrow_down))
            .onPressed,
        isNull,
      );

      await tester.tap(find.byTooltip('Close search'));
      await tester.pump();
      expect(closed, isTrue);
      expect(controller.query, isEmpty);
    });

    testWidgets('fits a phone app bar without squeezing the query', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              automaticallyImplyLeading: false,
              title: DocumentSearchBar(controller: controller, onClose: () {}),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: 'no overflow');
      expect(tester.getSize(find.byType(TextField)).width, greaterThan(120));
    });

    testWidgets('disabled until the document is searchable; options can be hidden', (tester) async {
      final controller = DocumentPreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_app(DocumentSearchBar(controller: controller, showOptions: false)));
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      expect(find.byTooltip('Search options'), findsNothing);
    });
  });

  test('highlightedRuns splits runs at match edges, keeping bold', () {
    const h = Color(0xFF00FF00), c = Color(0xFFFF0000);
    final spans = highlightedRuns(
      const [('Hello wo', false), ('rld again', true)],
      const [(0, 6, 11), (1, 12, 17)], // "world" across runs, "again"
      current: 1,
      highlight: h,
      currentHighlight: c,
    );
    expect(
      [
        for (final s in spans)
          (s.text, s.style?.fontWeight == FontWeight.bold, s.style?.backgroundColor),
      ],
      [
        ('Hello ', false, null),
        ('wo', false, h),
        ('rld', true, h),
        (' ', true, null),
        ('again', true, c),
      ],
    );
  });
}
