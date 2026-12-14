package dev.document_preview.document_preview

import android.annotation.SuppressLint
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.LoadParams
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.ext.SdkExtensions
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * PDFs through the platform [PdfRenderer], so the package needs no PDF engine of its own.
 *
 * - `capabilities()` -> `{password, search}`: whether this device's renderer can open
 *   password-protected PDFs and search text (Android 15+, or 12+ with SDK extension 13).
 * - `renderPdf(path, width, firstPage, maxPages, password)` -> `{pageCount, pages,
 *   aspectRatios}` for that run of pages, as JPEGs.
 * - `searchPdf(path, password, query, caseSensitive, wholeWord, firstPage, maxPages)` ->
 *   `{pageCount, matches: [{page, rects}]}`; rects are flat `[left, top, right, bottom, ...]`
 *   fractions of the page.
 * - `pageSizes(path, password)` -> `{pageCount, aspectRatios}` for every page.
 * - `closePdf(session)`: the calls above take an optional `session`; with one, the file
 *   stays open for that session's next calls (a preview's page batches) until this.
 *
 * Protected files fail with `PASSWORD_REQUIRED` or `PASSWORD_INCORRECT`; other failures
 * resolve to null. Dart side: lib/src/renderer.dart.
 */
class DocumentPreviewPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private var channel: MethodChannel? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val documents = OpenDocuments<OpenPdf>() // used on the executor thread only

    /** A renderer and the file it reads; closing closes both. */
    private class OpenPdf(val fd: ParcelFileDescriptor, val renderer: PdfRenderer) : AutoCloseable {
        override fun close() {
            renderer.close()
            fd.close()
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        executor.execute { documents.closeAll() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "capabilities" -> return result.success(mapOf("password" to modern, "search" to modern))
            "closePdf" -> {
                val session = call.argument<Int>("session")
                executor.execute {
                    session?.let(documents::close)
                    mainHandler.post { result.success(null) }
                }
                return
            }
            "renderPdf", "searchPdf", "pageSizes" -> {}
            else -> return result.notImplemented()
        }
        val path = call.argument<String>("path")
            ?: return result.error("INVALID_ARGS", "path is required", null)
        val password = call.argument<String>("password")
        val firstPage = (call.argument<Int>("firstPage") ?: 0).coerceAtLeast(0)
        val maxPages = (call.argument<Int>("maxPages") ?: DEFAULT_PAGES).coerceAtLeast(1)
        val session = call.argument<Int>("session")

        executor.execute {
            fun reply(block: () -> Unit) = mainHandler.post(block)
            try {
                val file = File(path)
                val value = when (call.method) {
                    "renderPdf" -> {
                        val width = (call.argument<Int>("width") ?: DEFAULT_WIDTH).coerceIn(1, MAX_WIDTH)
                        withRenderer(file, password, session) { render(it, width, firstPage, maxPages) }
                    }
                    "pageSizes" -> withRenderer(file, password, session) { pageSizes(it) }
                    else -> {
                        if (!modern) throw UnsupportedOperationException("PDF search needs Android 15+")
                        withRenderer(file, password, session) {
                            search(
                                it, call.argument<String>("query") ?: "",
                                call.argument<Boolean>("caseSensitive") ?: false,
                                call.argument<Boolean>("wholeWord") ?: false, firstPage, maxPages,
                            )
                        }
                    }
                }
                reply { result.success(value) }
            } catch (e: SecurityException) {
                // Protected: missing or wrong password (or this renderer can't take one).
                val code = if (password.isNullOrEmpty()) "PASSWORD_REQUIRED" else "PASSWORD_INCORRECT"
                reply { result.error(code, e.message, null) }
            } catch (e: UnsupportedOperationException) {
                reply { result.error("UNSUPPORTED", e.message, null) }
            } catch (e: Exception) {
                Log.w(TAG, "Unable to ${call.method} $path", e)
                reply { result.success(null) }
            }
        }
    }

    @SuppressLint("NewApi") // LoadParams only when `modern`
    private fun open(file: File, password: String?): OpenPdf {
        val fd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        try {
            val renderer = if (modern && !password.isNullOrEmpty()) {
                PdfRenderer(fd, LoadParams.Builder().setPassword(password).build())
            } else {
                PdfRenderer(fd)
            }
            return OpenPdf(fd, renderer)
        } catch (e: Exception) {
            fd.close()
            throw e
        }
    }

    /** [block] on the file's renderer: the session's open one, or opened just for this call. */
    private fun <T> withRenderer(file: File, password: String?, session: Int?, block: (PdfRenderer) -> T): T =
        if (session != null) {
            block(documents.get(session, file.path, password) { open(file, password) }.renderer)
        } else {
            open(file, password).use { block(it.renderer) }
        }

    private fun pageSizes(renderer: PdfRenderer): Map<String, Any> = mapOf(
        "pageCount" to renderer.pageCount,
        "aspectRatios" to (0 until renderer.pageCount).map { index ->
            renderer.openPage(index).use { it.height.toDouble() / it.width }
        },
    )

    private fun render(renderer: PdfRenderer, width: Int, firstPage: Int, maxPages: Int): Map<String, Any> =
        run {
            val end = minOf(renderer.pageCount, firstPage + maxPages)
            val aspectRatios = mutableListOf<Double>()
            val pages = (firstPage until end).map { index ->
                renderer.openPage(index).use { page ->
                    aspectRatios.add(page.height.toDouble() / page.width)
                    val height = width * page.height / page.width
                    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                    bitmap.eraseColor(Color.WHITE) // PDFs are transparent by default
                    page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    ByteArrayOutputStream().use { out ->
                        bitmap.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, out)
                        bitmap.recycle()
                        out.toByteArray()
                    }
                }
            }
            mapOf("pageCount" to renderer.pageCount, "pages" to pages, "aspectRatios" to aspectRatios)
        }

    /**
     * Matches are found in the page text with the same rules as the Dart, Swift and JS
     * sides ([findMatches]); the renderer's own search only supplies their rectangles,
     * looked up by start index.
     */
    @SuppressLint("NewApi") // only when `modern`
    private fun search(
        renderer: PdfRenderer, query: String, caseSensitive: Boolean, wholeWord: Boolean,
        firstPage: Int, maxPages: Int,
    ): Map<String, Any> = run {
        val end = minOf(renderer.pageCount, firstPage + maxPages)
        val matches = mutableListOf<Map<String, Any>>()
        for (index in firstPage until end) {
            renderer.openPage(index).use { page ->
                val text = page.textContents.joinToString("") { it.text ?: "" }
                val found = findMatches(text, query, caseSensitive, wholeWord)
                if (found.isEmpty()) return@use
                val boundsByStart = HashMap<Int, List<android.graphics.RectF>>()
                for (variant in found.map { text.substring(it.first, it.last + 1) }.toSet()) {
                    for (bounds in page.searchText(variant)) {
                        boundsByStart.putIfAbsent(bounds.textStartIndex, bounds.bounds)
                    }
                }
                val w = page.width.toDouble()
                val h = page.height.toDouble()
                for (range in found) {
                    val rects = boundsByStart[range.first].orEmpty().flatMap {
                        listOf(it.left / w, it.top / h, it.right / w, it.bottom / h)
                    }
                    matches.add(mapOf("page" to index, "rects" to rects))
                }
            }
        }
        mapOf("pageCount" to renderer.pageCount, "matches" to matches)
    }

    companion object {
        private const val CHANNEL = "document_preview"
        private const val TAG = "DocumentPreviewPlugin"
        private const val DEFAULT_WIDTH = 720
        private const val MAX_WIDTH = 1440
        private const val DEFAULT_PAGES = 10
        private const val JPEG_QUALITY = 90

        /** Renderer with passwords and text search: Android 15, or 12+ with SDK extension 13. */
        val modern: Boolean =
            Build.VERSION.SDK_INT >= 35 ||
                (Build.VERSION.SDK_INT >= 30 && SdkExtensions.getExtensionVersion(Build.VERSION_CODES.S) >= 13)

        private fun isWordChar(c: Char) = c.isLetterOrDigit() || c == '_'

        /**
         * Non-overlapping matches of [query] in [text], as index ranges. Same rules on every
         * platform: case-insensitive unless [caseSensitive]; with [wholeWord], the match must
         * not touch a letter, digit or underscore on either side.
         */
        fun findMatches(text: String, query: String, caseSensitive: Boolean, wholeWord: Boolean): List<IntRange> {
            if (query.isEmpty()) return emptyList()
            val options = if (caseSensitive) emptySet() else setOf(RegexOption.IGNORE_CASE)
            return Regex(Regex.escape(query), options).findAll(text).map { it.range }.filter { r ->
                !wholeWord || (
                    (r.first == 0 || !isWordChar(text[r.first - 1])) &&
                        (r.last + 1 >= text.length || !isWordChar(text[r.last + 1]))
                    )
            }.toList()
        }
    }
}
