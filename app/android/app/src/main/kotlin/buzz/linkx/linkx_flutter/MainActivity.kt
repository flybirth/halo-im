package buzz.linkx.linkx_flutter

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.media.MediaMetadataRetriever
import android.media.AudioManager
import android.graphics.Bitmap
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import android.content.Intent
import android.content.Context
import android.os.Bundle
import android.os.Build
import android.net.Uri
import android.provider.Settings
import android.view.WindowManager
import android.content.pm.PackageManager

class MainActivity : FlutterActivity() {
    private val shellScreen by lazy { LinkxShellScreen(this) }
    private var shellAudioMode: Int? = null
    private val mediaWorker = Executors.newSingleThreadExecutor()
    private var callAudio: LinkxCallAudio? = null
    private var pendingSavePath: String? = null
    private var pendingSaveName: String? = null
    private var pendingSaveKind: String? = null
    private var pendingSaveResult: MethodChannel.Result? = null

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(LinkxLocale.activityContext(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        LinkxLocale.syncApplicationLanguage(this)
        presentIncomingCall(intent)
        super.onCreate(savedInstanceState)
    }

    private fun presentIncomingCall(source: Intent?) {
        val payload = source?.getStringExtra("linkx_push_payload") ?: ""
        val action = source?.getStringExtra("linkx_call_action") ?: ""
        if (action != "accept" && action != "reject" && !payload.contains("\"event_type\":\"call_invite\"") && !payload.contains("\"type\":\"call_invite\"")) return
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
    }

    private fun releaseLockScreenCall() {
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(false)
            setTurnScreenOn(false)
        } else {
            @Suppress("DEPRECATION")
            window.clearFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        callAudio = LinkxCallAudio(this, flutterEngine.dartExecutor.binaryMessenger)
        LinkxPush.channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "linkx/push").apply {
            setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "configure" -> { LinkxPush.configure(this@MainActivity, call.arguments as Map<*, *>); result.success(null) }
                        "status" -> result.success(LinkxPush.status(this@MainActivity))
                        "stop" -> { LinkxPush.stop(this@MainActivity); result.success(null) }
                        "ackPending" -> {
                            val expected = call.arguments as? String
                            val prefs = LinkxPush.prefs(this@MainActivity)
                            if (prefs.getString("pending", "") == expected) {
                                prefs.edit().remove("pending").remove("pending_action").apply()
                            }
                            result.success(null)
                        }
                        "setBadge" -> {
                            val count = when (val value = call.arguments) {
                                is Int -> value
                                is Long -> value.toInt()
                                else -> 0
                            }
                            LinkxPush.setBadge(this@MainActivity, count)
                            result.success(null)
                        }
                        "setOpenConversation" -> {
                            LinkxPush.setOpenConversation(this@MainActivity, call.arguments as? String ?: "")
                            result.success(null)
                        }
                        "clearConversationNotification" -> {
                            LinkxPush.clearConversationNotification(this@MainActivity, call.arguments as? String ?: "")
                            result.success(null)
                        }
                        "notifyMessage" -> {
                            LinkxPush.notifyMessage(this@MainActivity, call.arguments as? Map<*, *>)
                            result.success(null)
                        }
                        "clearCall" -> {
                            if (LinkxPush.prefs(this@MainActivity).getBoolean("enabled", false)) startService(Intent(this@MainActivity, LinkxPushService::class.java).putExtra("cancel_call", true))
                            result.success(null)
                        }
                        "settings" -> { openNotificationSettings(); result.success(null) }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) { result.error("push_failed", "通知服务暂不可用，请稍后重试", null) }
            }
        }
        LinkxPush.capture(this, intent)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "linkx/screen-awake")
            .setMethodCallHandler { call, result ->
                if (call.method != "keepScreenOn") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (call.argument<Boolean>("on") == true) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(null)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "linkx/media")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shellScreenStart" -> {
                        try { result.success(shellScreen.start()) }
                        catch (_: Exception) { result.error("screen_unavailable", "无法启动屏幕共享", null) }
                        return@setMethodCallHandler
                    }
                    "shellScreenFrame" -> {
                        val id = call.arguments as? Int
                        if (id == null) result.error("screen_invalid", null, null)
                        else result.success(shellScreen.frame(id))
                        return@setMethodCallHandler
                    }
                    "shellScreenStop" -> {
                        shellScreen.stop(call.arguments as? Int)
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    "shellSpeaker" -> {
                        setShellSpeaker(call.arguments as? Boolean)
                        result.success(null)
                        return@setMethodCallHandler
                    }
                }
                if (call.method == "screenSession") {
                    if (call.argument<Boolean>("active") == true) {
                        LinkxScreenService.start(this) { ready ->
                            if (ready) result.success(null)
                            else result.error("screen_session_failed", "请重新允许屏幕共享", null)
                        }
                    } else { stopService(Intent(this, LinkxScreenService::class.java)); result.success(null) }
                    return@setMethodCallHandler
                }
                if (call.method == "speakerRoute") {
                    LinkxCallService.speaker(this, call.argument<Boolean>("speaker") == true)
                    result.success(null)
                    return@setMethodCallHandler
                }
                if (call.method == "liveSpeaker") {
                    LinkxLiveSpeaker.setLocked(this, call.argument<Boolean>("locked") == true)
                    result.success(null)
                    return@setMethodCallHandler
                }
                if (call.method == "callSession") {
                    try {
                        if (call.argument<Boolean>("active") == true) {
                            presentIncomingCall(intent)
                            if (Build.VERSION.SDK_INT >= 27) {
                                setShowWhenLocked(true)
                                setTurnScreenOn(true)
                            }
                            LinkxCallService.start(
                                this,
                                call.argument<Boolean>("video") == true,
                                call.argument<Boolean>("captureMic") != false,
                            ) { ready ->
                                if (ready) result.success(null)
                                else result.error("call_session_failed", "请返回应用前台并允许麦克风/摄像头权限", null)
                            }
                        } else {
                            LinkxCallService.stop(this)
                            releaseLockScreenCall()
                            result.success(null)
                        }
                    } catch (_: Exception) { result.error("call_session_failed", "请返回应用前台开启通话", null) }
                    return@setMethodCallHandler
                }
                if (call.method == "saveToDevice") {
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name") ?: ""
                    val kind = call.argument<String>("kind") ?: "file"
                    if (path.isNullOrBlank()) {
                        result.error("save_failed", "没有可保存的文件", null)
                        return@setMethodCallHandler
                    }
                    if (Build.VERSION.SDK_INT < 29 &&
                        checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
                        pendingSaveResult?.error("save_failed", "请再试一次", null)
                        pendingSavePath = path
                        pendingSaveName = name
                        pendingSaveKind = kind
                        pendingSaveResult = result
                        requestPermissions(arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE), 4401)
                        return@setMethodCallHandler
                    }
                    writeSave(path, name, kind, result)
                    return@setMethodCallHandler
                }
                if (call.method != "videoThumbnail") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")
                val directory = call.argument<String>("directory")
                if (path.isNullOrBlank() || directory.isNullOrBlank()) {
                    result.error("invalid_path", "未找到本地视频，请重新选择", null)
                    return@setMethodCallHandler
                }
                mediaWorker.execute {
                    var retriever: MediaMetadataRetriever? = null
                    var frame: Bitmap? = null
                    var thumbnail: Bitmap? = null
                    var output: File? = null
                    try {
                        val reader = MediaMetadataRetriever()
                        retriever = reader
                        reader.setDataSource(path)
                        val width = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
                        val height = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
                        // Decode a thumbnail directly instead of allocating an
                        // entire 4K/8K frame before resizing it on newer phones.
                        frame = if (Build.VERSION.SDK_INT >= 27 && width > 0 && height > 0) {
                            val ratio = minOf(1.0, 640.0 / maxOf(width, height))
                            reader.getScaledFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                                maxOf(1, (width * ratio).toInt()), maxOf(1, (height * ratio).toInt()))
                        } else reader.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                        frame = frame
                            ?: error("No decodable video frame")
                        val scale = minOf(1.0, 640.0 / maxOf(frame!!.width, frame!!.height))
                        thumbnail = Bitmap.createScaledBitmap(frame!!,
                            maxOf(1, (frame!!.width * scale).toInt()),
                            maxOf(1, (frame!!.height * scale).toInt()), true)
                        // The caller supplies an app-owned destination, never a public file path.
                        val destination = File(directory).canonicalFile
                        val appRoot = File(applicationInfo.dataDir).canonicalFile
                        // java.nio.file/File.toPath require API 26; minSdk is 24.
                        // Canonical paths resolve symlinks and the separator
                        // prevents accepting a sibling with the same prefix.
                        require(destination.path.startsWith(appRoot.path + File.separator))
                        output = File(destination, "video-${UUID.randomUUID()}.jpg")
                        output!!.outputStream().use { require(thumbnail!!.compress(Bitmap.CompressFormat.JPEG, 80, it)) }
                        val savedPath = output!!.absolutePath
                        runOnUiThread { result.success(savedPath) }
                    } catch (error: Exception) {
                        output?.delete()
                        runOnUiThread { result.error("thumbnail_failed", "无法读取视频预览，请重新选择视频", null) }
                    } catch (_: OutOfMemoryError) {
                        output?.delete()
                        runOnUiThread { result.error("thumbnail_failed", "视频分辨率过高，请选择较小的视频后重试", null) }
                    } finally {
                        if (thumbnail !== frame) thumbnail?.recycle()
                        frame?.recycle()
                        try { retriever?.release() } catch (_: Exception) { }
                    }
                }
            }
    }

    private fun writeSave(path: String, name: String, kind: String, result: MethodChannel.Result) {
        mediaWorker.execute {
            try {
                val where = LinkxMediaSave.save(this, path, name, kind)
                runOnUiThread { result.success(where) }
            } catch (_: Exception) {
                runOnUiThread { result.error("save_failed", "无法保存到手机", null) }
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode != 4401) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults)
            return
        }
        val result = pendingSaveResult
        val path = pendingSavePath
        val name = pendingSaveName ?: ""
        val kind = pendingSaveKind ?: "file"
        pendingSaveResult = null
        pendingSavePath = null
        pendingSaveName = null
        pendingSaveKind = null
        if (result == null || path == null) return
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            result.error("save_failed", "请允许存储权限后再保存", null)
            return
        }
        writeSave(path, name, kind, result)
    }

    private fun openNotificationSettings() {
        // Notification-specific settings were added in API 26. Android 7 and
        // vendor builds without that screen can always use app details.
        if (Build.VERSION.SDK_INT >= 26) {
            try {
                startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                return
            } catch (_: android.content.ActivityNotFoundException) { }
        }
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:$packageName")))
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!shellScreen.activityResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    @Suppress("DEPRECATION")
    private fun setShellSpeaker(speaker: Boolean?) {
        val audio = getSystemService(AudioManager::class.java) ?: return
        if (speaker == null) {
            val previous = shellAudioMode ?: return
            shellAudioMode = null
            if (Build.VERSION.SDK_INT >= 31) audio.clearCommunicationDevice()
            audio.isSpeakerphoneOn = false
            audio.mode = previous
            return
        }
        if (shellAudioMode == null) shellAudioMode = audio.mode
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        LinkxCallService.speaker(this, speaker)
    }

    override fun onDestroy() {
        shellScreen.stop()
        setShellSpeaker(null)
        callAudio?.dispose(); callAudio = null
        LinkxPush.channel = null
        mediaWorker.shutdown()
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        presentIncomingCall(intent)
        LinkxPush.capture(this, intent)
    }
    override fun onResume() {
        super.onResume(); LinkxPush.foreground = true
        // Transfer a background ringtone to the foreground owner, not two loops.
        LinkxPush.start(this, cancelCall = true)
        callAudio?.foreground(true)
    }
    override fun onPause() { LinkxPush.foreground = false; callAudio?.foreground(false); super.onPause() }
}
