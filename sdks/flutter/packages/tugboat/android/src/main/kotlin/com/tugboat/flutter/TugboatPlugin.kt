package com.tugboat.flutter

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.os.StatFs
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import com.tugboat.capture.CaptureCapabilities
import com.tugboat.capture.CaptureCoverage
import com.tugboat.capture.CaptureRequest
import com.tugboat.capture.CaptureResult
import com.tugboat.capture.CaptureRuntime
import com.tugboat.capture.CaptureStatus
import com.tugboat.capture.CaptureTimings
import com.tugboat.capture.NormalizedMask
import com.tugboat.capture.RenderMode
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// Device Farm launch extras read from the host `Intent`.
///
/// Natives pass raw strings through; all `1`/`true`/`yes` normalization and
/// local-URL validation lives in `TugboatLaunchParsers` on the Dart side.
const val TUGBOAT_EMIT_SCENE_INVENTORY = "tugboat_emit_scene_inventory"
const val TUGBOAT_ACCEPT_ACTION_CONTEXT = "tugboat_accept_action_context"
const val TUGBOAT_COLLECTOR_BASE_URL = "tugboat_collector_base_url"
const val TUGBOAT_AUTOMATION_RUN_ID = "tugboat_automation_run_id"

class TugboatPlugin :
    FlutterPlugin,
    ActivityAware,
    NativeCaptureHostApi {
    private var runtime: CaptureRuntime? = null
    private var activity: Activity? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var launchChannel: MethodChannel? = null
    private var appStartChannel: MethodChannel? = null
    private var appExitChannel: MethodChannel? = null
    private var deviceState: DeviceStateMonitor? = null
    private var walkPictureChannel: MethodChannel? = null
    private var walkPictures: WalkPictureListener? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        runtime = CaptureRuntime()
        NativeCaptureHostApi.setUp(binding.binaryMessenger, this)
        launchChannel = MethodChannel(binding.binaryMessenger, "tugboat/launch").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "getLaunchOptions") {
                    result.success(launchOptions())
                } else {
                    result.notImplemented()
                }
            }
        }
        appStartChannel = MethodChannel(binding.binaryMessenger, "tugboat/app_start").also { channel ->
            val monitor = DeviceStateMonitor(binding.applicationContext, channel, mainHandler)
            deviceState = monitor
            channel.setMethodCallHandler { call, result ->
                if (call.method == "getProcessStart") {
                    result.success(processStart())
                } else if (!monitor.handle(call, result)) {
                    result.notImplemented()
                }
            }
        }
        appExitChannel = appExitChannel(binding.applicationContext, binding.binaryMessenger)
        // Started only when Dart read a walk's `tugboat_walk_pictures` launch input (never in a release build).
        walkPictureChannel = MethodChannel(binding.binaryMessenger, "tugboat/walk_picture").also { channel ->
            val listener = WalkPictureListener(binding.applicationContext, channel, mainHandler)
            walkPictures = listener
            channel.setMethodCallHandler { call, result ->
                if (call.method == "listen") {
                    listener.start()
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        launchChannel?.setMethodCallHandler(null)
        launchChannel = null
        appStartChannel?.setMethodCallHandler(null)
        appStartChannel = null
        appExitChannel?.setMethodCallHandler(null)
        appExitChannel = null
        deviceState?.stop()
        deviceState = null
        walkPictureChannel?.setMethodCallHandler(null)
        walkPictureChannel = null
        walkPictures?.stop()
        walkPictures = null
        NativeCaptureHostApi.setUp(binding.binaryMessenger, null)
        runtime?.dispose()
        runtime = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun getCapabilities(): NativeCaptureCapabilities {
        return requireRuntime().capabilities().toPigeon()
    }

    override fun capture(
        request: NativeCaptureRequest,
        callback: (Result<NativeCaptureResult>) -> Unit,
    ) {
        val view = flutterView()
        if (view == null) {
            callback(Result.success(request.toFailed(NativeCaptureStatus.SURFACE_UNAVAILABLE)))
            return
        }
        requireRuntime().capture(view, request.toRuntime()) { result ->
            mainHandler.post { callback(Result.success(result.toPigeon())) }
        }
    }

    override fun cancel(requestId: Long) {
        runtime?.cancel(requestId)
    }

    override fun dispose() {
        runtime?.dispose()
        runtime = null
    }

    private fun requireRuntime(): CaptureRuntime {
        val current = runtime
        if (current != null) return current
        return CaptureRuntime().also { runtime = it }
    }

    private fun flutterView(): View? {
        val root = activity?.window?.decorView?.rootView ?: return null
        return findFlutterView(root)
    }

    /** When the OS started this process (wall clock, microseconds); null before Android 7. */
    private fun processStart(): Map<String, Any?>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return null
        val ageMs = SystemClock.elapsedRealtime() - Process.getStartElapsedRealtime()
        return mapOf("epochUs" to (System.currentTimeMillis() - ageMs) * 1000)
    }

    private fun launchOptions(): Map<String, Any?> {
        val intent = activity?.intent
        val extras = intent?.extras
        return mapOf(
            "emitSceneInventory" to rawExtra(extras, TUGBOAT_EMIT_SCENE_INVENTORY),
            "acceptActionContext" to rawExtra(extras, TUGBOAT_ACCEPT_ACTION_CONTEXT),
            "collectorBaseUrl" to (
                intent?.getStringExtra(TUGBOAT_COLLECTOR_BASE_URL)
                    ?: rawExtra(extras, TUGBOAT_COLLECTOR_BASE_URL)
                ),
            "automationRunId" to (
                intent?.getStringExtra(TUGBOAT_AUTOMATION_RUN_ID)
                    ?: rawExtra(extras, TUGBOAT_AUTOMATION_RUN_ID)
                ),
            "walkPictures" to rawExtra(extras, TUGBOAT_WALK_PICTURES),
        )
    }

    private fun rawExtra(extras: Bundle?, name: String): String? =
        extras?.get(name)?.toString()

    private fun findFlutterView(view: View): View? {
        if (view is FlutterView) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                val found = findFlutterView(view.getChildAt(i))
                if (found != null) return found
            }
        }
        return null
    }
}

/**
 * Thermal status, battery saver and free storage for Dart's `DeviceStateCapture`.
 * A reading the device cannot give is null. Main thread only.
 */
private class DeviceStateMonitor(
    private val context: Context,
    private val channel: MethodChannel,
    private val mainHandler: Handler,
) {
    private val power = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
    private var thermalListener: PowerManager.OnThermalStatusChangedListener? = null
    private var powerSaveReceiver: BroadcastReceiver? = null

    /** False when [call] is not one of this class's methods. */
    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        val thermal = call.argument<Boolean>("thermalState") == true
        val lowPower = call.argument<Boolean>("lowPowerMode") == true
        when (call.method) {
            "startDeviceState" -> {
                start(thermal, lowPower)
                result.success(state(thermal, lowPower))
            }
            "getDeviceState" -> result.success(state(thermal, lowPower))
            "stopDeviceState" -> {
                stop()
                result.success(null)
            }
            // Reads the disk, so not on the main thread.
            "getFreeStorageBytes" ->
                Thread {
                    val bytes = freeStorageBytes()
                    mainHandler.post { result.success(bytes) }
                }.start()
            else -> return false
        }
        return true
    }

    fun stop() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            thermalListener?.let { runCatching { power?.removeThermalStatusListener(it) } }
        }
        thermalListener = null
        powerSaveReceiver?.let { runCatching { context.unregisterReceiver(it) } }
        powerSaveReceiver = null
    }

    private fun start(thermal: Boolean, lowPower: Boolean) {
        stop()
        val notifyDart = { channel.invokeMethod("deviceStateChanged", state(thermal, lowPower)) }
        if (thermal && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val listener = PowerManager.OnThermalStatusChangedListener { notifyDart() }
            runCatching {
                power?.addThermalStatusListener(context.mainExecutor, listener)
                thermalListener = listener
            }
        }
        if (lowPower) {
            val receiver =
                object : BroadcastReceiver() {
                    override fun onReceive(context: Context, intent: Intent) {
                        notifyDart()
                    }
                }
            runCatching {
                context.registerReceiver(
                    receiver,
                    IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED),
                )
                powerSaveReceiver = receiver
            }
        }
    }

    private fun state(thermal: Boolean, lowPower: Boolean): Map<String, Any?> =
        mapOf(
            "thermalState" to if (thermal) thermalStatus() else null,
            "lowPowerMode" to if (lowPower) runCatching { power?.isPowerSaveMode }.getOrNull() else null,
        )

    private fun thermalStatus(): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        return when (runCatching { power?.currentThermalStatus }.getOrNull()) {
            null -> null
            PowerManager.THERMAL_STATUS_NONE -> "none"
            PowerManager.THERMAL_STATUS_LIGHT -> "light"
            PowerManager.THERMAL_STATUS_MODERATE -> "moderate"
            PowerManager.THERMAL_STATUS_SEVERE -> "severe"
            PowerManager.THERMAL_STATUS_CRITICAL -> "critical"
            PowerManager.THERMAL_STATUS_EMERGENCY -> "emergency"
            PowerManager.THERMAL_STATUS_SHUTDOWN -> "shutdown"
            else -> "unknown"
        }
    }

    /** For `storage_sample` and `session_start`'s `device.storageFreeMb`. */
    private fun freeStorageBytes(): Long? =
        runCatching { StatFs(Environment.getExternalStorageDirectory().path).availableBytes }.getOrNull()
}

private fun CaptureCapabilities.toPigeon(): NativeCaptureCapabilities =
    NativeCaptureCapabilities(
        nativeCaptureSupported = nativeCaptureSupported,
        apiLevel = apiLevel.toLong(),
        minNativeApi = minNativeApi.toLong(),
    )

private fun NativeCaptureRequest.toRuntime(): CaptureRequest =
    CaptureRequest(
        requestId = requestId,
        pixelWidth = pixelWidth.toInt(),
        pixelHeight = pixelHeight.toInt(),
        force = force,
        lastDHash = lastDHash,
        masks = masks.map { NormalizedMask(it.x, it.y, it.width, it.height) },
    )

private fun NativeCaptureRequest.toFailed(status: NativeCaptureStatus): NativeCaptureResult =
    NativeCaptureResult(
        requestId = requestId,
        status = status,
        jpeg = ByteArray(0),
        width = 0,
        height = 0,
        dHash = "",
        contentHash = "",
        timings = emptyTimings(),
        renderMode = NativeCaptureRenderMode.UNKNOWN,
        incomplete = false,
    )

private fun CaptureResult.toPigeon(): NativeCaptureResult =
    NativeCaptureResult(
        requestId = requestId,
        status = status.toPigeon(),
        coverage = coverage?.toPigeon(),
        jpeg = jpeg,
        width = width.toLong(),
        height = height.toLong(),
        dHash = dHash,
        contentHash = contentHash,
        timings = timings.toPigeon(),
        renderMode = renderMode.toPigeon(),
        incomplete = incomplete,
    )

private fun CaptureStatus.toPigeon(): NativeCaptureStatus =
    when (this) {
        CaptureStatus.Ok -> NativeCaptureStatus.OK
        CaptureStatus.SkippedByDHash -> NativeCaptureStatus.SKIPPED_BY_DHASH
        CaptureStatus.UnsupportedApi -> NativeCaptureStatus.UNSUPPORTED_API
        CaptureStatus.UnsupportedRenderMode -> NativeCaptureStatus.UNSUPPORTED_RENDER_MODE
        CaptureStatus.SurfaceUnavailable -> NativeCaptureStatus.SURFACE_UNAVAILABLE
        CaptureStatus.Timeout -> NativeCaptureStatus.TIMEOUT
        CaptureStatus.PixelCopyFailed -> NativeCaptureStatus.PIXEL_COPY_FAILED
        CaptureStatus.ProcessingFailed -> NativeCaptureStatus.PROCESSING_FAILED
        CaptureStatus.Cancelled -> NativeCaptureStatus.CANCELLED
        CaptureStatus.Disposed -> NativeCaptureStatus.DISPOSED
        // Values newer than the pinned runtime (0.2.0 adds `SecureWindow`,
        // reported only by window capture, which this plugin never requests).
        // An `else` keeps this file compiling against both 0.1.0 and 0.2.0,
        // and stays after the pin moves: a host can resolve a newer runtime.
        // `CANCELLED` means no Dart fallback and no publish: a fallback status
        // would let RepaintBoundary capture a screen the runtime refused.
        else -> NativeCaptureStatus.CANCELLED
    }

private fun CaptureCoverage.toPigeon(): NativeCaptureCoverage =
    when (this) {
        CaptureCoverage.EngineSurface -> NativeCaptureCoverage.ENGINE_SURFACE
        // 0.2.0 adds `WindowComposite`, which Pigeon already models. Matched by
        // name so this file still compiles against the pinned 0.1.0.
        // TODO: when the pin moves to 0.2.0, replace this with a
        // `CaptureCoverage.WindowComposite ->` branch. Any other unknown value
        // is reported as the engine surface, the only coverage this plugin
        // requests, rather than throwing.
        else ->
            if (name == "WindowComposite") {
                NativeCaptureCoverage.WINDOW_COMPOSITE
            } else {
                NativeCaptureCoverage.ENGINE_SURFACE
            }
    }

private fun RenderMode.toPigeon(): NativeCaptureRenderMode =
    when (this) {
        RenderMode.SurfaceView -> NativeCaptureRenderMode.SURFACE_VIEW
        RenderMode.TextureView -> NativeCaptureRenderMode.TEXTURE_VIEW
        RenderMode.Hybrid -> NativeCaptureRenderMode.HYBRID
        RenderMode.Unknown -> NativeCaptureRenderMode.UNKNOWN
    }

private fun CaptureTimings.toPigeon(): NativeCaptureTimings =
    NativeCaptureTimings(
        surfaceCopyMicros = surfaceCopyMicros,
        maskFillMicros = maskFillMicros,
        dHashMicros = dHashMicros,
        jpegMicros = jpegMicros,
        sha256Micros = sha256Micros,
        pixelReadbackMicros = pixelReadbackMicros,
    )

private fun emptyTimings(): NativeCaptureTimings =
    NativeCaptureTimings(
        surfaceCopyMicros = 0,
        maskFillMicros = 0,
        dHashMicros = 0,
        jpegMicros = 0,
        sha256Micros = 0,
        pixelReadbackMicros = 0,
    )
