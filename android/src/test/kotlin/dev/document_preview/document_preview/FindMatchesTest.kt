package dev.document_preview.document_preview

import dev.document_preview.document_preview.DocumentPreviewPlugin.Companion.findMatches
import kotlin.test.Test
import kotlin.test.assertEquals

// Same cases as test/search_test.dart and test/js/search.test.mjs: every platform must agree.
class FindMatchesTest {
    private fun spans(text: String, query: String, caseSensitive: Boolean = false, wholeWord: Boolean = false) =
        findMatches(text, query, caseSensitive, wholeWord).map { it.first to it.last + 1 }

    @Test fun emptyQueryFindsNothing() = assertEquals(emptyList(), spans("abc", ""))

    @Test fun ignoresCaseByDefault() =
        assertEquals(listOf(0 to 3, 8 to 11), spans("Cat and cat", "cat"))

    @Test fun matchCase() = assertEquals(listOf(8 to 11), spans("Cat and cat", "cat", caseSensitive = true))

    @Test fun wholeWord() =
        assertEquals(listOf(5 to 8), spans("cats cat concat cat_x", "cat", wholeWord = true))

    @Test fun wholeWordAtEdgesAndPunctuation() =
        assertEquals(listOf(0 to 3, 5 to 8), spans("cat (cat).", "cat", wholeWord = true))

    @Test fun nonOverlapping() = assertEquals(listOf(0 to 2, 2 to 4), spans("aaaa", "aa"))

    @Test fun regexCharactersAreLiteral() = assertEquals(listOf(6 to 10), spans("1+2=3 (a.b)", "(a.b"))

    @Test fun unicodeCaseAndWordChars() {
        assertEquals(listOf(6 to 11), spans("ÉCOLE école", "école", caseSensitive = true))
        assertEquals(listOf(0 to 5, 6 to 11), spans("ÉCOLE école", "école"))
        assertEquals(emptyList(), spans("naïve", "na", wholeWord = true))
    }
}
