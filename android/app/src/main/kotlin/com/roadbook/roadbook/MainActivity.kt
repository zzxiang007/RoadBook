package com.roadbook.roadbook

import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Geocoder
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.Locale

class MainActivity : FlutterActivity() {
    private val channelName = "roadbook/native"
    private var channel: MethodChannel? = null
    private var pendingLink: String? = null
    private var pendingTrackFile: String? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private val pickRequestCode = 47231
    private var pendingInstallPath: String? = null
    private val installPermRequestCode = 47232
    private var compassListener: SensorEventListener? = null
    private var compassManager: SensorManager? = null
    private var locationBridge: NativeLocationBridge? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var pendingSpeech: String? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == installPermRequestCode) {
            val path = pendingInstallPath
            pendingInstallPath = null
            if (path != null && packageManager.canRequestPackageInstalls()) {
                startInstallIntent(File(path))
            }
            return
        }
        if (requestCode == pickRequestCode) {
            val res = pendingPickResult
            pendingPickResult = null
            val uri = data?.data
            if (res != null) {
                if (resultCode == RESULT_OK && uri != null) {
                    res.success(readTrackFile(uri))
                } else {
                    res.success(null)
                }
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // 必须在 super.onCreate 之前捕获外部链接/文件：Dart 启动会立即读取
        if (savedInstanceState == null) {
            if (isTrackFileIntent(intent)) {
                pendingTrackFile = intent?.dataString
            } else {
                pendingLink = extractLink(intent)
            }
        }
        super.onCreate(savedInstanceState)
        startKeepAlive()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (isTrackFileIntent(intent)) {
            val uriStr = intent.dataString ?: return
            pendingTrackFile = uriStr
            val data = readTrackFile(Uri.parse(uriStr)) ?: return
            val ch = channel ?: return
            ch.invokeMethod("openTrackFile", data, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (pendingTrackFile == uriStr) pendingTrackFile = null
                }

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {}
                override fun notImplemented() {}
            })
            return
        }
        val link = extractLink(intent) ?: return
        pendingLink = link
        val ch = channel ?: return
        ch.invokeMethod("openLink", link, object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (pendingLink == link) pendingLink = null
            }

            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {}
            override fun notImplemented() {}
        })
    }

    override fun onDestroy() {
        pendingSpeech = null
        try {
            tts?.shutdown()
        } catch (_: Exception) {
        }
        tts = null
        ttsReady = false
        super.onDestroy()
    }

    /// 判断是否是外部「用其他应用打开」的 GPX / KML 文件。
    private fun isTrackFileIntent(intent: Intent?): Boolean {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return false
        val data = intent.data ?: return false
        val scheme = data.scheme?.lowercase() ?: ""
        if (scheme == "http" || scheme == "https") return false
        val path = (data.lastPathSegment ?: data.path ?: "").lowercase()
        if (path.endsWith(".gpx") || path.endsWith(".kml")) return true
        val mime = (intent.type ?: try {
            contentResolver.getType(data)
        } catch (_: Exception) {
            null
        })?.lowercase() ?: ""
        return mime == "application/gpx+xml" ||
            mime == "application/vnd.google-earth.kml+xml"
    }

    /// 读取外部文件内容（上限 8MB），返回 {name, content}。
    private fun readTrackFile(uri: Uri): Map<String, Any?>? {
        return try {
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            } catch (_: Exception) {
            }
            var name = ""
            try {
                contentResolver.query(
                    uri,
                    arrayOf(OpenableColumns.DISPLAY_NAME),
                    null,
                    null,
                    null
                )?.use { c ->
                    if (c.moveToFirst()) {
                        val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) name = c.getString(idx) ?: ""
                    }
                }
            } catch (_: Exception) {
            }
            if (name.isEmpty()) name = uri.lastPathSegment ?: "track.gpx"
            val input = contentResolver.openInputStream(uri) ?: return null
            val out = ByteArrayOutputStream()
            val buf = ByteArray(8192)
            var total = 0
            input.use { ins ->
                while (true) {
                    val n = ins.read(buf)
                    if (n < 0) break
                    total += n
                    if (total > 8 * 1024 * 1024) return null
                    out.write(buf, 0, n)
                }
            }
            mapOf("name" to name, "content" to String(out.toByteArray(), Charsets.UTF_8))
        } catch (_: Exception) {
            null
        }
    }

    private fun extractLink(intent: Intent?): String? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_VIEW -> intent.dataString
            Intent.ACTION_SEND -> {
                if (intent.type?.startsWith("text/") == true) {
                    intent.getStringExtra(Intent.EXTRA_TEXT)
                } else {
                    null
                }
            }
            else -> null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        setupCompass(flutterEngine)
        locationBridge = NativeLocationBridge(applicationContext).also {
            it.attach(flutterEngine)
        }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .also { ch ->
                ch.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "takeLaunchLink" -> {
                            val link = pendingLink
                            pendingLink = null
                            result.success(link)
                        }
                        "openNavigation" -> {
                            val lat = call.argument<Double>("lat")
                            val lng = call.argument<Double>("lng")
                            val name = call.argument<String>("name") ?: "轨迹起点"
                            if (lat == null || lng == null) {
                                result.success(false)
                            } else {
                                result.success(openNavigation(lat, lng, name))
                            }
                        }
                        "pickTrackFile" -> {
                            if (pendingPickResult != null) {
                                result.success(null)
                            } else {
                                pendingPickResult = result
                                try {
                                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                        addCategory(Intent.CATEGORY_OPENABLE)
                                        type = "*/*"
                                    }
                                    startActivityForResult(intent, pickRequestCode)
                                } catch (_: Exception) {
                                    pendingPickResult = null
                                    result.success(null)
                                }
                            }
                        }
                        "takeLaunchTrackFile" -> {
                            val uri = pendingTrackFile
                            pendingTrackFile = null
                            result.success(if (uri == null) null else readTrackFile(Uri.parse(uri)))
                        }
                        "setKeepScreenOn" -> {
                            val on = when (val args = call.arguments) {
                                is Boolean -> args
                                is Map<*, *> -> args["on"] as? Boolean ?: false
                                else -> false
                            }
                            if (on) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                            result.success(null)
                        }
                        "saveGpx" -> {
                            val fileName = call.argument<String>("fileName") ?: "track.gpx"
                            val content = call.argument<String>("content")
                            if (content == null) {
                                result.success(null)
                            } else {
                                result.success(saveGpx(fileName, content))
                            }
                        }
                        "shareGpx" -> {
                            val fileName = call.argument<String>("fileName") ?: "track.gpx"
                            val content = call.argument<String>("content")
                            val title = call.argument<String>("title") ?: "轨迹"
                            if (content == null) {
                                result.success(false)
                            } else {
                                result.success(shareGpx(fileName, content, title))
                            }
                        }
                        "isNetworkAvailable" -> {
                            result.success(isNetworkAvailable())
                        }
                        "setMapTracking" -> {
                            // 全屏地图导航期间把常驻前台服务升级为定位类型并持有唤醒锁；
                            // 离开地图页后降级为普通保活，通知始终只有一条。
                            val on = call.arguments as? Boolean ?: false
                            try {
                                val intent = Intent(this, KeepAliveService::class.java)
                                    .putExtra(KeepAliveService.EXTRA_TRACKING, on)
                                startForegroundService(intent)
                            } catch (_: Exception) {
                            }
                            result.success(null)
                        }
                        "appVersion" -> {
                            result.success(
                                try {
                                    packageManager.getPackageInfo(packageName, 0).versionName ?: ""
                                } catch (_: Exception) {
                                    ""
                                }
                            )
                        }
                        "installApk" -> {
                            val path = call.argument<String>("path")
                            if (path == null) {
                                result.success(false)
                            } else {
                                result.success(installApk(path))
                            }
                        }
                        "reverseGeocodeCity" -> {
                            val lat = call.argument<Double>("lat")
                            val lng = call.argument<Double>("lng")
                            if (lat == null || lng == null) {
                                result.success(null)
                            } else {
                                // Geocoder 是阻塞调用，放到后台线程再回主线程返回
                                Thread {
                                    val city = reverseGeocodeCity(lat, lng)
                                    runOnUiThread { result.success(city) }
                                }.start()
                            }
                        }
                        "speak" -> {
                            val text = call.argument<String>("text")
                            if (text.isNullOrBlank()) {
                                result.success(false)
                            } else {
                                speakOut(text)
                                result.success(true)
                            }
                        }
                        "stopSpeak" -> {
                            stopSpeaking()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
    }

    /// 原生地理编码：经纬度 → 城市名，优先简体中文结果。
    private fun reverseGeocodeCity(lat: Double, lng: Double): String? {
        return try {
            if (!Geocoder.isPresent()) return null
            for (locale in listOf(Locale.SIMPLIFIED_CHINESE, Locale.getDefault())) {
                try {
                    val geocoder = Geocoder(applicationContext, locale)
                    val address = geocoder.getFromLocation(lat, lng, 1)?.firstOrNull()
                        ?: continue
                    val city = listOf(address.locality, address.subAdminArea, address.adminArea, address.featureName)
                        .firstOrNull { !it.isNullOrBlank() }
                    if (!city.isNullOrBlank()) return city
                } catch (_: Exception) {
                }
            }
            null
        } catch (_: Exception) {
            null
        }
    }

    /// 懒初始化系统语音引擎（简体中文）；引擎未就绪时先缓存最后一条播报，就绪后补播。
    private fun ensureTts() {
        if (tts != null) return
        val engine = TextToSpeech(applicationContext) { status ->
            val current = tts ?: return@TextToSpeech
            if (status != TextToSpeech.SUCCESS) {
                tts = null
                ttsReady = false
                return@TextToSpeech
            }
            val res = current.setLanguage(Locale.SIMPLIFIED_CHINESE)
            if (res == TextToSpeech.LANG_MISSING_DATA || res == TextToSpeech.LANG_NOT_SUPPORTED) {
                current.setLanguage(Locale.CHINESE)
            }
            current.setSpeechRate(1.0f)
            ttsReady = true
            val pending = pendingSpeech
            pendingSpeech = null
            if (!pending.isNullOrEmpty()) speakOut(pending)
        }
        tts = engine
        ttsReady = false
    }

    private fun speakOut(text: String) {
        ensureTts()
        val engine = tts
        if (engine == null || !ttsReady) {
            pendingSpeech = text
            return
        }
        try {
            engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "rb-${System.currentTimeMillis()}")
        } catch (_: Exception) {
        }
    }

    private fun stopSpeaking() {
        pendingSpeech = null
        try {
            tts?.stop()
        } catch (_: Exception) {
        }
    }

    /// 是否有可用网络（无网络时详情页收敛到核心离线内容）。
    private fun isNetworkAvailable(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return true
            val network = cm.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(network) ?: return false
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        } catch (_: Exception) {
            true
        }
    }

    /// 原生罗盘：静止时也能给出朝向（EventChannel 推送角度 0~360）。
    private fun setupCompass(flutterEngine: FlutterEngine) {
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "roadbook/compass")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    if (events == null) return
                    val sm = getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return
                    val sensor = sm.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
                        ?: sm.getDefaultSensor(Sensor.TYPE_ORIENTATION) ?: return
                    val rotation = FloatArray(9)
                    val orientation = FloatArray(3)
                    var lastSent = -999f
                    val listener = object : SensorEventListener {
                        override fun onSensorChanged(event: SensorEvent) {
                            try {
                                if (event.sensor.type == Sensor.TYPE_ROTATION_VECTOR) {
                                    SensorManager.getRotationMatrixFromVector(rotation, event.values)
                                    SensorManager.getOrientation(rotation, orientation)
                                } else {
                                    orientation[0] =
                                        Math.toRadians(event.values[0].toDouble()).toFloat()
                                }
                                var deg = Math.toDegrees(orientation[0].toDouble()).toFloat()
                                deg = (deg + 360f) % 360f
                                // 过滤 <2° 的微小抖动，指针更稳也更省电
                                if (lastSent >= 0f) {
                                    var diff = Math.abs(deg - lastSent)
                                    if (diff > 180f) diff = 360f - diff
                                    if (diff < 2f) return
                                }
                                lastSent = deg
                                events.success(deg.toDouble())
                            } catch (_: Exception) {
                            }
                        }

                        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
                    }
                    compassManager = sm
                    compassListener = listener
                    sm.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_UI)
                }

                override fun onCancel(arguments: Any?) {
                    compassListener?.let { compassManager?.unregisterListener(it) }
                    compassListener = null
                    compassManager = null
                }
            })
    }

    /// 启动前台保活服务：切到后台时页面与定位状态不被系统随意回收。
    private fun startKeepAlive() {
        val intent = Intent(this, KeepAliveService::class.java)
        startForegroundService(intent)
    }

    /// 依次尝试高德、百度、系统地图导航到指定点（GCJ-02 坐标）。
    private fun openNavigation(lat: Double, lng: Double, name: String): Boolean {
        val encoded = Uri.encode(name)
        val amap = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("androidamap://navi?sourceApplication=roadbook&poiname=$encoded&lat=$lat&lon=$lng&dev=0&style=2"),
        ).apply { setPackage("com.autonavi.minimap") }
        if (tryStart(amap)) return true

        val baidu = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("baidumap://map/direction?destination=name:$encoded|latlng:$lat,$lng&coord_type=gcj02&mode=driving&src=roadbook"),
        ).apply { setPackage("com.baidu.BaiduMap") }
        if (tryStart(baidu)) return true

        val geo = Intent(Intent.ACTION_VIEW, Uri.parse("geo:$lat,$lng?q=$lat,$lng($encoded)"))
        return tryStart(geo)
    }

    private fun tryStart(intent: Intent): Boolean {
        return try {
            startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    /// 保存 GPX 到系统“下载/找轨迹”目录（无需存储权限），返回展示路径。
    private fun saveGpx(fileName: String, content: String): String? {
        return try {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, "application/gpx+xml")
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/找轨迹")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: return saveGpxToAppDir(fileName, content)
            try {
                val out = resolver.openOutputStream(uri)
                    ?: throw IOException("openOutputStream failed")
                out.use {
                    it.write(content.toByteArray(Charsets.UTF_8))
                    it.flush()
                }
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                "下载/找轨迹/$fileName"
            } catch (_: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {}
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun saveGpxToAppDir(fileName: String, content: String): String? {
        return try {
            val base = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir
            val dir = File(base, "找轨迹")
            if (!dir.exists()) dir.mkdirs()
            val file = File(dir, fileName)
            file.writeText(content, Charsets.UTF_8)
            file.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    /// 把 GPX 写到应用缓存目录，通过 FileProvider 调起系统分享面板。
    private fun shareGpx(fileName: String, content: String, title: String): Boolean {
        return try {
            val dir = File(cacheDir, "share")
            if (!dir.exists()) dir.mkdirs()
            val file = File(dir, fileName)
            file.writeText(content, Charsets.UTF_8)
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "*/*"
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_SUBJECT, title)
                putExtra(Intent.EXTRA_TITLE, title)
                putExtra(Intent.EXTRA_TEXT, title)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(send, "分享 GPX").apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(chooser)
            true
        } catch (_: Exception) {
            false
        }
    }

    /// 调起系统安装器安装已下载的更新 APK；未授权「安装未知应用」时先跳转设置页，返回后自动继续。
    private fun installApk(path: String): Boolean {
        return try {
            val file = File(path)
            if (!file.exists()) return false
            if (!packageManager.canRequestPackageInstalls()) {
                pendingInstallPath = path
                val intent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                )
                startActivityForResult(intent, installPermRequestCode)
                return true
            }
            startInstallIntent(file)
        } catch (_: Exception) {
            false
        }
    }

    private fun startInstallIntent(file: File): Boolean {
        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }
}
