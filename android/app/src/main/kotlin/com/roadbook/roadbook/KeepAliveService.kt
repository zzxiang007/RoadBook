package com.roadbook.roadbook

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.content.ContextCompat

/**
 * 常驻前台服务：平时只保持页面与进程存活；全屏地图导航期间升级为定位类型前台服务
 * 并持有唤醒锁，保证锁屏/切后台仍持续收到 GPS 定位（对外只有一条通知）。
 */
class KeepAliveService : Service() {
    private var tracking = false
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannels()
        startForegroundCompat(false)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val want = intent?.getBooleanExtra(EXTRA_TRACKING, tracking) ?: tracking
        setTracking(want)
        return START_STICKY
    }

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(NotificationManager::class.java) ?: return
            if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "保持当前页面",
                    NotificationManager.IMPORTANCE_MIN
                )
                channel.description = "切到后台时保持当前页面不被系统回收"
                channel.setShowBadge(false)
                nm.createNotificationChannel(channel)
            }
            if (nm.getNotificationChannel(TRACK_CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    TRACK_CHANNEL_ID,
                    "徒步导航定位",
                    NotificationManager.IMPORTANCE_LOW
                )
                channel.description = "全屏地图导航时锁屏或切到后台仍持续获取定位"
                channel.setShowBadge(false)
                nm.createNotificationChannel(channel)
            }
        }
    }

    private fun buildNotification(isTracking: Boolean): Notification {
        val channelId = if (isTracking) TRACK_CHANNEL_ID else CHANNEL_ID
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentIntent = if (launchIntent != null) {
            PendingIntent.getActivity(
                this, 0, launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        } else {
            null
        }
        val builder: Notification.Builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle(if (isTracking) "徒步导航中" else "找轨迹")
            .setContentText(if (isTracking) "锁屏或切到后台也会持续获取定位" else "正在后台保持当前页面，点按返回")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .build()
    }

    private fun startForegroundCompat(isTracking: Boolean) {
        val notification = buildNotification(isTracking)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val granted = ContextCompat.checkSelfPermission(
                this, android.Manifest.permission.ACCESS_FINE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED || ContextCompat.checkSelfPermission(
                this, android.Manifest.permission.ACCESS_COARSE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED
            val type = if (isTracking && granted) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            } else {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            }
            try {
                startForeground(NOTIFICATION_ID, notification, type)
            } catch (_: SecurityException) {
                startForeground(
                    NOTIFICATION_ID, notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                )
            }
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun setTracking(on: Boolean) {
        if (on == tracking) {
            if (on) startForegroundCompat(true)
            return
        }
        tracking = on
        startForegroundCompat(on)
        if (on) acquireWakeLock() else releaseWakeLock()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "roadbook:tracking").apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 用户从最近任务里划掉应用时停止保活，不留下孤儿通知
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    companion object {
        const val EXTRA_TRACKING = "tracking"
        private const val NOTIFICATION_ID = 1001
        private const val CHANNEL_ID = "roadbook_session"
        private const val TRACK_CHANNEL_ID = "roadbook_tracking"
    }
}