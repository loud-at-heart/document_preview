package dev.document_preview.document_preview

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertSame
import kotlin.test.assertTrue

class OpenDocumentsTest {
    private class Doc(val name: String) : AutoCloseable {
        var closed = false
        override fun close() { closed = true }
    }

    private val opened = mutableListOf<Doc>()
    private fun opener(name: String) = { Doc(name).also { opened.add(it) } }

    @Test fun batchesOfOneSessionReuseTheOpenDocument() {
        val docs = OpenDocuments<Doc>()
        val first = docs.get(1, "a.pdf", null, opener("a"))
        val second = docs.get(1, "a.pdf", null, opener("a again"))
        assertSame(first, second)
        assertEquals(1, opened.size, "opened once")
    }

    @Test fun anotherFileOrPasswordReopensAndClosesTheOld() {
        val docs = OpenDocuments<Doc>()
        val a = docs.get(1, "a.pdf", null, opener("a"))
        val locked = docs.get(1, "a.pdf", "secret", opener("a unlocked"))
        assertTrue(a.closed)
        val b = docs.get(1, "b.pdf", "secret", opener("b"))
        assertTrue(locked.closed)
        assertEquals(listOf("a", "a unlocked", "b"), opened.map { it.name })
        assertEquals(1, docs.size)
        assertTrue(!b.closed)
    }

    @Test fun closeDropsTheSession() {
        val docs = OpenDocuments<Doc>()
        val a = docs.get(1, "a.pdf", null, opener("a"))
        docs.close(1)
        assertTrue(a.closed)
        assertEquals(0, docs.size)
        docs.close(1) // twice is fine
        docs.close(99) // unknown is fine
    }

    @Test fun sessionsAreSeparate() {
        val docs = OpenDocuments<Doc>()
        val one = docs.get(1, "a.pdf", null, opener("one"))
        val two = docs.get(2, "a.pdf", null, opener("two"))
        assertTrue(one !== two)
        docs.close(2)
        assertTrue(two.closed && !one.closed)
    }

    @Test fun pastTheLimitTheLeastRecentlyUsedIsClosed() {
        val docs = OpenDocuments<Doc>(limit = 2)
        val one = docs.get(1, "1.pdf", null, opener("1"))
        val two = docs.get(2, "2.pdf", null, opener("2"))
        docs.get(1, "1.pdf", null, opener("1 again")) // 1 is now the most recent
        val three = docs.get(3, "3.pdf", null, opener("3"))
        assertTrue(two.closed, "least recently used")
        assertTrue(!one.closed && !three.closed)
        assertEquals(2, docs.size)
    }

    @Test fun aFailedOpenStoresNothing() {
        val docs = OpenDocuments<Doc>()
        assertFailsWith<SecurityException> {
            docs.get(1, "locked.pdf", "wrong") { throw SecurityException("password") }
        }
        assertEquals(0, docs.size)
    }
}
