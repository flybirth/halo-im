package buzz.linkx.linkx_flutter

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/** Created only after MediaProjection consent, before WebRTC consumes its token. */
class LinkxScreenService : Service() {
    companion object {
        private var completion: ((Boolean) -> Unit)? = null
        fun start(context: Context, ready: (Boolean) -> Unit) {
            if (completion != null) { ready(false); return }
            completion = ready
            try { ContextCompat.startForegroundService(context, Intent(context, LinkxScreenService::class.java)) }
            catch (_: Exception) { completion = null; ready(false) }
        }
        private fun complete(success: Boolean) { val callback = completion; completion = null; callback?.invoke(success) }
    }
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(
            NotificationChannel("linkx_screen_share", "屏幕共享", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 7130, Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(this, "linkx_screen_share")
            .setSmallIcon(R.drawable.ic_notification).setContentTitle("Halo 正在共享屏幕")
            .setContentText("点击返回会议，可停止共享")
            .setOngoing(true).setOnlyAlertOnce(true).setContentIntent(open).build()
        try {
            if (Build.VERSION.SDK_INT >= 29) startForeground(7130, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            else startForeground(7130, notification)
            complete(true)
        } catch (_: Exception) {
            // startForeground never succeeded. stopSelf in that state is the
            // Android 14+ process kill. Promote with a declared non-capture
            // type first, then stop.
            var promoted = false
            try {
                if (Build.VERSION.SDK_INT >= 34) {
                    startForeground(7130, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING)
                } else startForeground(7130, notification)
                promoted = true
            } catch (_: Exception) {}
            complete(false)
            if (promoted) stopSelf()
        }
        return START_NOT_STICKY
    }
    override fun onDestroy() { complete(false); stopForeground(STOP_FOREGROUND_REMOVE); super.onDestroy() }
}
