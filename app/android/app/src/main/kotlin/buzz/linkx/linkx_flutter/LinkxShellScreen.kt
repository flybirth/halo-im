package buzz.linkx.linkx_flutter

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.roundToInt

/** Captures only after Android grants consent. Keeps one frame in memory. */
class LinkxShellScreen(private val activity: Activity) {
    companion object { private const val REQUEST = 4417 }

    private val main = Handler(Looper.getMainLooper())
    private val manager get() = activity.getSystemService(MediaProjectionManager::class.java)
    private var projection: MediaProjection? = null
    private var display: VirtualDisplay? = null
    private var reader: ImageReader? = null
    private var worker: HandlerThread? = null
    private var pickerOpen = false
    private var active = false
    private var serviceReady = false
    private var generation = 0
    private var failure: String? = null
    private val latest = AtomicReference<String?>()

    fun start(): Int {
        check(!active && !pickerOpen) { "Screen capture is already active" }
        val id = ++generation
        active = true
        failure = null
        pickerOpen = true
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(manager.createScreenCaptureIntent(), REQUEST)
        } catch (error: Exception) {
            pickerOpen = false
            stop()
            throw error
        }
        return id
    }

    fun frame(id: Int): Map<String, Any?> {
        if (id != generation || !active) return mapOf("state" to "ended", "reason" to failure)
        return mapOf("state" to "active", "image" to latest.getAndSet(null))
    }

    fun activityResult(request: Int, result: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        pickerOpen = false
        if (!active) return true
        if (result != Activity.RESULT_OK || data == null) {
            stop(reason = "denied")
            return true
        }
        val id = generation
        LinkxScreenService.start(activity) { ready ->
            if (active && id == generation) {
                serviceReady = ready
                if (!ready) stop(reason = "unavailable")
                else try {
                    openProjection(result, data, id)
                } catch (_: Exception) {
                    stop(reason = "unavailable")
                }
            } else if (ready && !active) {
                activity.stopService(Intent(activity, LinkxScreenService::class.java))
            }
        }
        return true
    }

    private fun openProjection(result: Int, data: Intent, id: Int) {
        val capture = manager.getMediaProjection(result, data) ?: error("Projection unavailable")
        projection = capture
        val metrics = activity.resources.displayMetrics
        @Suppress("DEPRECATION")
        val bounds = if (Build.VERSION.SDK_INT >= 30) activity.windowManager.maximumWindowMetrics.bounds else null
        val initialWidth = bounds?.width() ?: metrics.widthPixels
        val initialHeight = bounds?.height() ?: metrics.heightPixels
        fun resize(width: Int, height: Int) {
            if (width <= 0 || height <= 0 || !active || id != generation) return
            val scale = minOf(1.0, 960.0 / maxOf(width, height))
            val w = (width * scale).roundToInt().coerceAtLeast(2)
            val h = (height * scale).roundToInt().coerceAtLeast(2)
            if (reader?.width == w && reader?.height == h) return
            val sink = makeReader(w, h, id)
            val old = reader
            reader = sink
            display?.let {
                it.resize(w, h, metrics.densityDpi)
                it.surface = sink.surface
            } ?: run {
                display = capture.createVirtualDisplay(
                    "Halo meeting", w, h, metrics.densityDpi,
                    DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, sink.surface, null, main,
                )
            }
            old?.let { previous ->
                previous.setOnImageAvailableListener(null, null)
                worker?.let { Handler(it.looper).post { previous.close() } }
            }
        }
        capture.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() { if (id == generation) stop(reason = "system") }
            override fun onCapturedContentResize(width: Int, height: Int) {
                try { resize(width, height) } catch (_: Exception) { stop(reason = "unavailable") }
            }
        }, main)
        resize(initialWidth, initialHeight)
    }

    private fun makeReader(w: Int, h: Int, id: Int): ImageReader {
        val thread = worker ?: HandlerThread("Halo screen capture").apply { start(); worker = this }
        var lastFrame = 0L
        val sink = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
        sink.setOnImageAvailableListener({ source ->
            try {
                source.acquireLatestImage()?.use { image ->
                    val now = SystemClock.elapsedRealtime()
                    if (now - lastFrame < 125 || latest.get() != null) return@use
                    lastFrame = now
                    val plane = image.planes.single()
                    val padded = Bitmap.createBitmap(plane.rowStride / plane.pixelStride, h, Bitmap.Config.ARGB_8888)
                    try {
                        padded.copyPixelsFromBuffer(plane.buffer)
                        val frame = Bitmap.createBitmap(padded, 0, 0, w, h)
                        try {
                            val output = ByteArrayOutputStream()
                            frame.compress(Bitmap.CompressFormat.JPEG, 65, output)
                            val jpeg = output.toByteArray()
                            if (jpeg.size <= 350_000) {
                                val encoded = Base64.encodeToString(jpeg, Base64.NO_WRAP)
                                main.post {
                                    if (active && id == generation && reader === source) {
                                        latest.compareAndSet(null, encoded)
                                    }
                                }
                            }
                        } finally { if (frame !== padded) frame.recycle() }
                    } finally { padded.recycle() }
                }
            } catch (_: Exception) { /* An in-flight callback may see a released reader. */ }
        }, Handler(thread.looper))
        return sink
    }

    fun stop(id: Int? = null, reason: String? = null) {
        if (!active || (id != null && id != generation)) return
        active = false
        failure = reason
        latest.set(null)
        display?.release()
        display = null
        val sink = reader
        reader = null
        sink?.setOnImageAvailableListener(null, null)
        worker?.let { thread ->
            Handler(thread.looper).post { sink?.close() }
            thread.quitSafely()
        } ?: sink?.close()
        worker = null
        val current = projection
        projection = null
        current?.stop()
        if (serviceReady) {
            activity.stopService(Intent(activity, LinkxScreenService::class.java))
        }
        serviceReady = false
    }
}
