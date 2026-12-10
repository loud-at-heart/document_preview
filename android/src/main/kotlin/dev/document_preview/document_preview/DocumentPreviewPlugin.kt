package dev.document_preview.document_preview

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * Renders the pages of a local PDF to JPEG bytes with the platform [PdfRenderer], so the
 * preview needs no PDF package. `renderPdf(path, width, firstPage, maxPages)` resolves
 * with `{pageCount, pages, aspectRatios}` for that run of pages, or null when the file can't be rendered (corrupt, password
 * protected...). Dart side: DocumentRenderer in lib/src/renderer.dart.
 */
class DocumentPreviewPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private var channel: MethodChannel? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "renderPdf") return result.notImplemented()
        val path = call.argument<String>("path")
            ?: return result.error("INVALID_ARGS", "path is required", null)
        val width = (call.argument<Int>("width") ?: DEFAULT_WIDTH).coerceIn(1, MAX_WIDTH)
        val firstPage = (call.argument<Int>("firstPage") ?: 0).coerceAtLeast(0)
        val maxPages = (call.argument<Int>("maxPages") ?: DEFAULT_PAGES).coerceAtLeast(1)

        executor.execute {
            val rendered = try {
                render(File(path), width, firstPage, maxPages)
            } catch (e: Exception) {
                Log.w(TAG, "Unable to render $path", e)
                null
            }
            mainHandler.post { result.success(rendered) }
        }
    }

    // ponytail: reopens the file per call; cache the renderer if batch latency shows up.
    private fun render(file: File, width: Int, firstPage: Int, maxPages: Int): Map<String, Any> =
        ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
            PdfRenderer(fd).use { renderer ->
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
        }

    companion object {
        private const val CHANNEL = "document_preview"
        private const val TAG = "DocumentPreviewPlugin"
        private const val DEFAULT_WIDTH = 720
        private const val MAX_WIDTH = 1440
        private const val DEFAULT_PAGES = 10
        private const val JPEG_QUALITY = 90
    }
}
