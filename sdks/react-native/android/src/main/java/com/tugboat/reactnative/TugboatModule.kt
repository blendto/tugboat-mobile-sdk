package com.tugboat.reactnative

import android.app.Application
import android.content.pm.PackageManager
import android.util.Log
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReadableMap
import com.facebook.react.module.annotations.ReactModule
import com.tugboat.android.AppInfo
import com.tugboat.android.CollectorConfig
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
        // config is kept). Called first so a session the earlier start never began (a refused config)
        // still starts below. A repeated `start` in the same context (Fast Refresh, a StrictMode double
        // effect) does not restart: `start` below is a no-op.
        if (contexts.startedFromNewContext(this)) {
            // The navigation the earlier context reported is stale: the new one reports its own.
            TugboatAdapters.clearHostNavigation()
            ReactNativeMasks.reset()
            Tugboat.restart()
        }
        // Read at start; a later `start` in the same process changes it for paths built from then on.
        identity.testIdInPath = config.getMap("identity")?.bool("testIdInPath", true) ?: true
        ReactNativeMasks.warnIfUnverified()
        Tugboat.start(
            application,
            TugboatConfig(
                collector = CollectorConfig(
                    baseUrl = collector.string("baseUrl").orEmpty(),
                    apiKey = collector.string("apiKey").orEmpty(),
                ),
                app = appInfo,
                enabled = config.bool("enabled", false),
                // maskLevel is not read: only allTextAndMedia exists, and it is the default.
                captureFocusChanges = config.bool("captureFocusChanges", false),
                captureSystemInput = config.bool("captureSystemInput", false),
                captureDiagnostics = config.bool("captureDiagnostics", false),
                durableOutbox = config.bool("durableOutbox", false),
                sdkVersion = config.string("sdkVersion"),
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

    private fun ReadableMap.bool(key: String, default: Boolean): Boolean =
        if (hasKey(key) && !isNull(key)) getBoolean(key) else default

    companion object {
        const val NAME = "Tugboat"
        private const val TAG = "TugboatRN"

        /** The module instance (JavaScript context) that last called `start`. Brownfield is out of scope. */
        private val contexts = JsContextTracker()
    }
}
