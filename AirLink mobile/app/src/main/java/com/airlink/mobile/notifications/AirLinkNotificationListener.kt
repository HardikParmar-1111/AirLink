package com.airlink.mobile.notifications

import android.app.Notification
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Base64
import android.util.Log
import androidx.core.app.NotificationManagerCompat
import com.airlink.mobile.network.AirLinkWebSocketManager
import java.io.ByteArrayOutputStream
import java.util.concurrent.ConcurrentHashMap

/**
 * Intercepts incoming notifications and forwards them over WebSocket to the Mac.
 */
class AirLinkNotificationListener : NotificationListenerService() {

    private val replyActionMap = ConcurrentHashMap<String, Notification.Action>()
    private val mediaControllers = mutableListOf<MediaController>()
    private var lastNowPlayingKey: String = ""

    private val mediaCallback = object : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) {
            emitActiveMedia(metadata, null)
        }

        override fun onPlaybackStateChanged(state: PlaybackState?) {
            val s = state?.state ?: return
            if (s == PlaybackState.STATE_PLAYING || s == PlaybackState.STATE_PAUSED || s == PlaybackState.STATE_STOPPED || s == PlaybackState.STATE_NONE) {
                emitActiveMedia(null, state)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        setupMediaSessionListener()
    }

    private fun setupMediaSessionListener() {
        try {
            val msm = getSystemService(Context.MEDIA_SESSION_SERVICE) as? MediaSessionManager ?: return
            val component = ComponentName(this, AirLinkNotificationListener::class.java)
            val sessions = msm.getActiveSessions(component)
            attachControllers(sessions)
            msm.addOnActiveSessionsChangedListener({ updated ->
                if (updated != null) attachControllers(updated)
            }, component)
        } catch (t: Throwable) {
            Log.w(TAG, "MediaSession listener unavailable: ${t.message}")
        }
    }

    private fun attachControllers(controllers: List<MediaController>) {
        mediaControllers.forEach { runCatching { it.unregisterCallback(mediaCallback) } }
        mediaControllers.clear()
        if (controllers.isEmpty()) {
            if (lastNowPlayingKey.isNotEmpty()) {
                lastNowPlayingKey = ""
                AirLinkWebSocketManager.sendNowPlaying("", "", "", false)
            }
            return
        }
        for (controller in controllers) {
            controller.registerCallback(mediaCallback)
            mediaControllers.add(controller)
            if (controller.playbackState?.state == PlaybackState.STATE_PLAYING) {
                emitFromController(controller)
            }
        }
    }

    private fun emitActiveMedia(metadata: MediaMetadata?, state: PlaybackState?) {
        val active = mediaControllers.firstOrNull {
            it.playbackState?.state == PlaybackState.STATE_PLAYING
        } ?: mediaControllers.firstOrNull() ?: return
        emitFromController(active, metadata, state)
    }

    private fun emitFromController(
        controller: MediaController,
        overrideMeta: MediaMetadata? = null,
        overrideState: PlaybackState? = null
    ) {
        val meta = overrideMeta ?: controller.metadata ?: return
        val title = meta.getString(MediaMetadata.METADATA_KEY_TITLE)?.trim().orEmpty()
        val artist = meta.getString(MediaMetadata.METADATA_KEY_ARTIST)?.trim()
            ?: meta.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST)?.trim()
            ?: controller.packageName
        if (title.isEmpty()) return
        val isPlaying = (overrideState?.state ?: controller.playbackState?.state) == PlaybackState.STATE_PLAYING
        val key = "$title|$artist|$isPlaying"
        if (key == lastNowPlayingKey) return
        lastNowPlayingKey = key
        val artworkBase64 = extractArtworkBase64(meta)
        AirLinkWebSocketManager.sendNowPlaying(title, artist, controller.packageName, isPlaying, artworkBase64)
    }

    private fun extractArtworkBase64(meta: MediaMetadata): String? {
        val raw = meta.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART)
            ?: meta.getBitmap(MediaMetadata.METADATA_KEY_ART)
            ?: meta.getBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON)
            ?: return null
        return try {
            val maxW = 160
            val maxH = 110
            val scale = minOf(maxW.toFloat() / raw.width.coerceAtLeast(1), maxH.toFloat() / raw.height.coerceAtLeast(1), 1f)
            val targetW = (raw.width * scale).toInt().coerceAtLeast(1)
            val targetH = (raw.height * scale).toInt().coerceAtLeast(1)
            val scaled = if (scale < 1f) Bitmap.createScaledBitmap(raw, targetW, targetH, true) else raw
            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, 78, out)
            Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
        } catch (t: Throwable) {
            Log.w(TAG, "Artwork encode failed: ${t.message}")
            null
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return

        val packageName = sbn.packageName ?: return

        // Ignore notifications posted by AirLink itself (e.g. screen streaming foreground service)
        if (packageName == applicationContext.packageName) {
            return
        }

        val notification = sbn.notification ?: return
        val extras = notification.extras

        val isMediaTransport = notification.category == Notification.CATEGORY_TRANSPORT ||
            extras?.containsKey(Notification.EXTRA_MEDIA_SESSION) == true

        // Ignore ongoing notifications (downloads, foreground services) EXCEPT media players
        if (sbn.isOngoing && !isMediaTransport) {
            return
        }

        // Extract title and text with safe null checks
        val title = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim()
            ?: extras?.getCharSequence(Notification.EXTRA_TITLE_BIG)?.toString()?.trim()
            ?: ""

        val text = extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim()
            ?: extras?.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim()
            ?: extras?.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString()?.trim()
            ?: notification.tickerText?.toString()?.trim()
            ?: ""

        // Skip empty notifications
        if (title.isEmpty() && text.isEmpty()) {
            return
        }

        val sbnKey = sbn.key ?: ""

        // Resolve friendly application name
        val pm = applicationContext.packageManager
        val appName = try {
            val appInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getApplicationInfo(packageName, 0)
            } else {
                @Suppress("DEPRECATION")
                pm.getApplicationInfo(packageName, 0)
            }
            pm.getApplicationLabel(appInfo).toString()
        } catch (_: Exception) {
            packageName
        }

        // Check if this is a media/Now Playing notification (Spotify, YouTube Music, etc.)
        if (isMediaTransport && title.isNotBlank()) {
            val key = "$title|${text.ifBlank { appName }}"
            if (key != lastNowPlayingKey) {
                lastNowPlayingKey = key
                AirLinkWebSocketManager.sendNowPlaying(title, text.ifBlank { appName }, appName)
            }
            return
        }

        Log.d(TAG, "Notification received: app='$appName', title='$title', text='$text', key='$sbnKey'")

        // Broadcast JSON payload via WebSocket immediately BEFORE scanning for RemoteInput reply actions
        try {
            val payload = org.json.JSONObject().apply {
                put("action", "incoming_notification")
                put("type", "notification")
                put("package", packageName)
                put("title", title)
                put("text", text)
                put("key", sbnKey)
                put("app", appName)
            }.toString()

            val sent = AirLinkWebSocketManager.sendPayload(payload)
            Log.d(TAG, "Sent incoming_notification JSON to Mac (result=$sent)")

            listenerCallback?.invoke(appName, title, text, packageName, sbnKey)
            if (!sent) {
                AirLinkWebSocketManager.broadcastNotification(appName, title, text, packageName, sbnKey)
            }
        } catch (t: Throwable) {
            Log.e(TAG, "Error broadcasting notification to Mac: ${t.message}", t)
        }

        try {
            val actions = sbn.notification?.actions
            if (actions != null) {
                for (action in actions) {
                    if (action == null) continue
                    val remoteInputs = action.remoteInputs ?: continue
                    val hasReply = remoteInputs.any { remoteInput ->
                        remoteInput?.resultKey?.contains("reply", ignoreCase = true) == true
                    }
                    if (hasReply) {
                        replyActionMap[sbn.key] = action
                        Log.d(TAG, "Stored reply action for key=${sbn.key}")
                        break
                    }
                }
            }
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to store reply action: ${t.message}")
        }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        val key = sbn?.key ?: return
        replyActionMap.remove(key)
    }

    fun executeReply(notificationKey: String, message: String) {
        try {
            val action = replyActionMap[notificationKey] ?: return
            val remoteInputs = action.remoteInputs ?: return
            val intent = Intent()
            val bundle = Bundle()
            for (remoteInput in remoteInputs) {
                if (remoteInput?.resultKey != null) {
                    bundle.putCharSequence(remoteInput.resultKey, message)
                }
            }
            RemoteInput.addResultsToIntent(remoteInputs, intent, bundle)
            action.actionIntent?.send(this, 0, intent)
            Log.d(TAG, "Executed reply for key=$notificationKey")
        } catch (t: Throwable) {
            Log.e(TAG, "executeReply failed: ${t.message}", t)
        }
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        _isConnected = true
        setupMediaSessionListener()
        Log.d(TAG, "NotificationListener connected")
    }

    override fun onListenerDisconnected() {
        _isConnected = false
        Log.d(TAG, "NotificationListener disconnected")
        super.onListenerDisconnected()
    }

    override fun onDestroy() {
        instance = null
        replyActionMap.clear()
        super.onDestroy()
    }

    companion object {
        private const val TAG = "AirLinkNotification"
        private var _isConnected = false
        val isConnected: Boolean get() = _isConnected

        @Volatile
        private var instance: AirLinkNotificationListener? = null

        fun executeReply(notificationKey: String, message: String) {
            instance?.executeReply(notificationKey, message)
        }

        fun syncCurrentMedia(force: Boolean = true) {
            val svc = instance ?: return
            if (force) {
                svc.lastNowPlayingKey = ""
            }
            try {
                val msm = svc.getSystemService(Context.MEDIA_SESSION_SERVICE) as? MediaSessionManager
                if (msm != null) {
                    val component = ComponentName(svc, AirLinkNotificationListener::class.java)
                    val sessions = msm.getActiveSessions(component)
                    svc.attachControllers(sessions)
                }
                val playing = svc.mediaControllers.firstOrNull {
                    it.playbackState?.state == PlaybackState.STATE_PLAYING
                }
                if (playing != null) {
                    svc.emitFromController(playing)
                } else {
                    AirLinkWebSocketManager.sendNowPlaying("", "", "", false)
                }
            } catch (t: Throwable) {
                Log.w(TAG, "syncCurrentMedia failed: ${t.message}")
            }
        }

        fun executeMediaControl(command: String) {
            val svc = instance ?: return
            val controller = svc.mediaControllers.firstOrNull {
                it.playbackState?.state == PlaybackState.STATE_PLAYING
            } ?: svc.mediaControllers.firstOrNull() ?: return
            val controls = controller.transportControls
            when (command.lowercase()) {
                "previous" -> controls.skipToPrevious()
                "next" -> controls.skipToNext()
                "play_pause" -> {
                    if (controller.playbackState?.state == PlaybackState.STATE_PLAYING) {
                        controls.pause()
                    } else {
                        controls.play()
                    }
                }
            }
        }

        var listenerCallback: ((appName: String, title: String, text: String, packageName: String, key: String) -> Unit)? = null

        fun isPermissionGranted(context: Context): Boolean {
            val enabledListeners = NotificationManagerCompat.getEnabledListenerPackages(context)
            return enabledListeners.contains(context.packageName)
        }

        fun openSettings(context: Context) {
            val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
        }
    }
}
