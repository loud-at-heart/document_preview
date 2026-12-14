part of 'preview.dart';

/// What a [DocumentPreview] does for its controller; implemented by its state.
abstract interface class _SearchTarget {
  /// Whether the open document can be searched (false while loading, and for legacy
  /// DOC/PPT on iOS, which Apple's viewer draws).
  bool get searchable;

  /// Finds every match, reporting the running count through [onCount] (long PDFs are
  /// searched in batches); [done] is true on the last report. Completes when done.
  Future<void> findAll(
    String query, {
    required bool caseSensitive,
    required bool wholeWord,
    required void Function(int count, {required bool done}) onCount,
  });

  /// Scrolls to match [index] (0-based) and marks it as current.
  Future<void> showMatch(int index);

  /// Removes every highlight.
  void clearMatches();
}

/// Searches the document of a [DocumentPreview]: pass it as
/// [DocumentPreview.controller], then call [search], [next] and [previous]. Listen to it
/// (or put a [DocumentSearchBar] on screen) for [matchCount] and [currentMatch].
///
/// Matching is the same for every format: the query is literal text, case-insensitive
/// unless [caseSensitive]; with [wholeWord] no letter, digit or underscore may touch it.
class DocumentPreviewController extends ChangeNotifier {
  _SearchTarget? _target;
  int _generation = 0; // bumps on every search/clear, so stale results are dropped

  String _query = '';
  bool _caseSensitive = false;
  bool _wholeWord = false;
  int _matchCount = 0;
  int _currentMatch = -1;
  bool _isSearching = false;
  bool _disposed = false;

  /// The text last passed to [search]; empty when cleared.
  String get query => _query;
  bool get caseSensitive => _caseSensitive;
  bool get wholeWord => _wholeWord;

  /// Matches found so far.
  int get matchCount => _matchCount;

  /// 0-based index of the match shown, or -1 when there is none.
  int get currentMatch => _currentMatch;

  /// True while matches are still being counted: [matchCount] may grow.
  bool get isSearching => _isSearching;

  /// Whether the attached preview has a searchable document open.
  bool get canSearch => _target?.searchable ?? false;

  /// Highlights every match of [query] and shows the first. [caseSensitive] and
  /// [wholeWord] keep their previous values when omitted. An empty [query] clears.
  Future<void> search(String query, {bool? caseSensitive, bool? wholeWord}) async {
    _caseSensitive = caseSensitive ?? _caseSensitive;
    _wholeWord = wholeWord ?? _wholeWord;
    _query = query;
    await _run();
  }

  /// Shows the next match, wrapping from the last to the first.
  Future<void> next() => _step(1);

  /// Shows the previous match, wrapping from the first to the last.
  Future<void> previous() => _step(-1);

  /// Removes the highlights and forgets the query.
  void clear() {
    _generation++;
    _query = '';
    _matchCount = 0;
    _currentMatch = -1;
    _isSearching = false;
    _target?.clearMatches();
    _notify();
  }

  Future<void> _run() async {
    final generation = ++_generation;
    _target?.clearMatches();
    _matchCount = 0;
    _currentMatch = -1;
    final target = _target;
    if (_query.isEmpty || target == null || !target.searchable) {
      _isSearching = false;
      return _notify();
    }
    _isSearching = true;
    _notify();
    await target.findAll(
      _query,
      caseSensitive: _caseSensitive,
      wholeWord: _wholeWord,
      onCount: (count, {required done}) {
        if (generation != _generation || _disposed) return;
        _matchCount = count;
        _isSearching = !done;
        if (_currentMatch < 0 && count > 0) {
          _currentMatch = 0;
          target.showMatch(0);
        }
        _notify();
      },
    );
  }

  Future<void> _step(int by) async {
    if (_matchCount == 0 || _target == null) return;
    _currentMatch = (_currentMatch + by) % _matchCount;
    _notify();
    await _target!.showMatch(_currentMatch);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  // Called by the preview whose controller this is, while it builds or unmounts:
  // listeners hear about it on the next microtask. A new preview is still loading,
  // so it isn't searchable until it calls _documentChanged.
  void _attach(_SearchTarget target) {
    _target = target;
    scheduleMicrotask(_notify);
  }

  void _detach(_SearchTarget target) {
    if (_target != target) return;
    _target = null;
    _generation++;
    _matchCount = 0;
    _currentMatch = -1;
    _isSearching = false;
    scheduleMicrotask(_notify);
  }

  /// The preview finished loading (or reloaded): searches again for the current query.
  void _documentChanged() {
    if (_query.isNotEmpty) {
      _run();
    } else {
      _notify(); // canSearch may have changed
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
