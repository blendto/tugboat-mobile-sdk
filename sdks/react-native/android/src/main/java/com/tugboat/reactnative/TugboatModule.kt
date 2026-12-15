package com.tugboat.reactnative

import android.app.Application
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.util.Log
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReadableMap
import com.facebook.react.bridge.ReadableType
import com.facebook.react.module.annotations.ReactModule
import com.tugboat.android.AppInfo
import com.tugboat.android.CollectorConfig
import com.tugboat.android.ErrorMessages
import com.tugboat.android.ErrorTracking
import com.tugboat.android.Tugboat
import com.tugboat.android.TugboatConfig
import com.tugboat.android.TugboatSinkHealth
import com.tugboat.android.adapter.TugboatAdapterApi
import com.tugboat.android.adapter.TugboatAdapters
import java.util.concurrent.atomic.AtomicBoolean

/** Each method is one call to the same-named `Tugboat` function. Nothing throws into the app. */
@OptIn(TugboatAdapterApi::class)
@ReactModule(name = TugboatModule.NAME)
class TugboatModule(reactContext: ReactApplicationContext) : NativeTugboatSpec(reactContext) {
    override fun getName(): String = NAME

    override fun start(config: ReadableMap) = guarded("start") {
        val application = reactApplicationContext.applicationContext as Application
        val collector = config.getMap("collector") ?: error("collector is missing")
        val app = config.getMap("app") ?: error("app is missing")
        val info = packageInfo(application)
        val appInfo = AppInfo(
            name = app.string("name") ?: application.applicationInfo.loadLabel(application.packageManager).toString(),
            version = app.string("version") ?: info?.versionName.orEmpty(),
            buildNumber = app.string("buildNumber") ?: info?.let { longVersionCode(it).toString() }.orEmpty(),
            appId = app.string("appId") ?: application.packageName,
            installationId = app.string("installationId").orEmpty(),
        )
        // A reload recreates the JavaScript context (and this module instance) and runs `start` again.
        // The session this adapter started ends and a new one begins; `start` below is then ignored (the
        // config is kept, but for `maskLevel`, which the newest start config sets). Called first so a session the earlier start never began (a refused config)
        // still starts below. A repeated `start` in the same context (Fast Refresh, a StrictMode double
        // effect) does not restart: `start` below is a no-op.
        if (contexts.startedFromNewContext(this)) {
            // The navigation the earlier context reported is stale: the new one reports its own.
            TugboatAdapters.clearHostNavigation()
            ReactNativeMasks.reset()
            // The new session masks at the level of this start config, not the first one's (BLE-780).
            TugboatAdapters.restartWithMaskLevel(MaskLevels.parse(config.string("maskLevel")))
        }
        // Read at start; a later `start` in the same process changes it for paths built from then on.
        identity.testIdInPath = config.getMap("identity")?.bool("testIdInPath", true) ?: true
        ReactNativeMasks.warnIfUnverified()
        // Opt-in (BLE-784): only `deviceFarmOverrides: true` reads the launch intent's extras, as Flutter's
        // `withDeviceFarmOverrides()` does. Without it the extras are not looked at here.
        val farm = if (config.strictBool("deviceFarmOverrides")) launchExtras() else DeviceFarmLaunch.OFF
        val debuggable = application.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        val merged = farm.mergeInto(
            enabled = config.bool("enabled", false),
            emitSceneInventory = config.strictBool("emitSceneInventory"),
            // Missing: Tugboat's collector (JavaScript fills it in too).
            baseUrl = collector.string("baseUrl") ?: CollectorConfig.DEFAULT_BASE_URL,
            debuggable = debuggable,
        )
        // `errorTracking` (BLE-658), checked in JavaScript; absent, error tracking is off and nothing is
        // recorded. `uncaughtExceptions` also turns on the native uncaught exception hook: it records
        // crashes in native code, and its disk path keeps a fatal JavaScript error.
        val tracking = if (config.hasKey("errorTracking") && config.getType("errorTracking") == ReadableType.Map) {
            ReactNativeErrors.Options.of(config.getMap("errorTracking"))
        } else {
            null
        }
        ReactNativeErrors.configure(tracking ?: ReactNativeErrors.Options.OFF, appInfo)
        // Only the frame-size options read this: unreadable, they are the defaults (which change nothing).
        val sizing: Map<String, Any?> = runCatching { config.toHashMap() }.getOrDefault(emptyMap())
        Tugboat.start(
            application,
            TugboatConfig(
                collector = CollectorConfig(
                    baseUrl = merged.baseUrl,
                    apiKey = collector.string("apiKey").orEmpty(),
                ),
                app = appInfo,
                enabled = merged.enabled,
                emitSceneInventory = merged.emitSceneInventory,
                // Blank is omitted by the host. A wrong type is ignored, never thrown.
                explorationRunId = if (config.hasKey("explorationRunId") && config.getType("explorationRunId") == ReadableType.String) {
                    config.getString("explorationRunId")?.trim()?.takeIf { it.isNotEmpty() }
                } else {
                    null
                },
                // An unknown or missing level is allTextAndMedia (`MaskLevels`); JavaScript sends a checked name.
                maskLevel = MaskLevels.parse(config.string("maskLevel")),
                captureFocusChanges = config.bool("captureFocusChanges", false),
                captureSystemInput = config.bool("captureSystemInput", false),
                captureDiagnostics = config.bool("captureDiagnostics", false),
                captureResultFrames = config.bool("captureResultFrames", false),
                durableOutbox = config.bool("durableOutbox", false),
                sdkVersion = config.string("sdkVersion"),
                // Checked in JavaScript; the host checks the ranges again (one warning) and bounds the ratio.
                capturePixelRatio = CaptureSizingOptions.pixelRatio(sizing["capturePixelRatio"]),
                captureMaxWidth = CaptureSizingOptions.limit(sizing["captureMaxWidth"]),
                captureMaxHeight = CaptureSizingOptions.limit(sizing["captureMaxHeight"]),
                degradedCaptureScale = CaptureSizingOptions.degradedScale(sizing["degradedCaptureScale"]),
                errorTracking = tracking?.let {
                    ErrorTracking(
                        autocapture = it.uncaughtExceptions,
                        messages = if (it.dropMessages) ErrorMessages.Drop else ErrorMessages.Keep,
                    )
                },
            ),
        )
        if (config.bool("captureNetwork", true)) {
            val hosts = config.getArray("networkAllowHosts")?.toArrayList()?.mapNotNull { it as? String }.orEmpty()
            // Raw values: a wrong type (or a non-string entry) must keep no error body, not be ignored.
            val raw = config.toHashMap()
            val rules = TugboatNetwork.rulesOf(raw["networkErrorBodyDenyUrls"], raw["networkErrorBodyUrls"])
            // `networkRoutes` / `networkUnmatchedRoutes` (BLE-671), raw for the same reason.
            val routes = RoutePatterns.of(raw["networkRoutes"], raw["networkUnmatchedRoutes"])
            TugboatNetwork.enable(hosts.toSet(), rules, routes)
        } else {
            TugboatNetwork.disable()
        }
    }

    override fun activate(activationRequestId: String) = guarded("activate") { Tugboat.activate(activationRequestId) }

    override fun deactivate() = guarded("deactivate") { Tugboat.deactivate() }

    override fun stop() = guarded("stop") {
        contexts.reset()
        Tugboat.stop()
    }

    override fun reportNavigation(facts: String, seeds: String, focusedRoute: String?, routePaths: String) =
        guarded("reportNavigation") {
            TugboatAdapters.reportNavigation(facts, seeds, focusedRoute, routePaths)
        }

    // Expo's `fetch` on iOS is recorded by a JavaScript wrapper; on Android the OkHttp interceptor already
    // records `expo/fetch`, and the wrapper is never installed here. No-ops, kept for the shared spec.
    override fun beginFetchCall(id: String, method: String, url: String) = Unit

    override fun endFetchCall(id: String, outcome: String, statusCode: Double) = Unit

    // `<Tugboat.Sensitive>` says a mark exists; native reads the rectangles at draw time.
    override fun expectMask(id: String) = guarded("expectMask") { ReactNativeMasks.expect(id) }

    override fun releaseMask(id: String) = guarded("releaseMask") { ReactNativeMasks.release(id) }

    /**
     * The process-wide sink counters. The promise resolves once and never rejects: `Tugboat.health`
     * never throws into its callback's caller, and a failure to build the answer resolves zeros.
     */
    override fun health(promise: Promise) {
        val answered = AtomicBoolean(false)
        fun answer(health: TugboatSinkHealth) {
            if (!answered.compareAndSet(false, true)) return
            guarded("health") {
                promise.resolve(
                    Arguments.createMap().apply {
                        // Doubles: a JavaScript number holds a count exactly far beyond any real one.
                        putDouble("pending", health.pending.toDouble())
                        putDouble("accepted", health.accepted.toDouble())
                        putDouble("dropped", health.dropped.toDouble())
                    },
                )
            }
        }
        try {
            Tugboat.health { answer(it) }
        } catch (t: Throwable) {
            Log.w(TAG, "health failed", t)
            answer(TugboatSinkHealth(0, 0, 0))
        }
    }

    /**
     * `Tugboat.captureException` and the JavaScript hooks: an error from its parts. Synchronous (on the
     * JavaScript thread), so a fatal error is on disk before React Native's own handler runs.
     */
    override fun captureException(input: ReadableMap): Boolean = try {
        ReactNativeErrors.capture(input.toHashMap())
    } catch (t: Throwable) {
        Log.w(TAG, "captureException failed", t)
        false
    }

    override fun setUserId(id: String?) = guarded("setUserId") { Tugboat.setUserId(id) }

    override fun setTraits(traits: ReadableMap) = guarded("setTraits") { Tugboat.setTraits(traits.toHashMap()) }

    private fun guarded(what: String, block: () -> Unit) {
        try {
            block()
        } catch (t: Throwable) {
            Log.w(TAG, "$what failed", t)
        }
    }

    @Suppress("DEPRECATION")
    private fun packageInfo(application: Application) = try {
        application.packageManager.getPackageInfo(application.packageName, 0)
    } catch (_: PackageManager.NameNotFoundException) {
        null
    }

    @Suppress("DEPRECATION")
    private fun longVersionCode(info: android.content.pm.PackageInfo): Long =
        if (android.os.Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    private fun ReadableMap.string(key: String): String? =
        if (hasKey(key) && !isNull(key)) getString(key)?.takeIf { it.isNotBlank() } else null

    /**
     * The launch activity's extras, raw. No extras is "off". No activity or intent yet (`start` ran before the host
     * activity attached) is also "off", with one warning so an automation run can see why. Never throws.
     */
    private fun launchExtras(): DeviceFarmLaunch = try {
        val intent = reactApplicationContext.currentActivity?.intent
        if (intent == null && warnedNoLaunchIntent.compareAndSet(false, true)) {
            Log.w(
                LOG_TAG,
                "deviceFarmOverrides is on but there is no launch activity or intent at start; the launch extras are not applied",
            )
        }
        val extras = intent?.extras
        DeviceFarmLaunch.parse { name -> extras?.get(name) }
    } catch (t: Throwable) {
        Log.w(TAG, "launch extras unreadable", t)
        DeviceFarmLaunch.OFF
    }

    /** True only for a boolean `true`: a wrong type (a string, a number) is false and never throws. */
    private fun ReadableMap.strictBool(key: String): Boolean =
        hasKey(key) && getType(key) == ReadableType.Boolean && getBoolean(key)

    private fun ReadableMap.bool(key: String, default: Boolean): Boolean =
        if (hasKey(key) && !isNull(key)) getBoolean(key) else default

    companion object {
        const val NAME = "Tugboat"
        private const val TAG = "TugboatRN"

        /** The host's log tag (`TUGBOAT_LAUNCH`), so Device Farm log filters on `Tugboat` see the warning. */
        private const val LOG_TAG = "Tugboat"
        private val warnedNoLaunchIntent = AtomicBoolean(false)

        /** The module instance (JavaScript context) that last called `start`. Brownfield is out of scope. */
        private val contexts = JsContextTracker()
    }
}
