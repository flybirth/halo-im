package buzz.linkx.linkx_flutter

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.net.Uri
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Foreground ring only. Background incoming calls remain owned by push service;
 * media SDKs own communication audio focus, never a music-player session. */
class LinkxCallAudio(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "linkx/call_audio")
    private var player: MediaPlayer? = null
    private var requested = false
    private var ringback = false
    private var foreground = false
    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY)
                channel.invokeMethod("headset_disconnected", null)
        }
    }
    init {
        ContextCompat.registerReceiver(context, noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), ContextCompat.RECEIVER_NOT_EXPORTED)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ring" -> { requested = call.arguments == true; update(); result.success(null) }
                "ringback" -> { ringback = call.arguments == true; update(); result.success(null) }
                "stop" -> { requested = false; ringback = false; update(); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }
    fun foreground(value: Boolean) { foreground = value; update() }
    private fun update() {
        val incoming = requested && foreground
        val outgoing = ringback && foreground && !incoming
        if (!incoming && !outgoing) { player?.release(); player = null; return }
        if (player != null) return
        // Respect system ring volume, silent mode, DND and existing audio route.
        if (context.getSystemService(AudioManager::class.java).ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        try {
            val media = MediaPlayer()
            player = media
            media.apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(if (incoming) AudioAttributes.USAGE_NOTIFICATION_RINGTONE else AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build(),
                )
                setDataSource(context, Uri.parse("android.resource://${context.packageName}/${R.raw.linkx_call_ringtone}"))
                isLooping = true
                setOnErrorListener { _, _, _ -> player?.release(); player = null; true }
                prepare()
                start()
            }
        } catch (_: Exception) { player?.release(); player = null }
    }
    fun dispose() {
        requested = false; ringback = false; update()
        channel.setMethodCallHandler(null)
        try { context.unregisterReceiver(noisy) } catch (_: Exception) { }
    }
}
