package buzz.linkx.linkx_flutter

import android.app.*
import android.content.*
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.net.ConnectivityManager
import android.net.Network
import android.net.Uri
import android.os.*
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodChannel
import okhttp3.*
import org.json.JSONObject
import java.security.KeyStore
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Same auth / ready / event / ack / ping protocol as Linkx-KeepAlive. */
object LinkxPush {
    private const val KEY = "linkx_flutter_push_aes"
    @Volatile var foreground = false
    @Volatile var openConversation = ""
    @Volatile internal var serviceRequested = false
    var channel: MethodChannel? = null
    fun prefs(context: Context) = context.getSharedPreferences("linkx_flutter_push", Context.MODE_PRIVATE)
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(KEY, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(KEY, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    fun credential(context: Context): String = try {
        val parts = prefs(context).getString("credential", "")!!.split('.')
        if (parts.size != 2) "" else Cipher.getInstance("AES/GCM/NoPadding").run {
            init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)))
            String(doFinal(Base64.decode(parts[1], Base64.NO_WRAP)), Charsets.UTF_8)
        }
    } catch (_: Exception) { "" }
    fun configure(context: Context, args: Map<*, *>) {
        val gateway = args["gateway"] as? String ?: error("Missing gateway")
        val uri = Uri.parse(gateway)
        require(uri.scheme == "wss" && !uri.host.isNullOrBlank() && uri.userInfo.isNullOrEmpty())
        val token = args["token"] as? String ?: error("Missing push credential")
        require(token.isNotEmpty())
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        val encrypted = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + "." + Base64.encodeToString(cipher.doFinal(token.toByteArray()), Base64.NO_WRAP)
        val prefs = prefs(context)
        val user = args["user_id"] as? String ?: error("Missing user")
        require(user.isNotEmpty())
        val editor = prefs.edit()
        if (prefs.getString("user_id", "") != user) {
            // Reconfigure the live service; stopService + immediate foreground
            // start can target the same ServiceRecord while it is shutting down.
            editor.clear()
            openConversation = ""
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancelAll()
        }
        editor.putString("gateway", gateway).putString("credential", encrypted)
            .putString("user_id", user).putString("device_id", args["device_id"] as? String ?: "")
            .putBoolean("enabled", true).commit()
        start(context, refresh = true)
    }
    fun start(context: Context, refresh: Boolean = false, cancelCall: Boolean = false) {
        if (!prefs(context).getBoolean("enabled", false)) return
        val intent = Intent(context, LinkxPushService::class.java)
            .putExtra("refresh", refresh).putExtra("cancel_call", cancelCall)
        val previouslyRequested = serviceRequested
        serviceRequested = true
        try {
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
        } catch (_: Exception) {
            serviceRequested = previouslyRequested
            prefs(context).edit().putString("state", "background_restricted").apply()
        }
    }
    fun stop(context: Context) {
        openConversation = ""
        prefs(context).edit().clear().commit()
        if (serviceRequested) {
            try {
                // Serialize stop with pending starts. onStartCommand reconciles
                // the latest enabled state and stops only its own startId.
                context.startService(Intent(context, LinkxPushService::class.java))
            } catch (_: Exception) {
                // Never create a new FGS just to stop it. A live heartbeat also
                // observes disabled preferences and stops the existing service.
            }
        }
        (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancelAll()
    }
    fun messageNotificationId(conversation: String) = ("message:$conversation").hashCode() and 0x7fffffff
    fun setBadge(context: Context, count: Int) {
        if (count <= 0) clearMessageNotifications(context)
    }
    fun setOpenConversation(context: Context, id: String) {
        openConversation = id
        if (id.isNotEmpty()) clearConversationNotification(context, id)
    }
    fun clearConversationNotification(context: Context, conversation: String) {
        if (conversation.isEmpty()) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val id = messageNotificationId(conversation)
        manager.cancel(id)
        val prefs = prefs(context)
        val next = HashSet(prefs.getStringSet("message_notifications", emptySet()) ?: emptySet())
        next.remove(id.toString())
        prefs.edit().putStringSet("message_notifications", next).apply()
    }
    fun clearMessageNotifications(context: Context) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 23) {
            for (item in manager.activeNotifications) {
                if (item.id == 7100) continue
                if (Build.VERSION.SDK_INT >= 26 && item.notification.channelId != "linkx_messages") continue
                if (Build.VERSION.SDK_INT < 26) continue
                manager.cancel(item.id)
            }
        }
        val prefs = prefs(context)
        val ids = prefs.getStringSet("message_notifications", emptySet()) ?: emptySet()
        for (raw in ids) raw.toIntOrNull()?.let { manager.cancel(it) }
        prefs.edit().remove("message_notifications").apply()
    }
    fun rememberMessageNotification(context: Context, id: Int) {
        val prefs = prefs(context)
        val next = HashSet(prefs.getStringSet("message_notifications", emptySet()) ?: emptySet())
        next.add(id.toString())
        prefs.edit().putStringSet("message_notifications", next).apply()
    }
    fun notifyMessage(context: Context, args: Map<*, *>?) {
        if (args == null) return
        val conversation = args["conversation_id"] as? String ?: return
        if (conversation.isEmpty() || conversation == openConversation) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!manager.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        if (Build.VERSION.SDK_INT >= 26) {
            if (manager.getNotificationChannel("linkx_messages") == null) {
                manager.createNotificationChannel(NotificationChannel("linkx_messages", "聊天消息", NotificationManager.IMPORTANCE_HIGH).apply { enableVibration(true) })
            }
            if (manager.getNotificationChannel("linkx_messages")?.importance == NotificationManager.IMPORTANCE_NONE) return
        }
        val title = (args["title"] as? String)?.ifBlank { "Halo" } ?: "Halo"
        val body = (args["body"] as? String)?.ifBlank { "收到一条新消息" } ?: "收到一条新消息"
        val owner = args["user_id"] as? String ?: prefs(context).getString("user_id", "") ?: ""
        val id = messageNotificationId(conversation)
        val payload = JSONObject().put("event_type", "message").put("conversation_id", conversation)
            .put("title", title).put("body", body).put("user_id", owner).toString()
        val intent = Intent(context, MainActivity::class.java).setData(Uri.parse("linkx://${context.packageName}/push/$id"))
            .putExtra("linkx_push_payload", payload).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = PendingIntent.getActivity(context, id, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, "linkx_messages") else Notification.Builder(context))
            .setSmallIcon(R.drawable.ic_notification).setContentTitle(title).setContentText(body)
            .setContentIntent(pending).setAutoCancel(true).setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setPriority(Notification.PRIORITY_HIGH)
        try {
            manager.notify(id, notification.build())
            rememberMessageNotification(context, id)
        } catch (_: SecurityException) { }
    }
    fun capture(context: Context, intent: Intent?) {
        val payload = intent?.getStringExtra("linkx_push_payload") ?: return
        intent.removeExtra("linkx_push_payload")
        try {
            val event = JSONObject(payload)
            if (event.optString("user_id") != prefs(context).getString("user_id", "")) return
            val action = intent.getStringExtra("linkx_call_action") ?: ""
            val edit = prefs(context).edit().putString("pending", payload)
            if (action == "accept" || action == "reject") edit.putString("pending_action", action)
            else edit.remove("pending_action")
            edit.commit()
            channel?.invokeMethod("pending", null)
        } catch (_: Exception) { }
    }
    fun status(context: Context): Map<String, Any> {
        val prefs = prefs(context)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val allowed = manager.areNotificationsEnabled()
        fun channelEnabled(id: String): Boolean = if (Build.VERSION.SDK_INT >= 26) {
            manager.getNotificationChannel(id)?.importance != NotificationManager.IMPORTANCE_NONE
        } else allowed
        return mapOf("state" to (prefs.getString("state", "disabled") ?: "disabled"),
            "enabled" to prefs.getBoolean("enabled", false), "notification_permission" to allowed,
            "message_channel_enabled" to channelEnabled("linkx_messages"),
            "call_channel_enabled" to channelEnabled("linkx_calls"),
            "token" to credential(context), "pending" to (prefs.getString("pending", "") ?: ""),
            "pending_action" to (prefs.getString("pending_action", "") ?: ""))
    }
}

class LinkxPushService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    // TLS/client initialization must not consume the foreground promotion window.
    private val clientHolder = lazy {
        OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).readTimeout(0, TimeUnit.SECONDS)
            .pingInterval(25, TimeUnit.SECONDS).build()
    }
    private val client by clientHolder
    private var socket: WebSocket? = null
    private var ready = false
    private var rejected = false
    private var stopped = false
    private var lastStartId = 0
    private var networkRegistered = false
    private var lastActivity = 0L
    private var attempt = 0
    private var ringtone: MediaPlayer? = null
    private var ringingId = 0
    private var ringingRoom = ""
    private val prefs get() = LinkxPush.prefs(this)
    private val notifications get() = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
    private val network = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) { handler.post { if (socket == null && !stopped) connect() } }
        override fun onLost(network: Network) { handler.post { if (!stopped) { reset(); scheduleReconnect() } } }
    }
    private val heartbeat = object : Runnable {
        override fun run() {
            if (stopped) return
            if (!prefs.getBoolean("enabled", false) || prefs.getString("user_id", "").isNullOrBlank()) {
                stopConnection(lastStartId)
                return
            }
            if (socket == null) connect()
            else if (System.currentTimeMillis() - lastActivity > if (ready) 75000 else 20000) { reset(); scheduleReconnect() }
            else if (ready) socket?.send(JSONObject().put("type", "ping").put("time", System.currentTimeMillis()).toString())
            handler.postDelayed(this, 25000)
        }
    }
    private val reconnect = Runnable { connect() }
    private val stopRinging = Runnable { cancelCall() }
    override fun onCreate() {
        super.onCreate()
        LinkxPush.serviceRequested = true
    }
    private fun createChannels() {
        if (Build.VERSION.SDK_INT >= 26) {
            notifications.createNotificationChannel(NotificationChannel("linkx_connection", "消息通知服务", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
            notifications.createNotificationChannel(NotificationChannel("linkx_messages", "聊天消息", NotificationManager.IMPORTANCE_HIGH).apply { enableVibration(true) })
            notifications.createNotificationChannel(NotificationChannel("linkx_calls", "语音和视频来电", NotificationManager.IMPORTANCE_HIGH).apply { enableVibration(true); setSound(null, null) })
        }
    }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStartId = startId
        // Every foreground-start request needs promotion, including requests
        // delivered to an existing instance or followed immediately by logout.
        if (!promoteForeground(startId)) return START_NOT_STICKY
        if (!prefs.getBoolean("enabled", false) || prefs.getString("user_id", "").isNullOrBlank() || LinkxPush.credential(this).isEmpty()) {
            stopConnection(startId)
            return START_NOT_STICKY
        }
        stopped = false
        if (intent?.getBooleanExtra("refresh", false) == true) { rejected = false; cancelCall(); reset() }
        if (intent?.getBooleanExtra("cancel_call", false) == true) cancelCall()
        if (!networkRegistered) {
            try {
                (getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager).registerDefaultNetworkCallback(network)
                networkRegistered = true
            } catch (_: Exception) { /* Heartbeat/reconnect still operate without network callbacks. */ }
        }
        connect()
        handler.removeCallbacks(heartbeat)
        handler.post(heartbeat)
        return START_STICKY
    }
    private fun promoteForeground(startId: Int): Boolean {
        return try {
            // Channel creation is also a platform operation. Keep failures in
            // the promotion failure path instead of crashing from onCreate.
            createChannels()
            val launch = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            startForeground(7100, builder("linkx_connection").setSmallIcon(R.drawable.ic_notification)
                .setContentTitle("Halo").setContentText("接收新消息和来电通知").setContentIntent(launch).setOngoing(true).build())
            true
        } catch (_: Exception) {
            stopConnection(startId)
            state("background_restricted")
            false
        }
    }
    private fun stopConnection(startId: Int) {
        stopped = true
        handler.removeCallbacks(heartbeat)
        handler.removeCallbacks(reconnect)
        reset()
        cancelCall()
        // Do not tear down a newer start waiting in Android's service queue.
        if (stopSelfResult(startId)) {
            if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE) else stopForeground(true)
        }
    }
    private fun builder(channel: String) = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, channel) else Notification.Builder(this)
    override fun onBind(intent: Intent?): IBinder? = null
    private fun state(value: String) { prefs.edit().putString("state", value).apply() }
    private fun connect() {
        if (stopped || rejected || socket != null || !prefs.getBoolean("enabled", false)) return
        val gateway = prefs.getString("gateway", "") ?: ""
        if (!gateway.startsWith("wss://") || LinkxPush.credential(this).isEmpty()) { state("unauthorized"); return }
        state("connecting"); lastActivity = System.currentTimeMillis()
        try {
            socket = client.newWebSocket(Request.Builder().url(gateway).build(), object : WebSocketListener() {
                override fun onOpen(ws: WebSocket, response: Response) { handler.post {
                    if (socket !== ws) return@post
                    state("authenticating")
                    ws.send(JSONObject().put("type", "auth").put("protocol", 1).put("token", LinkxPush.credential(this@LinkxPushService))
                        .put("device_id", prefs.getString("device_id", "")).toString())
                } }
                override fun onMessage(ws: WebSocket, text: String) { handler.post {
                    if (socket !== ws || stopped) return@post
                    lastActivity = System.currentTimeMillis()
                    try {
                        val frame = JSONObject(text)
                        when (frame.optString("type")) {
                            "ready" -> { ready = true; attempt = 0; state("connected") }
                            "event" -> {
                                if (!ready) return@post
                                val event = frame.optJSONObject("event") ?: return@post
                                if (handleEvent(event)) {
                                    ws.send(JSONObject().put("type", "ack").put("event_id", event.optString("event_id")).toString())
                                }
                            }
                        }
                    } catch (_: Exception) { state("invalid_event") }
                } }
                override fun onClosing(ws: WebSocket, code: Int, reason: String) { ws.close(code, reason) }
                override fun onClosed(ws: WebSocket, code: Int, reason: String) { closed(ws, code) }
                override fun onFailure(ws: WebSocket, error: Throwable, response: Response?) { closed(ws, 0) }
            })
        } catch (_: Exception) { reset(); scheduleReconnect() }
    }
    private fun closed(ws: WebSocket, code: Int) { handler.post {
        if (socket !== ws) return@post
        reset()
        if (code == 4401) { rejected = true; state("unauthorized") } else scheduleReconnect()
    } }
    private fun reset() { val previous = socket; socket = null; ready = false; previous?.cancel() }
    private fun scheduleReconnect() {
        if (stopped || rejected) return
        state("reconnecting")
        handler.removeCallbacks(reconnect)
        handler.postDelayed(reconnect, minOf(60000L, 1000L shl minOf(attempt++, 6)))
    }
    // ACK only after posting a notification or intentionally consuming the event.
    private fun handleEvent(event: JSONObject): Boolean {
        if (event.optString("user_id") != prefs.getString("user_id", "")) return false
        val eventId = event.optString("event_id")
        if (eventId.isEmpty()) return false
        val type = event.optString("event_type", "message")
        val conversation = event.optString("conversation_id", eventId)
        if (type == "call_cancelled" || type == "call_update") {
            if (ringingRoom.isEmpty() || ringingRoom == conversation) cancelCall()
            LinkxPush.channel?.invokeMethod("call_event", event.toString())
            return true
        }
        val isCall = type == "call_invite"
        val expires = event.optLong("expires_at", event.optLong("expiresAt", 0)).let { if (it in 1..9999999999L) it * 1000 else it }
        if (isCall && expires > 0 && expires <= System.currentTimeMillis()) return true
        if (LinkxPush.foreground) {
            if (isCall) LinkxPush.channel?.invokeMethod("call_event", event.toString())
            // OpenIM delivers messages to the active UI. Consume the push
            // so a later reconnect does not notify for the same message.
            return true
        }
        val recent = (prefs.getString("processed", "") ?: "").split('\n').filter { it.isNotEmpty() }
        if (recent.contains(eventId)) return true
        // Covers Android 7-12's app switch as well as Android 13+'s runtime
        // permission. Never play our own ringtone for a blocked notification.
        if (!notifications.areNotificationsEnabled() ||
            (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)) {
            state("notifications_denied"); return false
        }
        val channelId = if (isCall) "linkx_calls" else "linkx_messages"
        if (Build.VERSION.SDK_INT >= 26 && notifications.getNotificationChannel(channelId)?.importance == NotificationManager.IMPORTANCE_NONE) return false
        val id = if (isCall) ("call:$conversation").hashCode() and 0x7fffffff else LinkxPush.messageNotificationId(conversation)
        val intent = Intent(this, MainActivity::class.java).setData(Uri.parse("linkx://$packageName/push/$id"))
            .putExtra("linkx_push_payload", event.toString()).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = PendingIntent.getActivity(this, id, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = builder(channelId).setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(event.optString("title", "Halo"))
            .setContentText(event.optString("body", if (isCall) "收到新的通话邀请" else "收到一条新消息"))
            .setContentIntent(pending).setVisibility(Notification.VISIBILITY_PRIVATE)
            .setCategory(if (isCall) Notification.CATEGORY_CALL else Notification.CATEGORY_MESSAGE)
            .setAutoCancel(!isCall).setOngoing(isCall).setPriority(Notification.PRIORITY_HIGH)
        if (isCall) {
            cancelCall(); ringingId = id; ringingRoom = conversation
            val timeout = if (expires > 0) (expires - System.currentTimeMillis()).coerceIn(1000, 90000) else 60000
            if (Build.VERSION.SDK_INT >= 26) notification.setTimeoutAfter(timeout)
            if (Build.VERSION.SDK_INT < 34 || notifications.canUseFullScreenIntent()) notification.setFullScreenIntent(pending, true)
            fun callAction(name: String): PendingIntent {
                val target = Intent(this, MainActivity::class.java)
                    .setData(Uri.parse("linkx://$packageName/call/$conversation/$name"))
                    .putExtra("linkx_push_payload", event.toString())
                    .putExtra("linkx_call_action", name)
                    .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                val requestCode = (name + conversation).hashCode()
                return PendingIntent.getActivity(this, requestCode, target, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            }
            notification.addAction(Notification.Action(0, "接听", callAction("accept")))
            notification.addAction(Notification.Action(0, "拒绝", callAction("reject")))
            handler.postDelayed(stopRinging, timeout)
        }
        try {
            notifications.notify(id, notification.build())
            if (!isCall) LinkxPush.rememberMessageNotification(this, id)
        } catch (_: SecurityException) {
            if (isCall) cancelCall()
            state("notifications_denied")
            return false
        }
        if (isCall) startRingtone()
        prefs.edit().putString("processed", (recent + eventId).takeLast(200).joinToString("\n")).apply()
        state("connected")
        return true
    }
    private fun startRingtone() {
        // Keep background behaviour consistent with foreground calling. A
        // custom MediaPlayer must not bypass silent/vibrate or a quiet channel.
        if (getSystemService(AudioManager::class.java).ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        if (Build.VERSION.SDK_INT >= 26 &&
            (notifications.getNotificationChannel("linkx_calls")?.importance ?: NotificationManager.IMPORTANCE_NONE) < NotificationManager.IMPORTANCE_DEFAULT) return
        try {
            val resource = resources.getIdentifier("linkx_call_ringtone", "raw", packageName)
            if (resource == 0) return
            // Keep ownership even if prepare() throws, so failure can release
            // the partially initialized native player instead of leaking it.
            val player = MediaPlayer()
            ringtone = player
            player.apply {
                setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                setDataSource(this@LinkxPushService, Uri.parse("android.resource://$packageName/$resource")); isLooping = true; prepare(); start()
            }
        } catch (_: Exception) { ringtone?.release(); ringtone = null }
    }
    private fun cancelCall() { handler.removeCallbacks(stopRinging); ringtone?.release(); ringtone = null; if (ringingId != 0) notifications.cancel(ringingId); ringingId = 0; ringingRoom = "" }
    override fun onDestroy() {
        LinkxPush.serviceRequested = false
        stopped = true; handler.removeCallbacksAndMessages(null); reset(); cancelCall()
        if (networkRegistered) {
            try { (getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager).unregisterNetworkCallback(network) } catch (_: Exception) { }
            networkRegistered = false
        }
        if (clientHolder.isInitialized()) { client.dispatcher.executorService.shutdown(); client.connectionPool.evictAll() }
        state("disconnected")
        super.onDestroy()
    }
}

class LinkxBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) LinkxPush.start(context)
    }
}
