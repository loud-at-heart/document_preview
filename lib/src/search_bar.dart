import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'preview.dart';

/// A search field for a [DocumentPreview]: type to highlight every match, then step
/// through them. Shows "x of y", previous/next buttons and match-case and whole-word
/// toggles. Put it anywhere (an app bar, above the preview) with the same [controller]
/// as the preview. Enter goes to the next match, Shift+Enter to the previous.
class DocumentSearchBar extends StatefulWidget {
  const DocumentSearchBar({
    super.key,
    required this.controller,
    this.autofocus = true,
    this.onClose,
    this.hintText = 'Search in document',
    this.noMatchesText = 'No matches',
    this.matchCaseTooltip = 'Match case',
    this.wholeWordTooltip = 'Whole words',
    this.previousTooltip = 'Previous match',
    this.nextTooltip = 'Next match',
    this.closeTooltip = 'Close search',
    this.countLabel = _defaultCountLabel,
    this.debounce = const Duration(milliseconds: 250),
  });

  final DocumentPreviewController controller;
  final bool autofocus;

  /// Shows a close button that clears the search and calls this.
  final VoidCallback? onClose;

  final String hintText;
  final String noMatchesText;
  final String matchCaseTooltip;
  final String wholeWordTooltip;
  final String previousTooltip;
  final String nextTooltip;
  final String closeTooltip;

  /// "3 of 12", from the 1-based [current] match and the [count] so far; [searching]
  /// is true while more matches may come.
  final String Function(int current, int count, bool searching) countLabel;

  /// Pause after typing before the search runs.
  final Duration debounce;

  static String _defaultCountLabel(int current, int count, bool searching) =>
      '$current of $count${searching ? '+' : ''}';

  @override
  State<DocumentSearchBar> createState() => _DocumentSearchBarState();
}

class _DocumentSearchBarState extends State<DocumentSearchBar> {
  late final _text = TextEditingController(text: widget.controller.query);
  Timer? _debounce;

  DocumentPreviewController get _controller => widget.controller;

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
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
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final enabled = _controller.canSearch;
        final hasMatches = _controller.matchCount > 0;
        final count = _controller.query.isEmpty
            ? ''
            : hasMatches
            ? widget.countLabel(
                _controller.currentMatch + 1,
                _controller.matchCount,
                _controller.isSearching,
              )
            : _controller.isSearching
            ? '…'
            : widget.noMatchesText;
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
                  decoration: InputDecoration(
                    hintText: widget.hintText,
                    border: InputBorder.none,
                    isDense: true,
                    suffixText: count,
                  ),
                  onChanged: _changed,
                  onSubmitted: (_) => _submitted(false),
                ),
              ),
            ),
            _Toggle(
              label: 'Aa',
              tooltip: widget.matchCaseTooltip,
              selected: _controller.caseSensitive,
              onPressed: enabled
                  ? () => _controller.search(_text.text, caseSensitive: !_controller.caseSensitive)
                  : null,
            ),
            _Toggle(
              label: 'ab',
              underline: true,
              tooltip: widget.wholeWordTooltip,
              selected: _controller.wholeWord,
              onPressed: enabled
                  ? () => _controller.search(_text.text, wholeWord: !_controller.wholeWord)
                  : null,
            ),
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
            if (widget.onClose != null)
              IconButton(
                tooltip: widget.closeTooltip,
                icon: const Icon(Icons.close),
                color: theme.colorScheme.onSurfaceVariant,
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

class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.label,
    required this.tooltip,
    required this.selected,
    required this.onPressed,
    this.underline = false,
  });

  final String label;
  final String tooltip;
  final bool selected;
  final VoidCallback? onPressed;
  final bool underline;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    isSelected: selected,
    onPressed: onPressed,
    icon: Text(
      label,
      style: TextStyle(
        fontWeight: FontWeight.w600,
        decoration: underline ? TextDecoration.underline : null,
      ),
    ),
  );
}
