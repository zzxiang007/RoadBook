package com.roadbook.roadbook

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.location.LocationRequest
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs

/**
 * Android 原生混合定位通道：
 * - EventChannel 持续流：立即释放最近定位（进程内存/系统缓存），同时订阅 GPS、网络、被动定位，
 *   网络/WiFi 先给粗略点、GPS 再收敛，避免只等 GPS 冷启动；
 * - MethodChannel：读取最近定位、单点定位兜底。
 */
class NativeLocationBridge(private val context: Context) :
    EventChannel.StreamHandler, MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val locationManager =
        context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
    private var eventSink: EventChannel.EventSink? = null
    private var streamListener: LocationListener? = null
    private var lastEmitted: Location? = null

    fun attach(engine: FlutterEngine) {
        EventChannel(engine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(this)
        MethodChannel(engine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        if (events == null) return
        stopStreamUpdates()
        lastEmitted = null

        val lm = locationManager
        if (lm == null) {
            events.error("UNAVAILABLE", "设备不支持定位。", null)
            return
        }
        if (!hasLocationPermission()) {
            events.error("PERMISSION_DENIED", "没有定位权限，请在系统设置中允许本应用获取位置。", null)
            return
        }
        if (!lm.isLocationEnabled) {
            events.error("LOCATION_DISABLED", "设备定位服务未开启，请在系统设置中打开 GPS。", null)
            return
        }

        val args = arguments as? Map<*, *>
        val intervalMs = (args?.get("intervalMs") as? Number)?.toLong()?.coerceIn(500L, 5000L)
            ?: DEFAULT_INTERVAL_MS
        val distanceFilter = (args?.get("distanceFilter") as? Number)?.toFloat()?.coerceAtLeast(0f)
            ?: 0f

        // 先用最合适的缓存位置点亮地图，不等 GPS 冷启动。
        val cached = bestCachedLocation(lm)
        if (cached != null) publish(cached)

        val providers = enabledProviders(lm)
        if (providers.isEmpty()) {
            events.error("LOCATION_DISABLED", "设备定位服务未开启，请在系统设置中打开 GPS。", null)
            return
        }
        val request = buildRequest(intervalMs, distanceFilter)
        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                publish(location)
            }
        }
        var registered = 0
        for (provider in providers) {
            try {
                lm.requestLocationUpdates(provider, request, context.mainExecutor, listener)
                registered++
            } catch (_: SecurityException) {
            } catch (_: Exception) {
            }
        }
        if (registered == 0) {
            events.error("UNAVAILABLE", "无法启动定位，请检查系统定位设置。", null)
            return
        }
        streamListener = listener
    }

    override fun onCancel(arguments: Any?) {
        stopStreamUpdates()
        eventSink = null
        lastEmitted = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getLastKnownLocation" -> result.success(lastKnownMap())
            "getCurrentLocation" -> {
                val timeLimitMs = (call.argument<Number>("timeLimitMs")?.toLong() ?: 6000L)
                    .coerceIn(1000L, 20000L)
                requestCurrentLocation(timeLimitMs, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun stopStreamUpdates() {
        streamListener?.let { listener ->
            try {
                locationManager?.removeUpdates(listener)
            } catch (_: Exception) {
            }
        }
        streamListener = null
    }

    private fun publish(location: Location) {
        val sink = eventSink ?: return
        if (!isUsable(location)) return
        val previous = lastEmitted
        if (previous != null && !shouldEmit(location, previous)) return
        lastEmitted = location
        remember(location)
        sink.success(locationMap(location))
    }

    private fun shouldEmit(candidate: Location, previous: Location): Boolean {
        val newerBy = candidate.time - previous.time
        val accuracy = if (candidate.hasAccuracy()) candidate.accuracy else 9999f
        val prevAccuracy = if (previous.hasAccuracy()) previous.accuracy else 9999f
        if (newerBy < -2000L) {
            // 明显更晚到的旧点只有在精度大幅提升时才接受（例如 GPS 补上网络粗略点）
            return accuracy + 30f < prevAccuracy
        }
        // 网络粗略点晚到几秒时，不能覆盖已经拿到的精确 GPS 点
        if (accuracy > prevAccuracy * 2f + 100f && newerBy < 4000L) return false
        if (newerBy == 0L && abs(accuracy - prevAccuracy) < 0.5f &&
            candidate.distanceTo(previous) < 0.5f
        ) {
            return false
        }
        return true
    }

    private fun requestCurrentLocation(timeLimitMs: Long, result: MethodChannel.Result) {
        val lm = locationManager
        if (lm == null) {
            result.error("UNAVAILABLE", "设备不支持定位。", null)
            return
        }
        if (!hasLocationPermission()) {
            result.error("PERMISSION_DENIED", "没有定位权限，请在系统设置中允许本应用获取位置。", null)
            return
        }
        if (!lm.isLocationEnabled) {
            result.error("LOCATION_DISABLED", "设备定位服务未开启，请在系统设置中打开 GPS。", null)
            return
        }
        val providers = enabledProviders(lm)
        if (providers.isEmpty()) {
            result.error("LOCATION_DISABLED", "设备定位服务未开启，请在系统设置中打开 GPS。", null)
            return
        }

        // 刚拿到的点本身就算当前定位，避免兜底请求再等一轮
        val cached = bestCachedLocation(lm)
        if (cached != null && System.currentTimeMillis() - cached.time <= 1500L) {
            result.success(locationMap(cached))
            return
        }

        val startedAt = System.currentTimeMillis()
        val request = buildRequest(DEFAULT_INTERVAL_MS, 0f)
        var finished = false
        lateinit var listener: LocationListener
        val timeout = Runnable {
            if (finished) return@Runnable
            finished = true
            try {
                lm.removeUpdates(listener)
            } catch (_: Exception) {
            }
            result.success(null)
        }
        listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                if (finished) return
                if (!isUsable(location)) return
                // 只接受本次请求后新产生的点，过滤系统里过旧的缓存
                if (location.time < startedAt - 5000L) return
                finished = true
                mainHandler.removeCallbacks(timeout)
                try {
                    lm.removeUpdates(this)
                } catch (_: Exception) {
                }
                remember(location)
                result.success(locationMap(location))
            }
        }
        var registered = 0
        for (provider in providers) {
            try {
                lm.requestLocationUpdates(provider, request, context.mainExecutor, listener)
                registered++
            } catch (_: SecurityException) {
            } catch (_: Exception) {
            }
        }
        if (registered == 0) {
            result.error("UNAVAILABLE", "无法启动定位，请检查系统定位设置。", null)
            return
        }
        mainHandler.postDelayed(timeout, timeLimitMs)
    }

    @SuppressLint("MissingPermission")
    private fun lastKnownMap(): Map<String, Any?>? {
        val lm = locationManager ?: return null
        if (!hasLocationPermission()) return null
        val best = bestCachedLocation(lm) ?: return null
        remember(best)
        return locationMap(best)
    }

    @SuppressLint("MissingPermission")
    private fun bestCachedLocation(lm: LocationManager): Location? {
        val now = System.currentTimeMillis()
        var best: Location? = cached
            ?.takeIf { now - it.time <= CACHE_MAX_AGE_MS }
        val providers = try {
            lm.getProviders(true)
        } catch (_: Exception) {
            emptyList()
        }
        for (provider in providers) {
            val loc = try {
                lm.getLastKnownLocation(provider)
            } catch (_: SecurityException) {
                null
            } catch (_: Exception) {
                null
            } ?: continue
            if (now - loc.time > CACHE_MAX_AGE_MS) continue
            if (isBetter(loc, best)) best = loc
        }
        return best
    }

    private fun isBetter(candidate: Location, current: Location?): Boolean {
        if (current == null) return true
        val timeDelta = candidate.time - current.time
        if (timeDelta > 120000L) return true
        if (timeDelta < -120000L) return false
        val accuracy = if (candidate.hasAccuracy()) candidate.accuracy else 9999f
        val currentAccuracy = if (current.hasAccuracy()) current.accuracy else 9999f
        if (accuracy < currentAccuracy) return true
        if (accuracy > currentAccuracy) return timeDelta > 5000L
        return timeDelta > 0L
    }

    private fun enabledProviders(lm: LocationManager): List<String> {
        val enabled = try {
            lm.getProviders(true)
        } catch (_: Exception) {
            emptyList()
        }
        val fine = hasFinePermission()
        val any = hasLocationPermission()
        if (!any) return emptyList()
        val out = ArrayList<String>(3)
        if (fine && enabled.contains(LocationManager.GPS_PROVIDER)) {
            out.add(LocationManager.GPS_PROVIDER)
        }
        if (enabled.contains(LocationManager.NETWORK_PROVIDER)) {
            out.add(LocationManager.NETWORK_PROVIDER)
        }
        if (enabled.contains(LocationManager.FUSED_PROVIDER) && out.isEmpty()) {
            out.add(LocationManager.FUSED_PROVIDER)
        }
        if (enabled.contains(LocationManager.PASSIVE_PROVIDER)) {
            out.add(LocationManager.PASSIVE_PROVIDER)
        }
        if (out.isEmpty()) {
            if (enabled.contains(LocationManager.GPS_PROVIDER) && any) {
                out.add(LocationManager.GPS_PROVIDER)
            } else if (enabled.isNotEmpty()) {
                out.add(enabled.first())
            }
        }
        return out
    }

    private fun buildRequest(intervalMs: Long, distanceFilter: Float): LocationRequest {
        return LocationRequest.Builder(intervalMs)
            .setMinUpdateIntervalMillis(intervalMs)
            .setMinUpdateDistanceMeters(distanceFilter)
            .build()
    }

    private fun isUsable(loc: Location): Boolean {
        if (loc.latitude.isNaN() || loc.longitude.isNaN()) return false
        if (loc.latitude < -90.0 || loc.latitude > 90.0) return false
        if (loc.longitude < -180.0 || loc.longitude > 180.0) return false
        val age = System.currentTimeMillis() - loc.time
        return age <= CACHE_MAX_AGE_MS
    }

    private fun remember(loc: Location) {
        cached = Location(loc)
    }

    private fun hasFinePermission(): Boolean =
        context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    private fun hasLocationPermission(): Boolean {
        if (hasFinePermission()) return true
        return context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun locationMap(loc: Location): Map<String, Any?> {
        val map = HashMap<String, Any?>()
        map["latitude"] = loc.latitude
        map["longitude"] = loc.longitude
        map["accuracy"] = if (loc.hasAccuracy()) loc.accuracy.toDouble() else null
        map["speed"] = if (loc.hasSpeed()) loc.speed.toDouble() else null
        map["heading"] = if (loc.hasBearing()) loc.bearing.toDouble() else null
        map["timestamp"] = loc.time
        map["provider"] = loc.provider
        return map
    }

    companion object {
        const val EVENT_CHANNEL = "roadbook/location_stream"
        const val METHOD_CHANNEL = "roadbook/location"
        private const val DEFAULT_INTERVAL_MS = 1000L
        private const val CACHE_MAX_AGE_MS = 30 * 60 * 1000L

        // 仅进程内存保留最近一次定位，不落盘；离开页面再回来可立即回显。
        private var cached: Location? = null
    }
}