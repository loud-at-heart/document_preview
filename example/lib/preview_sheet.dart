import 'dart:io';

import 'package:document_preview/document_preview.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'pinch_hint.dart';

/// A document preview in a modal bottom sheet, in the style of Drive / Files quick
/// look: the header is the file (format tile, name, size) with search and "open full
/// screen"; the arrows browse the other samples.
Future<void> showPreviewSheet(
  BuildContext context, {
  required List<String> names,
  required Future<File> Function(String name) load,
  required void Function(String name) openFullScreen,
  int initial = 0,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true, // tall sheet: the preview needs the room
  useSafeArea: true,
  showDragHandle: true,
  backgroundColor: Theme.of(context).colorScheme.surface,
  // Lifted above the keyboard, so password and search fields stay in view.
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: FractionallySizedBox(
      heightFactor: 0.92,
      child: _PreviewSheet(
        names: names,
        load: load,
        initial: initial,
        openFullScreen: openFullScreen,
      ),
    ),
  ),
);

/// Format label, tile colour and icon, from the file extension.
({String label, Color color, IconData icon}) _format(String name) {
  final ext = name.split('.').last.toLowerCase();
  if (DocumentType.pdf.extensions.contains(ext)) {
    return (
      label: 'PDF',
      color: const Color(0xFFE5252A),
      icon: Icons.picture_as_pdf_outlined,
    );
  }
  if ([
    DocumentType.xlsx,
    DocumentType.xls,
    DocumentType.csv,
  ].extensions.contains(ext)) {
    return (
      label: 'Spreadsheet',
      color: const Color(0xFF217346),
      icon: Icons.table_chart_outlined,
    );
  }
  if ([DocumentType.pptx, DocumentType.ppt].extensions.contains(ext)) {
    return (
      label: 'Presentation',
      color: const Color(0xFFD24726),
      icon: Icons.slideshow_outlined,
    );
  }
  if (DocumentType.rtf.extensions.contains(ext)) {
    return (
      label: 'Rich text',
      color: const Color(0xFF6B6F80),
      icon: Icons.notes_outlined,
    );
  }
  return (
    label: 'Word',
    color: const Color(0xFF2B579A),
    icon: Icons.description_outlined,
  );
}

String _size(int bytes) => bytes < 1024
    ? '$bytes B'
    : bytes < 1024 * 1024
    ? '${(bytes / 1024).toStringAsFixed(1)} KB'
    : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

class _PreviewSheet extends StatefulWidget {
  const _PreviewSheet({
    required this.names,
    required this.load,
    required this.initial,
    required this.openFullScreen,
  });

  final List<String> names;
  final Future<File> Function(String name) load;
  final int initial;
  final void Function(String name) openFullScreen;

  @override
  State<_PreviewSheet> createState() => _PreviewSheetState();
}

class _PreviewSheetState extends State<_PreviewSheet> {
  late int _index = widget.initial;
  late Future<File?> _file = widget.load(_name);
  late Future<int?> _bytes = _sizeOf(_file);
  final _search = DocumentPreviewController();
  bool _searching = false;
  bool _showHint = false;
  bool _wrap = false;
  int _direction = 1; // which way the last browse went, for the transition

  String get _name => widget.names[_index];
  bool get _isSheet => const [
    DocumentType.xlsx,
    DocumentType.xls,
    DocumentType.csv,
  ].extensions.contains(_name.split('.').last.toLowerCase());

  static Future<int?> _sizeOf(Future<File?> file) async =>
      (await file)?.length();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _browse(int by) {
    HapticFeedback.selectionClick();
    setState(() {
      _direction = by;
      _index = (_index + by) % widget.names.length;
      _file = widget.load(_name);
      _bytes = _sizeOf(_file);
      _showHint = false;
      _searching = false;
      _search.clear();
    });
  }

  /// First time a document is on screen: show how to zoom. Not over a password
  /// prompt, which has nothing to zoom yet.
  Future<void> _loadingDone() async {
    if (await PinchHintMemory.seen() || await _isLocked()) return;
    if (mounted) setState(() => _showHint = true);
  }

  Future<bool> _isLocked() async {
    final file = await _file;
    if (file == null) return false;
    try {
      await DocumentRenderer.renderPdf(file, width: 32, maxPages: 1);
      return false;
    } on DocumentPasswordException {
      return true;
    }
  }

  void _hintDismissed() {
    setState(() => _showHint = false);
    PinchHintMemory.markSeen();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      children: [
        // Header: the file itself, or the find bar while searching.
        SizedBox(
          height: 64,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: _searching
                ? Padding(
                    key: const ValueKey('search'),
                    padding: const EdgeInsets.only(left: 16, right: 4),
                    child: DocumentSearchBar(
                      controller: _search,
                      onClose: () => setState(() => _searching = false),
                    ),
                  )
                : _FileHeader(
                    key: ValueKey(_name),
                    name: _name,
                    bytes: _bytes,
                    search: _search,
                    onSearch: () => setState(() => _searching = true),
                    onHelp: () => setState(() => _showHint = true),
                    onExpand: () {
                      Navigator.pop(context);
                      widget.openFullScreen(_name);
                    },
                  ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) {
                final incoming = child.key == ValueKey((_name, _wrap));
                final from = Offset(0.08 * _direction * (incoming ? 1 : -1), 0);
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween(
                      begin: from,
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                );
              },
              // The preview as a tinted, rounded panel on the plain sheet, set
              // through the package's theme extension.
              child: Theme(
                key: ValueKey((_name, _wrap)),
                data: theme.copyWith(
                  extensions: [
                    DocumentPreviewTheme(
                      backgroundColor: scheme.surfaceContainer,
                      borderRadius: 16,
                    ),
                  ],
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DocumentPreview(
                      file: _file,
                      controller: _search,
                      wrapSheetText: _wrap,
                      onLoadingDone: _loadingDone,
                    ),
                    if (_showHint) PinchHint(onDismiss: _hintDismissed),
                  ],
                ),
              ),
            ),
          ),
        ),
        // Browse the samples; spreadsheet option alongside. Last row: clear of the
        // system navigation bar.
        Padding(
          padding: EdgeInsets.fromLTRB(
            8,
            6,
            12,
            6 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Previous file',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _browse(-1),
              ),
              Text(
                '${_index + 1} / ${widget.names.length}',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              IconButton(
                tooltip: 'Next file',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => _browse(1),
              ),
              const Spacer(),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: _isSheet
                    ? FilterChip(
                        avatar: const Icon(Icons.wrap_text, size: 18),
                        label: const Text('Wrap cells'),
                        selected: _wrap,
                        showCheckmark: false,
                        onSelected: (on) => setState(() => _wrap = on),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Format tile, name and "PDF · 24 KB", with search, zoom help and close.
class _FileHeader extends StatelessWidget {
  const _FileHeader({
    super.key,
    required this.name,
    required this.bytes,
    required this.search,
    required this.onSearch,
    required this.onHelp,
    required this.onExpand,
  });

  final String name;
  final Future<int?> bytes;
  final DocumentPreviewController search;
  final VoidCallback onSearch;
  final VoidCallback onHelp;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final format = _format(name);
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: format.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(format.icon, color: format.color, size: 24),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                FutureBuilder(
                  future: bytes,
                  builder: (_, size) => Text(
                    [
                      format.label,
                      if (size.data != null) _size(size.data!),
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Search and zoom help only once the document is on screen: nothing to
          // search or zoom on a password prompt.
          // ponytail: canSearch stands in for "content showing"; legacy DOC/PPT on
          // iOS has no text layer, so these stay hidden there too.
          ListenableBuilder(
            listenable: search,
            builder: (context, _) => search.canSearch
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Search in document',
                        icon: const Icon(Icons.search),
                        onPressed: onSearch,
                      ),
                      IconButton(
                        tooltip: 'How to zoom',
                        icon: const Icon(Icons.pinch_outlined),
                        onPressed: onHelp,
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
          IconButton(
            tooltip: 'Open full screen',
            icon: const Icon(Icons.open_in_full),
            onPressed: onExpand,
          ),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}
