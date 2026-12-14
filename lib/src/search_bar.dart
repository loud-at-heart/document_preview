import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'preview.dart';

/// A find-in-page bar for a [DocumentPreview], laid out like a browser's:
/// `[query……] 3/12 | ↑ ↓ ⋮ ✕`. The query keeps the room; the count sits outside the
/// field and turns to the error colour when nothing matches; match case and whole
/// word live in the ⋮ menu. Typing searches as you go; Enter goes to the next match,
/// Shift+Enter to the previous.
///
/// Put it in an [AppBar] title while searching (with `automaticallyImplyLeading:
/// false`, so the field gets the width) or anywhere above the preview, with the same
/// [controller] as the preview.
class DocumentSearchBar extends StatefulWidget {
  const DocumentSearchBar({
    super.key,
    required this.controller,
    this.autofocus = true,
    this.onClose,
    this.showOptions = true,
    this.hintText = 'Find in document',
    this.noMatchesText = 'No matches',
    this.matchCaseLabel = 'Match case',
    this.wholeWordLabel = 'Whole words',
    this.optionsTooltip = 'Search options',
    this.previousTooltip = 'Previous match',
    this.nextTooltip = 'Next match',
    this.closeTooltip = 'Close search',
    this.countLabel = _defaultCountLabel,
    this.matchesAnnouncement = _defaultAnnouncement,
    this.debounce = const Duration(milliseconds: 250),
  });

  final DocumentPreviewController controller;
  final bool autofocus;

  /// Shows a close button that clears the search and calls this.
  final VoidCallback? onClose;

  /// Shows the ⋮ menu with match case and whole word.
  final bool showOptions;

  final String hintText;

  /// Read out by screen readers when nothing matches.
  final String noMatchesText;
  final String matchCaseLabel;
  final String wholeWordLabel;
  final String optionsTooltip;
  final String previousTooltip;
  final String nextTooltip;
  final String closeTooltip;

  /// The counter: `3/12` from the 1-based [current] match (0 when none) and the
  /// [count] so far; [searching] is true while more matches may come (`3/12+`).
  final String Function(int current, int count, bool searching) countLabel;

  /// Read out by screen readers when the count settles: "Match 3 of 12".
  final String Function(int current, int count) matchesAnnouncement;

  /// Pause after typing before the search runs.
  final Duration debounce;

  static String _defaultCountLabel(int current, int count, bool searching) =>
      '$current/$count${searching ? '+' : ''}';

  static String _defaultAnnouncement(int current, int count) => 'Match $current of $count';

  @override
  State<DocumentSearchBar> createState() => _DocumentSearchBarState();
}

class _DocumentSearchBarState extends State<DocumentSearchBar> {
  late final _text = TextEditingController(text: widget.controller.query);
  Timer? _debounce;
  String? _announced;

  DocumentPreviewController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_announce);
  }

  @override
  void didUpdateWidget(DocumentSearchBar old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_announce);
      widget.controller.addListener(_announce);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_announce);
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  /// Screen readers hear the result once the count settles, not every keystroke.
  void _announce() {
    if (!mounted || _controller.isSearching || _controller.query.isEmpty) return;
    final count = _controller.matchCount;
    final message = count == 0
        ? widget.noMatchesText
        : widget.matchesAnnouncement(_controller.currentMatch + 1, count);
    if (message == _announced) return;
    _announced = message;
    SemanticsService.sendAnnouncement(View.of(context), message, Directionality.of(context));
  }

  void _changed(String value) {
    _debounce?.cancel();
    _debounce = Timer(widget.debounce, () => _controller.search(value));
  }

  void _submitted(bool backwards) {
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      _controller.search(_text.text);
    } else {
      backwards ? _controller.previous() : _controller.next();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final enabled = _controller.canSearch;
        final hasMatches = _controller.matchCount > 0;
        final noMatches = _controller.query.isNotEmpty && !hasMatches && !_controller.isSearching;
        return Row(
          children: [
            Expanded(
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.enter, shift: true): () =>
                      _submitted(true),
                },
                child: TextField(
                  controller: _text,
                  enabled: enabled,
                  autofocus: widget.autofocus,
                  textInputAction: TextInputAction.search,
                  style: theme.textTheme.bodyLarge,
                  decoration: InputDecoration(
                    hintText: widget.hintText,
                    border: InputBorder.none,
                    isDense: true,
                  ),
                  onChanged: _changed,
                  onSubmitted: (_) => _submitted(false),
                ),
              ),
            ),
            if (_controller.query.isNotEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8, end: 4),
                child: ExcludeSemantics(
                  child: Text(
                    widget.countLabel(
                      hasMatches ? _controller.currentMatch + 1 : 0,
                      _controller.matchCount,
                      _controller.isSearching,
                    ),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: noMatches ? scheme.error : scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            SizedBox(height: 24, child: VerticalDivider(width: 8, color: scheme.outlineVariant)),
            IconButton(
              tooltip: widget.previousTooltip,
              icon: const Icon(Icons.keyboard_arrow_up),
              onPressed: hasMatches ? _controller.previous : null,
            ),
            IconButton(
              tooltip: widget.nextTooltip,
              icon: const Icon(Icons.keyboard_arrow_down),
              onPressed: hasMatches ? _controller.next : null,
            ),
            if (widget.showOptions)
              PopupMenuButton<void>(
                tooltip: widget.optionsTooltip,
                enabled: enabled,
                icon: Badge(
                  // A dot shows an option is on, so a surprising "0/0" has a visible cause.
                  isLabelVisible: _controller.caseSensitive || _controller.wholeWord,
                  smallSize: 6,
                  child: const Icon(Icons.more_vert),
                ),
                itemBuilder: (_) => [
                  CheckedPopupMenuItem(
                    checked: _controller.caseSensitive,
                    onTap: () =>
                        _controller.search(_text.text, caseSensitive: !_controller.caseSensitive),
                    child: Text(widget.matchCaseLabel),
                  ),
                  CheckedPopupMenuItem(
                    checked: _controller.wholeWord,
                    onTap: () => _controller.search(_text.text, wholeWord: !_controller.wholeWord),
                    child: Text(widget.wholeWordLabel),
                  ),
                ],
              ),
            if (widget.onClose != null)
              IconButton(
                tooltip: widget.closeTooltip,
                icon: const Icon(Icons.close),
                onPressed: () {
                  _controller.clear();
                  widget.onClose!();
                },
              ),
          ],
        );
      },
    );
  }
}
