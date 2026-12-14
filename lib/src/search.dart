final _wordChar = RegExp(r'[\p{L}\p{N}_]', unicode: true);

/// Non-overlapping matches of [query] in [text], as `(start, end)` code-unit ranges.
///
/// The rules every platform shares (Kotlin, Swift and the bundled page's JS implement
/// the same, with the same tests): [query] is literal text, matched case-insensitively
/// unless [caseSensitive]; with [wholeWord], no letter, digit or underscore may touch
/// the match on either side.
List<(int, int)> findTextMatches(
  String text,
  String query, {
  bool caseSensitive = false,
  bool wholeWord = false,
}) {
  if (query.isEmpty) return const [];
  final pattern = RegExp(RegExp.escape(query), caseSensitive: caseSensitive, unicode: true);
  bool isWordAt(int i) => i >= 0 && i < text.length && _wordChar.hasMatch(text[i]);
  return [
    for (final m in pattern.allMatches(text))
      if (!wholeWord || (!isWordAt(m.start - 1) && !isWordAt(m.end))) (m.start, m.end),
  ];
}
