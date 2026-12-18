package com.airlink.mobile.network

import android.app.Notification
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
import com.airlink.mobile.MainActivity
import com.airlink.mobile.R

/**
 * Lightweight Foreground Service that keeps the AirLink WebSocket and mDNS
 * continuity pipeline alive full-time when the phone locks or runs in the background.
 */
class AirLinkConnectionService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        val macName = intent?.getStringExtra(EXTRA_MAC_NAME) ?: "Mac"
        createNotificationChannel()
        val notification = buildNotification(macName)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        return START_STICKY
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "AirLink Background Link",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps your AirLink connection active in the background"
                setShowBadge(false)
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager?.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(macName: String): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("AirLink Connected")
            .setContentText("Linked to $macName • Auto-Trust E2EE")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "airlink_connection_channel"
        private const val NOTIFICATION_ID = 4102
        private const val ACTION_START = "com.airlink.mobile.action.START_LINK_SERVICE"
        private const val ACTION_STOP = "com.airlink.mobile.action.STOP_LINK_SERVICE"
        private const val EXTRA_MAC_NAME = "extra_mac_name"

        fun start(context: Context, macName: String) {
            val intent = Intent(context, AirLinkConnectionService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_MAC_NAME, macName)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Throwable) {
                // Ignore if background start is temporarily restricted
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, AirLinkConnectionService::class.java).apply {
                action = ACTION_STOP
            }
            try {
                context.stopService(intent)
            } catch (_: Throwable) {
            }
        }
    }
}
