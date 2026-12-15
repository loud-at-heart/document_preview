import 'package:document_preview/document_preview.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'preview_sheet.dart';

enum _Kind {
  pdf('PDF', Color(0xFFE5252A), Icons.picture_as_pdf_outlined),
  word('Word', Color(0xFF2B579A), Icons.description_outlined),
  sheet('Sheet', Color(0xFF217346), Icons.table_chart_outlined),
  slides('Slides', Color(0xFFD24726), Icons.slideshow_outlined),
  text('Rich text', Color(0xFF6B6F80), Icons.notes_outlined);

  const _Kind(this.label, this.color, this.icon);

  final String label;
  final Color color;
  final IconData icon;
}

typedef _Sample = ({String file, String title, _Kind kind, bool locked});

const _samples = <_Sample>[
  (file: 'sample.pdf', title: 'Résumé', kind: _Kind.pdf, locked: false),
  (
    file: 'sample_protected.pdf',
    title: 'Résumé, protected',
    kind: _Kind.pdf,
    locked: true,
  ),
  (file: 'sample.docx', title: 'Résumé', kind: _Kind.word, locked: false),
  (
    file: 'sample.docm',
    title: 'Macro document',
    kind: _Kind.word,
    locked: false,
  ),
  (
    file: 'sample.doc',
    title: 'Legacy document',
    kind: _Kind.word,
    locked: false,
  ),
  (file: 'sample.rtf', title: 'Rich text', kind: _Kind.text, locked: false),
  (
    file: 'sample.xlsx',
    title: 'Team & numbers',
    kind: _Kind.sheet,
    locked: false,
  ),
  (
    file: 'sample.xlsm',
    title: 'Macro workbook',
    kind: _Kind.sheet,
    locked: false,
  ),
  (
    file: 'sample.xls',
    title: 'Legacy workbook',
    kind: _Kind.sheet,
    locked: false,
  ),
  (
    file: 'sample.csv',
    title: 'Comma-separated',
    kind: _Kind.sheet,
    locked: false,
  ),
  (
    file: 'sample.tsv',
    title: 'Tab-separated',
    kind: _Kind.sheet,
    locked: false,
  ),
  (
    file: 'sample.pptx',
    title: 'Quarterly review',
    kind: _Kind.slides,
    locked: false,
  ),
  (file: 'sample.pptm', title: 'Macro deck', kind: _Kind.slides, locked: false),
  (file: 'sample.ppt', title: 'Legacy deck', kind: _Kind.slides, locked: false),
];

/// The example's home: every sample as a card with its first page, filterable by
/// kind. Tap a card for the full preview, or its sheet button for the bottom sheet.
class SamplesScreen extends StatefulWidget {
  const SamplesScreen({
    super.key,
    required this.load,
    required this.themeMode,
    required this.openPreview,
  });

  final Future<Uint8List> Function(String file) load;
  final ValueNotifier<ThemeMode> themeMode;
  final void Function(BuildContext context, String file) openPreview;

  @override
  State<SamplesScreen> createState() => _SamplesScreenState();
}

class _SamplesScreenState extends State<SamplesScreen> {
  _Kind? _filter;
  bool _inSheet = false; // how a tapped card opens

  void _open(_Sample sample) =>
      _inSheet ? _openSheet(sample) : widget.openPreview(context, sample.file);

  Future<void> _openSheet(_Sample sample) => showPreviewSheet(
    context,
    names: [for (final s in _samples) s.file],
    load: widget.load,
    initial: _samples.indexOf(sample),
    openFullScreen: (name) => widget.openPreview(context, name),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = [
      for (final s in _samples)
        if (_filter == null || s.kind == _filter) s,
    ];
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar.large(
            title: const Text('Document preview'),
            actions: [
              ValueListenableBuilder(
                valueListenable: widget.themeMode,
                builder: (context, mode, _) {
                  final dark =
                      mode == ThemeMode.dark ||
                      (mode == ThemeMode.system &&
                          theme.brightness == Brightness.dark);
                  return IconButton(
                    tooltip: dark ? 'Light theme' : 'Dark theme',
                    icon: Icon(
                      dark
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                    ),
                    onPressed: () => widget.themeMode.value = dark
                        ? ThemeMode.light
                        : ThemeMode.dark,
                  );
                },
              ),
            ],
          ),
          const SliverToBoxAdapter(child: _Intro()),
          SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: Text('All ${_samples.length}'),
                    selected: _filter == null,
                    onSelected: (_) => setState(() => _filter = null),
                  ),
                  for (final kind in _Kind.values)
                    ChoiceChip(
                      avatar: Icon(kind.icon, size: 18),
                      label: Text(kind.label),
                      selected: _filter == kind,
                      onSelected: (on) =>
                          setState(() => _filter = on ? kind : null),
                    ),
                ],
              ),
            ),
          ),
          // The two ways to show a preview, chosen before tapping a card.
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Row(
                children: [
                  Text('Open in', style: theme.textTheme.labelLarge),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: false,
                          icon: Icon(Icons.fullscreen),
                          label: Text('Full screen'),
                        ),
                        ButtonSegment(
                          value: true,
                          icon: Icon(Icons.call_to_action_outlined),
                          label: Text('Bottom sheet'),
                        ),
                      ],
                      selected: {_inSheet},
                      onSelectionChanged: (v) =>
                          setState(() => _inSheet = v.single),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            // Clear of the system navigation bar: the app draws edge to edge.
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 220,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.72,
              ),
              itemCount: shown.length,
              itemBuilder: (context, i) => _SampleCard(
                key: ValueKey(shown[i].file),
                sample: shown[i],
                load: widget.load,
                onOpen: () => _open(shown[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the package does, at a glance.
class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Card.filled(
        color: scheme.primaryContainer,
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Offline previews, no server',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'PDF, Word, Excel, PowerPoint, CSV and RTF, drawn on the device. '
                'Pick full screen or bottom sheet below, then tap a card. The protected '
                'PDF\'s password is "secret".',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (icon, label) in const [
                    (Icons.search, 'Search'),
                    (Icons.lock_outline, 'Passwords'),
                    (Icons.palette_outlined, 'Theming'),
                  ])
                    Chip(
                      avatar: Icon(icon, size: 16),
                      label: Text(label),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide.none,
                      backgroundColor: scheme.surface.withValues(alpha: 0.7),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SampleCard extends StatelessWidget {
  const _SampleCard({
    super.key,
    required this.sample,
    required this.load,
    required this.onOpen,
  });

  final _Sample sample;
  final Future<Uint8List> Function(String file) load;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final kind = sample.kind;
    final extension = sample.file.split('.').last.toUpperCase();
    return Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // First page, on a tinted stage; the icon stands in until it's drawn
            // (and for formats with no thumbnail, like DOC/PPT on Android).
            Expanded(
              child: ColoredBox(
                color: scheme.surfaceContainerHighest,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: LayoutBuilder(
                        builder: (context, box) => Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: DocumentThumbnail(
                              loadBytes: () => load(sample.file),
                              fileName: sample.file,
                              size: Size(box.maxWidth - 32, box.maxHeight - 16),
                              spacing: 0,
                              fallback: Center(
                                child: Icon(
                                  sample.locked
                                      ? Icons.lock_outline
                                      : kind.icon,
                                  size: 40,
                                  color: kind.color,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 8,
                      top: 8,
                      child: _Badge(extension, color: kind.color),
                    ),
                    if (sample.locked)
                      Positioned(
                        right: 8,
                        top: 8,
                        child: Tooltip(
                          message: 'Password protected',
                          child: CircleAvatar(
                            radius: 12,
                            backgroundColor: scheme.inverseSurface,
                            child: Icon(
                              Icons.lock,
                              size: 14,
                              color: scheme.onInverseSurface,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sample.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          sample.file,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, {required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
    ),
  );
}
