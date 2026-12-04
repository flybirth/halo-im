package buzz.linkx.linkx_flutter

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/** Started only by a user-authorized, foreground audio/video join. No auto-answer. */
class LinkxCallService : Service() {
    companion object {
        private data class Pending(val ticket: Long, val ready: (Boolean) -> Unit)
        private val main = Handler(Looper.getMainLooper())
        private var generation = 0L
        private var desiredActive = false
        private var pending: Pending? = null
        private var speakerOn = true

        /** Earpiece is the default once the mode is MODE_IN_COMMUNICATION. */
        fun speaker(context: Context, on: Boolean) {
            speakerOn = on
            val audio = context.getSystemService(AudioManager::class.java) ?: return
            applySpeaker(audio, on)
        }

        private fun applySpeaker(audio: AudioManager, on: Boolean) {
            if (externalRoute(audio)) return
            if (Build.VERSION.SDK_INT >= 31) {
                val type = if (on) AudioDeviceInfo.TYPE_BUILTIN_SPEAKER else AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
                audio.availableCommunicationDevices.firstOrNull { it.type == type }?.let {
                    audio.setCommunicationDevice(it)
                }
            }
            @Suppress("DEPRECATION")
            audio.isSpeakerphoneOn = on
        }

        private fun externalRoute(audio: AudioManager): Boolean {
            if (Build.VERSION.SDK_INT < 31) return false
            return when (audio.communicationDevice?.type) {
                AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                AudioDeviceInfo.TYPE_BLE_HEADSET,
                AudioDeviceInfo.TYPE_WIRED_HEADSET,
                AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                AudioDeviceInfo.TYPE_USB_HEADSET -> true
                else -> false
            }
        }

        /** Completion is emitted by startForeground, never merely by startService. */
        fun start(context: Context, video: Boolean, captureMic: Boolean = true, ready: (Boolean) -> Unit) {
            val previous = pending
            val ticket = ++generation
            desiredActive = true
            speakerOn = true
            pending = Pending(ticket, ready)
            previous?.ready?.invoke(false)
            try {
                ContextCompat.startForegroundService(context, Intent(context, LinkxCallService::class.java)
                    .putExtra("video", video).putExtra("captureMic", captureMic).putExtra("ticket", ticket))
                main.postDelayed({
                    if (pending?.ticket == ticket) stop(context)
                }, 8000L)
            } catch (_: Exception) {
                if (ticket == generation) desiredActive = false
                complete(ticket, false)
            }
        }

        fun stop(context: Context) {
            desiredActive = false
            ++generation
            val callback = pending
            pending = null
            callback?.ready?.invoke(false)
            context.stopService(Intent(context, LinkxCallService::class.java))
        }

        private fun complete(ticket: Long, success: Boolean) {
            if (pending?.ticket != ticket) return
            val callback = pending
            pending = null
            callback?.ready?.invoke(success)
        }
    }

    private var appliedTicket = 0L
    private var previousAudioMode: Int? = null
    private var focusRequest: Any? = null

    private fun enterCallAudioMode() {
        val audio = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        if (previousAudioMode == null) previousAudioMode = audio.mode
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        // This mode plays voice in the earpiece until the speaker is selected.
        applySpeaker(audio, speakerOn)
        // Live playback can still hold music focus. Without communication focus
        // the call is ducked and this phone stays silent.
        if (Build.VERSION.SDK_INT >= 26) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .build()
            focusRequest = request
            audio.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            audio.requestAudioFocus(null, AudioManager.STREAM_VOICE_CALL, AudioManager.AUDIOFOCUS_GAIN)
        }
    }

    private fun leaveCallAudioMode() {
        val audio = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        if (audio != null) {
            if (Build.VERSION.SDK_INT >= 26) {
                (focusRequest as? AudioFocusRequest)?.let { audio.abandonAudioFocusRequest(it) }
            } else {
                @Suppress("DEPRECATION")
                audio.abandonAudioFocus(null)
            }
        }
        focusRequest = null
        if (audio != null && Build.VERSION.SDK_INT >= 31) audio.clearCommunicationDevice()
        @Suppress("DEPRECATION")
        audio?.isSpeakerphoneOn = false
        val previous = previousAudioMode ?: return
        previousAudioMode = null
        audio?.mode = previous
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun allowed(permission: String) =
        checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    /** Promote before any stop. Stopping a startForegroundService that never
     *  reached startForeground kills the process on Android 14+. */
    private fun promote(notification: android.app.Notification, types: Int) {
        if (Build.VERSION.SDK_INT >= 30 && types != 0) {
            startForeground(7120, notification, types)
        } else {
            startForeground(7120, notification)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val ticket = intent?.getLongExtra("ticket", -1L) ?: -1L
        appliedTicket = ticket
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(
            NotificationChannel("linkx_active_call", "进行中的通话", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 7120,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(this, "linkx_active_call")
            .setSmallIcon(R.drawable.ic_notification).setContentTitle("Halo 通话进行中")
            .setContentText("点击返回通话，可关闭麦克风或挂断")
            .setOngoing(true).setOnlyAlertOnce(true).setContentIntent(open)
            .setCategory(NotificationCompat.CATEGORY_CALL).setVisibility(NotificationCompat.VISIBILITY_PRIVATE).build()
        // A capture type without the runtime grant throws SecurityException and
        // used to kill the process. Listening keeps the indicator off.
        var captureMic = intent?.getBooleanExtra("captureMic", true) != false
        var captureCamera = intent?.getBooleanExtra("video", false) == true
        if (captureMic && !allowed(Manifest.permission.RECORD_AUDIO)) captureMic = false
        if (captureCamera && !allowed(Manifest.permission.CAMERA)) captureCamera = false
        var types = 0
        if (captureMic) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        if (captureCamera) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
        if (types == 0 && Build.VERSION.SDK_INT >= 34) {
            types = ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING
        }
        val foreground = try {
            promote(notification, types)
            true
        } catch (_: Exception) {
            try {
                val fallback = if (Build.VERSION.SDK_INT >= 34) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING
                } else 0
                promote(notification, fallback)
                true
            } catch (_: Exception) {
                false
            }
        }
        if (!foreground) {
            if (ticket == generation) desiredActive = false
            complete(ticket, false)
            return START_NOT_STICKY
        }
        if (!desiredActive || ticket != generation) {
            // A cancelled or replaced request must not keep the capture types.
            if (!desiredActive) {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelfResult(startId)
            }
            complete(ticket, false)
            return START_NOT_STICKY
        }
        try {
            enterCallAudioMode()
            complete(ticket, true)
        } catch (_: Exception) {
            if (ticket == generation) desiredActive = false
            complete(ticket, false)
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelfResult(startId)
        }
        // Never resurrect a disconnected call after a process restart.
        return START_NOT_STICKY
    }
    override fun onDestroy() {
        leaveCallAudioMode()
        complete(appliedTicket, false)
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
