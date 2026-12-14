package dev.document_preview.document_preview

/**
 * Documents kept open between calls, one per preview session, so page batches don't
 * reopen the file. A session's entry is replaced when it asks for a different file or
 * password, dropped by [close], and the least recently used is closed past [limit]
 * (a preview that never closed its session can't leak more than that).
 * Not thread-safe: the plugin uses it from its single worker thread.
 */
class OpenDocuments<T : AutoCloseable>(private val limit: Int = 4) {
    private class Entry<T>(val key: Pair<String, String?>, val document: T)

    private val entries = object : LinkedHashMap<Int, Entry<T>>(limit, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Int, Entry<T>>): Boolean =
            (size > limit).also { if (it) eldest.value.document.close() }
    }

    val size get() = entries.size

    /** The open document for [session], opened (by [open]) if it isn't, or is another file. */
    fun get(session: Int, path: String, password: String?, open: () -> T): T {
        val key = path to password
        entries[session]?.let { if (it.key == key) return it.document }
        close(session)
        val document = open() // throws (wrong password) before anything is stored
        entries[session] = Entry(key, document)
        return document
    }

    fun close(session: Int) {
        entries.remove(session)?.document?.close()
    }

    fun closeAll() {
        entries.values.forEach { it.document.close() }
        entries.clear()
    }
}
