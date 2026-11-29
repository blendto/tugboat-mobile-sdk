package com.tugboat.reactnative

import android.content.Context
import android.util.Log
import com.facebook.react.modules.network.OkHttpClientFactory
import com.facebook.react.modules.network.OkHttpClientProvider
import com.tugboat.android.okhttp.TugboatOkHttpInterceptor
import okhttp3.OkHttpClient
import okhttp3.Request

/**
 * Records `fetch`, `XMLHttpRequest` and Expo's `expo/fetch`: all of them build their
 * OkHttp client from `OkHttpClientProvider`, so one client factory reaches them. The
 * route is the URL path, never the URL or query.
 *
 * [installFactory] runs at process start (`TugboatInitProvider`) and is never undone:
 * React Native and Expo cache their client on first use, so a factory installed later
 * misses the calls made before it. What is recorded is decided per call, in
 * [route]: nothing unless `Tugboat.start` turned `captureNetwork` on. With it off the
 * client behaves as the default one does (the interceptor passes every call through).
 *
 * The factory slot is single: a factory another library or the app sets later replaces
 * this one, and [check] logs that. One set earlier is wrapped, not replaced.
 */
internal object TugboatNetwork {
    private const val TAG = "TugboatRN"

    /** Hosts to record (empty: all), or null while network capture is off. */
    @Volatile
    private var allowHosts: Set<String>? = null

    private var factory: OkHttpClientFactory? = null

    /** Installs the client factory once; later calls only re-check it. Never throws. */
    @Synchronized
    fun installFactory(context: Context) {
        if (factory != null) return
        try {
            val appContext = context.applicationContext ?: context
            val previous = currentFactory()
            if (previous != null) Log.w(TAG, "an OkHttp client factory was set before Tugboat's; wrapping it")
            val ours = OkHttpClientFactory { newClient(appContext, previous) }
            factory = ours
            OkHttpClientProvider.setOkHttpClientFactory(ours)
        } catch (t: Throwable) {
            Log.w(TAG, "network capture is unavailable: client factory not installed", t)
        }
    }

    /** `captureNetwork: true`: records calls to [hosts] (all when empty). */
    @Synchronized
    fun enable(hosts: Set<String>) {
        // OkHttp lower-cases hosts.
        allowHosts = hosts.map { it.lowercase() }.toSet()
        check()
    }

    /** `captureNetwork: false`: the factory stays (clients are cached) but records nothing. */
    @Synchronized
    fun disable() {
        allowHosts = null
    }

    /** Logs when something else replaced the factory: calls through its clients are not recorded. */
    private fun check() {
        val ours = factory ?: return
        val current = currentFactory()
        if (current !== ours) {
            Log.w(
                TAG,
                "the OkHttp client factory is no longer Tugboat's (another library or the app replaced it): " +
                    "fetch and XMLHttpRequest calls made through its clients are not recorded",
            )
        }
    }

    private fun newClient(context: Context, previous: OkHttpClientFactory?): OkHttpClient {
        // Expo casts the cookie jar to CookieJarContainer: the default builder has it.
        val builder = previous?.createNewNetworkModuleClient()?.newBuilder()
            ?: OkHttpClientProvider.createClientBuilder(context)
        // Image loads (Fresco, expo-image) and the development server's client are not network calls
        // of the app.
        if (!isInternalClient(Throwable().stackTrace)) {
            builder.addInterceptor(TugboatOkHttpInterceptor(::route))
        }
        return builder.build()
    }

    /**
     * True when the client is being built for an image pipeline (React Native's Fresco, `expo-image`'s
     * Glide) or for React Native's dev support (debug builds): not calls the app makes.
     */
    internal fun isInternalClient(stack: Array<StackTraceElement>): Boolean =
        stack.any {
            it.className.startsWith("com.facebook.react.modules.fresco.") ||
                it.className.startsWith("com.facebook.react.devsupport.") ||
                it.className.startsWith("expo.modules.image.")
        }

    private fun route(request: Request): String? {
        val hosts = allowHosts ?: return null
        // A WebSocket handshake (the development server's connection) is not a fetch or XHR call.
        if (request.header("Upgrade").equals("websocket", ignoreCase = true)) return null
        if (hosts.isNotEmpty() && request.url.host !in hosts) return null
        return request.url.encodedPath
    }

    /** Reads `OkHttpClientProvider.factory` (internal in React Native); null when unreadable. */
    private fun currentFactory(): OkHttpClientFactory? = try {
        val field = OkHttpClientProvider::class.java.getDeclaredField("factory")
        field.isAccessible = true
        field.get(null) as? OkHttpClientFactory
    } catch (_: Throwable) {
        null
    }
}
