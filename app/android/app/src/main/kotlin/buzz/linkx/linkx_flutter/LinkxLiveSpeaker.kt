package buzz.linkx.linkx_flutter

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper

/** Watch playback only. WebRTC opens a voice route, whose default is the
 *  earpiece and the call volume. While locked, the session is media playback
 *  and a bare phone uses the loudspeaker. A headset is left alone. Unlocking
 *  drops the focus we took and does not select the earpiece. */
object LinkxLiveSpeaker {
    private val main = Handler(Looper.getMainLooper())
    private var locked = false
    private var ticket = 0
    private var focus: AudioFocusRequest? = null

    fun setLocked(context: Context, on: Boolean) {
        val app = context.applicationContext
        ticket += 1
        locked = on
        val audio = app.getSystemService(AudioManager::class.java) ?: return
        if (!on) {
            release(audio)
            return
        }
        apply(app)
        val current = ticket
        for (delay in longArrayOf(400, 1200, 2500)) {
            main.postDelayed({
                if (current == ticket && locked) apply(app)
            }, delay)
        }
    }

    private fun apply(context: Context) {
        if (!locked) return
        val audio = context.getSystemService(AudioManager::class.java) ?: return
        audio.mode = AudioManager.MODE_NORMAL
        requestMediaFocus(audio)
        if (externalOutput(audio)) return
        if (Build.VERSION.SDK_INT >= 31) {
            audio.availableCommunicationDevices.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            }?.let { audio.setCommunicationDevice(it) }
        }
        @Suppress("DEPRECATION")
        audio.isSpeakerphoneOn = true
    }

    private fun requestMediaFocus(audio: AudioManager) {
        if (Build.VERSION.SDK_INT < 26 || focus != null) return
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build(),
            )
            .build()
        focus = request
        audio.requestAudioFocus(request)
    }

    private fun release(audio: AudioManager) {
        if (Build.VERSION.SDK_INT >= 26) {
            focus?.let { audio.abandonAudioFocusRequest(it) }
        }
        focus = null
    }

    private fun externalOutput(audio: AudioManager): Boolean {
        if (Build.VERSION.SDK_INT < 23) return false
        return audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { device ->
            when (device.type) {
                AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                AudioDeviceInfo.TYPE_WIRED_HEADSET,
                AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                AudioDeviceInfo.TYPE_USB_DEVICE,
                AudioDeviceInfo.TYPE_USB_HEADSET,
                -> true
                else -> Build.VERSION.SDK_INT >= 31 && (
                    device.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                        device.type == AudioDeviceInfo.TYPE_BLE_SPEAKER
                    )
            }
        }
    }
}
