package com.tugboat.reactnative

import android.content.Context
import android.util.Log
import com.facebook.react.modules.network.NetworkingModule
import com.facebook.react.modules.network.OkHttpClientFactory
import com.facebook.react.modules.network.OkHttpClientProvider
import com.tugboat.android.ErrorBodyUrlRules
import com.tugboat.android.okhttp.TugboatOkHttpInterceptor
import okhttp3.OkHttpClient
import okhttp3.Request

/**
 * Records `fetch`, `XMLHttpRequest` and Expo's `expo/fetch`: all of them build their
 * OkHttp client from `OkHttpClientProvider`, so one client factory reaches them. The
 * route is the URL path, or the `networkRoutes` pattern the path matches (BLE-671, [RoutePatterns]),
 * never the URL or query.
 *
 * [installFactory] runs at process start (`TugboatInitProvider`) and is never undone:
 * React Native and Expo cache their client on first use, so a factory installed later
 * misses the calls made before it. What is recorded is decided per call, in
 * [route]: nothing unless `Tugboat.start` turned `captureNetwork` on. Clients that are
 * never recorded (see [isInternalClient]) are the default ones, without the interceptor.
 * The others differ from the default only by an interceptor that passes every call
 * through while capture is off.
 *
 * The factory slot is single. A factory set before ours is wrapped. A factory the app
 * sets after ours (usually for certificate pinning) replaces ours: [enable] then
 * falls back to `NetworkingModule.setCustomClientBuilder`, which still records
 * React Native's `fetch` and `XMLHttpRequest` (not `expo/fetch`, whose client the app's
 * factory builds without us).
 */
internal object TugboatNetwork {
    private const val TAG = "TugboatRN"
    private const val PROVIDER = "com.facebook.react.modules.network.OkHttpClientProvider"

    /** Hosts to record (empty: all), or null while network capture is off. */
    @Volatile
    private var allowHosts: Set<String>? = null

    /** The error-body URL rules from `start` (BLE-623), or null: keep every error body. Read per call. */
    @Volatile
    private var errorBodyRules: ErrorBodyUrlRules? = null

    /** `networkRoutes` / `networkUnmatchedRoutes` from `start` (BLE-671). Read per call. */
    @Volatile
    private var routes: RoutePatterns = RoutePatterns.NONE

    private var factory: OkHttpClientFactory? = null
    private var factoryFailed = false

    /** True while [enable] has put the interceptor on `NetworkingModule` instead of the factory. */
    private var fallbackSet = false

    /** Installs the client factory once; later calls do nothing. Never throws. */
    @Synchronized
    fun installFactory(context: Context) {
        if (factory != null || factoryFailed) return
        try {
            val appContext = context.applicationContext ?: context
            val previous = readFactory().getOrNull()
            if (previous != null) Log.w(TAG, "an OkHttp client factory was set before Tugboat's; wrapping it")
            val ours = OkHttpClientFactory { newClient(appContext, previous) }
            factory = ours
            OkHttpClientProvider.setOkHttpClientFactory(ours)
        } catch (t: Throwable) {
            factoryFailed = true
            Log.w(TAG, "client factory not installed", t)
        }
    }

    /**
     * `captureNetwork: true`: records calls to [hosts] (all when empty). Error bodies are kept
     * only for URLs the rules allow: [errorBodyDenyUrls] and [errorBodyUrls] are as for
     * `TugboatOkHttpInterceptor` (null [errorBodyUrls]: any URL; both unset: every body).
     */
    @Synchronized
    fun enable(hosts: Set<String>, rules: ErrorBodyUrlRules? = null, routePatterns: RoutePatterns = RoutePatterns.NONE) {
        // OkHttp lower-cases hosts.
        allowHosts = hosts.map { it.lowercase() }.toSet()
        errorBodyRules = rules
        routes = routePatterns
        routePatterns.warning?.let { Log.w(TAG, it) }
        if (factoryIsOurs()) clearFallback() else setFallback()
    }

    private var warnedMalformedRules = false

    /**
     * The rules from the raw `networkErrorBodyDenyUrls` / `networkErrorBodyUrls` option values
     * (BLE-623). Unset (null) lists restrict nothing: null. A value that is not a list of strings
     * fails CLOSED, never open: the rules allow no URL, so no error body is kept, and one warning
     * says why.
     */
    @Synchronized
    fun rulesOf(denyUrls: Any?, allowUrls: Any?): ErrorBodyUrlRules? {
        val deny = stringList(denyUrls)
        val allow = stringList(allowUrls)
        if (deny === MALFORMED || allow === MALFORMED) {
            if (!warnedMalformedRules) {
                warnedMalformedRules = true
                Log.w(TAG, "networkErrorBodyDenyUrls and networkErrorBodyUrls must be arrays of strings: no error body is kept.")
            }
            return ErrorBodyUrlRules(emptyList(), emptyList())
        }
        if (deny == null && allow == null) return null
        return ErrorBodyUrlRules(deny.orEmpty(), allow)
    }

    private val MALFORMED: List<String> = listOf("malformed")

    /** null: unset. The strings. [MALFORMED]: anything else. */
    private fun stringList(value: Any?): List<String>? = when {
        value == null -> null
        value is List<*> && value.all { it is String } -> value.map { it as String }
        else -> MALFORMED
    }

    /** `captureNetwork: false`: the factory stays (clients are cached) but records nothing. */
    @Synchronized
    fun disable() {
        allowHosts = null
        errorBodyRules = null
        routes = RoutePatterns.NONE
        clearFallback()
    }

    /**
     * Whether the factory in the provider's slot is ours. False also when installing it failed.
     * When the slot cannot be read (React Native changed its internals) this is assumed true.
     */
    private fun factoryIsOurs(): Boolean {
        val ours = factory
        if (ours == null) {
            Log.w(TAG, "the OkHttp client factory is not installed: recording through NetworkingModule only")
            return false
        }
        val current = readFactory().getOrElse {
            Log.w(TAG, "cannot read the OkHttp client factory; assuming it is Tugboat's", it)
            return true
        }
        if (current !== ours) {
            Log.w(
                TAG,
                "the OkHttp client factory is no longer Tugboat's (the app or another library replaced it): " +
                    "recording React Native's fetch and XMLHttpRequest through NetworkingModule; " +
                    "expo/fetch calls are not recorded",
            )
            return false
        }
        return true
    }

    /** Records fetch and XHR through `NetworkingModule` (the 0.0.11 behaviour). */
    private fun setFallback() {
        NetworkingModule.setCustomClientBuilder(
            object : NetworkingModule.CustomClientBuilder {
                override fun apply(builder: OkHttpClient.Builder) {
                    builder.addInterceptor(TugboatOkHttpInterceptor({ errorBodyRules }, ::route))
                }
            },
        )
        fallbackSet = true
    }

    /** Removes the fallback if this object set it: an app's own builder stays. */
    private fun clearFallback() {
        if (!fallbackSet) return
        fallbackSet = false
        NetworkingModule.setCustomClientBuilder(null)
    }

    private fun newClient(context: Context, previous: OkHttpClientFactory?): OkHttpClient {
        val recorded = !isInternalClient(Throwable().stackTrace)
        // Expo casts the cookie jar to CookieJarContainer: both default builders have it. A client
        // that is never recorded is exactly the default createClient() one (no disk cache).
        val builder = previous?.createNewNetworkModuleClient()?.newBuilder()
            ?: if (recorded) {
                OkHttpClientProvider.createClientBuilder(context)
            } else {
                OkHttpClientProvider.createClientBuilder()
            }
        if (recorded) builder.addInterceptor(TugboatOkHttpInterceptor({ errorBodyRules }, ::route))
        return builder.build()
    }

    /**
     * True when the client is not one the app's `fetch` or XHR uses, so it is never recorded:
     * the shared client (`OkHttpClientProvider.getOkHttpClient()`, built once and cached, used by
     * many libraries; the same whoever asks first), an image pipeline (React Native's Fresco,
     * `expo-image`'s Glide) or React Native's dev support (debug builds).
     */
    internal fun isInternalClient(stack: Array<StackTraceElement>): Boolean =
        stack.any {
            (it.className == PROVIDER && it.methodName == "getOkHttpClient") ||
                it.className.startsWith("com.facebook.react.modules.fresco.") ||
                it.className.startsWith("com.facebook.react.devsupport.") ||
                it.className.startsWith("expo.modules.image.")
        }

    private fun route(request: Request): String? = route(allowHosts, request)

    /**
     * The route to record for [request]: the matching `networkRoutes` pattern, else the path
     * (`networkUnmatchedRoutes: 'path'`); null: capture off ([hosts] null), WebSocket, another host,
     * or a path no pattern matches with `'drop'`.
     */
    internal fun route(hosts: Set<String>?, request: Request, patterns: RoutePatterns = routes): String? {
        hosts ?: return null
        // A WebSocket handshake (the development server's connection) is not a fetch or XHR call.
        if (request.header("Upgrade").equals("websocket", ignoreCase = true)) return null
        if (hosts.isNotEmpty() && request.url.host !in hosts) return null
        return patterns.route(request.url.encodedPath)
    }

    /** Reads `OkHttpClientProvider.factory` (internal in React Native): the factory or null, or a failure. */
    private fun readFactory(): Result<OkHttpClientFactory?> = runCatching {
        val field = OkHttpClientProvider::class.java.getDeclaredField("factory")
        field.isAccessible = true
        field.get(null) as? OkHttpClientFactory
    }
}
