package com.tugboat.reactnative

import com.facebook.react.bridge.ReadableMap
import com.facebook.react.common.JavascriptException
import com.tugboat.android.AppInfo
import com.tugboat.android.adapter.TugboatAdapterApi
import com.tugboat.android.adapter.TugboatAdapters

/**
 * React Native's JavaScript errors (BLE-658): `Tugboat.captureException` and the JavaScript hooks send
 * an error as parts (`src/errorTracking.ts`), recorded through [TugboatAdapters.captureException].
 */
@OptIn(TugboatAdapterApi::class)
internal object ReactNativeErrors {
    /** `errorTracking` of the `start` config, as JavaScript checked it. */
    data class Options(
        val uncaughtExceptions: Boolean,
        val unhandledRejections: Boolean,
        val dropMessages: Boolean,
        val buildId: String?,
    ) {
        companion object {
            val OFF = Options(uncaughtExceptions = false, unhandledRejections = false, dropMessages = false, buildId = null)

            /**
             * Null when `errorTracking` is not set: error tracking is off and nothing is recorded, a manual
             * `captureException` included. Only a boolean `true` turns a hook on; a `messages` value other
             * than `keep` drops messages.
             */
            fun of(map: ReadableMap?): Options? = of(map?.toHashMap())

            fun of(map: Map<String, Any?>?): Options? {
                if (map == null) return null
                val autocapture = map["autocapture"] as? Map<*, *>
                val messages = map["messages"]
                return Options(
                    uncaughtExceptions = autocapture?.get("uncaughtExceptions") == true,
                    unhandledRejections = autocapture?.get("unhandledRejections") == true,
                    dropMessages = messages != null && messages != "keep",
                    buildId = (map["buildId"] as? String)?.trim()?.takeIf { it.isNotEmpty() },
                )
            }
        }
    }

    /** The `buildId` of JavaScript errors: the config's, else `<appId>@<version>+<buildNumber>`. */
    @Volatile
    var buildId: String? = null
        private set

    /** Whether the JavaScript global handler records uncaught errors (React Native's native rethrow of them is then skipped). */
    @Volatile
    var recordsUncaughtJs: Boolean = false
        private set

    fun configure(options: Options, app: AppInfo) {
        buildId = options.buildId ?: defaultBuildId(app)
        recordsUncaughtJs = options.uncaughtExceptions
        // React Native rethrows a fatal JavaScript error as a `JavascriptException`, after the JavaScript
        // handler recorded it: the native hook passes it on without recording it a second time.
        TugboatAdapters.setUncaughtExceptionFilter(if (options.uncaughtExceptions) ::isReactNativeRethrow else null)
    }

    fun defaultBuildId(app: AppInfo): String = "${app.appId}@${app.version}+${app.buildNumber}"

    /** A [JavascriptException], or an exception caused by one, while the JavaScript handler records. */
    fun isReactNativeRethrow(throwable: Throwable): Boolean {
        if (!recordsUncaughtJs) return false
        var current: Throwable? = throwable
        var depth = 0
        while (current != null && depth++ < 8) {
            if (current is JavascriptException) return true
            current = current.cause
        }
        return false
    }

    /** `{exceptions: [{type, value?, stack?}], mechanism, handled, fatal, properties?}`; true when recorded. */
    fun capture(input: Map<String, Any?>): Boolean {
        val parts = parts(input["exceptions"])
        if (parts.isEmpty()) return false
        val mechanism = (input["mechanism"] as? String)?.takeIf { it.isNotBlank() } ?: "manual"
        @Suppress("UNCHECKED_CAST")
        val properties = (wholeNumbers(input["properties"]) as? Map<String, Any?>)?.takeIf { it.isNotEmpty() }
        TugboatAdapters.captureException(
            parts,
            mechanism = mechanism,
            handled = input["handled"] == true,
            fatal = input["fatal"] == true,
            buildId = buildId,
            properties = properties,
        )
        return true
    }

    /**
     * The bridge hands every JavaScript number over as a `Double`: a whole one within ±2^53 becomes a
     * `Long`, so `attempt: 2` is recorded as `2`, as on iOS, not `2.0`.
     */
    fun wholeNumbers(value: Any?): Any? = when (value) {
        is Double -> if (value % 1.0 == 0.0 && kotlin.math.abs(value) <= MAX_SAFE_INTEGER) value.toLong() else value
        is Map<*, *> -> value.entries.associate { (key, item) -> key to wholeNumbers(item) }
        is List<*> -> value.map(::wholeNumbers)
        else -> value
    }

    private const val MAX_SAFE_INTEGER = 9007199254740991.0

    fun parts(raw: Any?): List<TugboatAdapters.ExceptionPart> {
        val list = raw as? List<*> ?: return emptyList()
        return list.mapNotNull { entry ->
            val map = entry as? Map<*, *> ?: return@mapNotNull null
            val type = (map["type"] as? String)?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            TugboatAdapters.ExceptionPart(type, map["value"] as? String, map["stack"] as? String)
        }
    }
}
