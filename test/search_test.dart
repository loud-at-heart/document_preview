import 'package:document_preview/src/search.dart';
import 'package:flutter_test/flutter_test.dart';

// Same cases as FindMatchesTest.kt, test/js/page.test.mjs and the Swift check:
// every platform must find the same matches.
void main() {
  const cases = <(String, String, bool, bool, List<(int, int)>)>[
    ('abc', '', false, false, []),
    ('Cat and cat', 'cat', false, false, [(0, 3), (8, 11)]),
    ('Cat and cat', 'cat', true, false, [(8, 11)]),
    ('cats cat concat cat_x', 'cat', false, true, [(5, 8)]),
    ('cat (cat).', 'cat', false, true, [(0, 3), (5, 8)]),
    ('aaaa', 'aa', false, false, [(0, 2), (2, 4)]),
    ('1+2=3 (a.b)', '(a.b', false, false, [(6, 10)]),
    ('ÉCOLE école', 'école', true, false, [(6, 11)]),
    ('ÉCOLE école', 'école', false, false, [(0, 5), (6, 11)]),
    ('naïve', 'na', false, true, []),
  ];
  for (final (text, query, caseSensitive, wholeWord, expected) in cases) {
    test('"$query" in "$text" (case: $caseSensitive, word: $wholeWord)', () {
      expect(
        findTextMatches(text, query, caseSensitive: caseSensitive, wholeWord: wholeWord),
        expected,
      );
    });
  }

  test('regex metacharacters are literal', () {
    expect(findTextMatches(r'a.c abc a\c $1 [x]', '.'), [(1, 2)]);
    expect(findTextMatches(r'$1 [x]', r'$1'), [(0, 2)]);
    expect(findTextMatches('[x] x', '[x]'), [(0, 3)]);
  });

  test('digits and underscores are word characters, punctuation is not', () {
    expect(findTextMatches('id1 id id_ (id) id-2', 'id', wholeWord: true), [
      (4, 6),
      (12, 14),
      (16, 18),
    ]);
  });
}
