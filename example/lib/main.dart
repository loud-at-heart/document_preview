import 'dart:io';

import 'package:document_preview/document_preview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

void main() => runApp(
  MaterialApp(
    theme: ThemeData(colorSchemeSeed: Colors.indigo),
    darkTheme: ThemeData(
      colorSchemeSeed: Colors.indigo,
      brightness: Brightness.dark,
    ),
    home: const SamplesScreen(),
  ),
);

const _samples = [
  'sample.pdf',
  'sample_protected.pdf', // password: secret
  'sample.docx',
  'sample.docm',
  'sample.xlsx',
  'sample.xlsm',
  'sample.pptx',
  'sample.pptm',
  'sample.xls',
  'sample.csv',
  'sample.tsv',
  'sample.rtf',
  'sample.doc',
  'sample.ppt',
];

/// Copies a bundled sample to a temp file: the plugin previews local files.
Future<File> _sampleFile(String name) async {
  final file = File('${(await getTemporaryDirectory()).path}/$name');
  final data = await rootBundle.load('assets/$name');
  return file.writeAsBytes(data.buffer.asUint8List());
}

class SamplesScreen extends StatelessWidget {
  const SamplesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('document_preview')),
      body: ListView(
        children: [
          for (final name in _samples)
            ListTile(
              leading: DocumentThumbnail(
                load: () => _sampleFile(name),
                fallback: const Icon(Icons.description_outlined, size: 40),
                spacing: 0,
              ),
              title: Text(name),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => _PreviewScreen(name)),
              ),
            ),
        ],
      ),
    );
  }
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
          if (!_searching)
            IconButton(
              tooltip: 'Search',
              icon: const Icon(Icons.search),
              onPressed: () => setState(() => _searching = true),
            ),
          // wrapSheetText is read once, so the key reloads the preview on toggle.
          if (!_searching)
            IconButton(
              tooltip: _wrap ? 'One line per cell' : 'Wrap cell text',
              icon: Icon(_wrap ? Icons.wrap_text : Icons.short_text),
              onPressed: () => setState(() => _wrap = !_wrap),
            ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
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
