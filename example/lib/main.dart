import 'dart:io';

import 'package:document_preview/document_preview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'samples_screen.dart';

/// Light or dark, switched from the home screen's app bar.
final _themeMode = ValueNotifier(ThemeMode.system);

void main() => runApp(
  ValueListenableBuilder(
    valueListenable: _themeMode,
    builder: (_, mode, _) => MaterialApp(
      title: 'document_preview',
      themeMode: mode,
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        brightness: Brightness.dark,
      ),
      home: SamplesScreen(
        load: _sampleFile,
        themeMode: _themeMode,
        openPreview: (context, name) => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => _PreviewScreen(name)),
        ),
      ),
    ),
  ),
);

/// Copies a bundled sample to a temp file: the plugin previews local files.
Future<File> _sampleFile(String name) async {
  final file = File('${(await getTemporaryDirectory()).path}/$name');
  final data = await rootBundle.load('assets/$name');
  return file.writeAsBytes(data.buffer.asUint8List());
}

class _PreviewScreen extends StatefulWidget {
  const _PreviewScreen(this.name);

  final String name;

  @override
  State<_PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<_PreviewScreen> {
  late final Future<File?> _file = _sampleFile(widget.name);
  final _search = DocumentPreviewController();
  bool _searching = false;
  bool _wrap = false;

  bool get _isSheet => const [
    DocumentType.xlsx,
    DocumentType.xls,
    DocumentType.csv,
  ].extensions.contains(widget.name.split('.').last.toLowerCase());

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        // Searching: the find bar takes the whole width, its ✕ goes back.
        automaticallyImplyLeading: !_searching,
        title: _searching
            ? DocumentSearchBar(
                controller: _search,
                onClose: () => setState(() => _searching = false),
              )
            : Text(widget.name),
        actions: [
          // Only once there's text to search: not while loading, on the password
          // prompt, or for legacy DOC/PPT on iOS.
          if (!_searching)
            ListenableBuilder(
              listenable: _search,
              builder: (context, _) => _search.canSearch
                  ? IconButton(
                      tooltip: 'Search',
                      icon: const Icon(Icons.search),
                      onPressed: () => setState(() => _searching = true),
                    )
                  : const SizedBox.shrink(),
            ),
          // Spreadsheets only. wrapSheetText is read once, so the key reloads the
          // preview on toggle.
          if (!_searching && _isSheet)
            IconButton(
              tooltip: _wrap ? 'One line per cell' : 'Wrap cell text',
              icon: Icon(_wrap ? Icons.wrap_text : Icons.short_text),
              onPressed: () => setState(() => _wrap = !_wrap),
            ),
        ],
      ),
      body: SafeArea(
        top: false, // the app bar already clears the status bar
        minimum: const EdgeInsets.all(16),
        child: DocumentPreview(
          key: ValueKey(_wrap),
          file: _file,
          controller: _search,
          wrapSheetText: _wrap,
        ),
      ),
    );
  }
}
