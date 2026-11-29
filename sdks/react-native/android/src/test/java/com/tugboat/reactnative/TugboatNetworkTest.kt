package com.tugboat.reactnative

import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TugboatNetworkTest {
    private val provider = "com.facebook.react.modules.network.OkHttpClientProvider"

    private fun stack(vararg frames: Pair<String, String>) =
        frames.map { StackTraceElement(it.first, it.second, null, -1) }.toTypedArray()

    private fun get(url: String, upgrade: String? = null) =
        Request.Builder().url(url).apply { if (upgrade != null) header("Upgrade", upgrade) }.build()

    @Test
    fun sharedClientIsInternal() {
        assertTrue(
            TugboatNetwork.isInternalClient(
                stack(provider to "createClient", provider to "getOkHttpClient", "a.B" to "c"),
            ),
        )
    }

    @Test
    fun fetchAndXhrClientsAreNotInternal() {
        assertFalse(
            TugboatNetwork.isInternalClient(
                stack(provider to "createClient", "com.facebook.react.modules.network.NetworkingModule" to "<init>"),
            ),
        )
        assertFalse(
            TugboatNetwork.isInternalClient(
                stack(provider to "createClient", "expo.modules.fetch.ExpoFetchModule" to "createClient"),
            ),
        )
        assertFalse(TugboatNetwork.isInternalClient(stack("other.Provider" to "getOkHttpClient")))
        assertFalse(TugboatNetwork.isInternalClient(emptyArray()))
    }

    @Test
    fun imagePipelinesAndDevSupportAreInternal() {
        assertTrue(
            TugboatNetwork.isInternalClient(
                stack("com.facebook.react.modules.fresco.FrescoModule" to "getDefaultConfigBuilder"),
            ),
        )
        assertTrue(
            TugboatNetwork.isInternalClient(
                stack("com.facebook.react.devsupport.DevSupportHttpClient" to "<clinit>"),
            ),
        )
        assertTrue(
            TugboatNetwork.isInternalClient(
                stack("expo.modules.image.ExpoImageOkHttpClientGlideModule" to "registerComponents"),
            ),
        )
    }

    @Test
    fun routeRecordsNothingWhileCaptureIsOff() {
        assertNull(TugboatNetwork.route(null, get("https://api.example.com/v1/items")))
    }

    @Test
    fun routeIsThePathOnly() {
        assertEquals(
            "/v1/items",
            TugboatNetwork.route(emptySet(), get("https://api.example.com/v1/items?token=secret")),
        )
    }

    @Test
    fun routeFiltersByHost() {
        val hosts = setOf("api.example.com")
        assertEquals("/a", TugboatNetwork.route(hosts, get("https://api.example.com/a")))
        assertNull(TugboatNetwork.route(hosts, get("https://other.example.com/a")))
    }

    @Test
    fun unsetErrorBodyListsRestrictNothing() {
        assertNull(TugboatNetwork.rulesOf(null, null))
    }

    @Test
    fun wellFormedErrorBodyListsBecomeRules() {
        val rules = TugboatNetwork.rulesOf(arrayListOf("api.example.com/auth/*"), null)!!
        assertEquals(listOf("api.example.com/auth/*"), rules.denyUrls)
        assertNull(rules.urls)
        val allow = TugboatNetwork.rulesOf(null, arrayListOf("api.example.com"))!!
        assertEquals(emptyList<String>(), allow.denyUrls)
        assertEquals(listOf("api.example.com"), allow.urls)
    }

    @Test
    fun aMalformedErrorBodyListKeepsNoErrorBody() {
        // A string, a map, a non-string entry: fail closed (allow no URL), never open.
        for (bad in listOf<Any>("api.example.com/auth/*", mapOf("a" to 1), arrayListOf("ok.example.com", 7), arrayListOf<Any?>(null))) {
            val deny = TugboatNetwork.rulesOf(bad, null)!!
            assertEquals(emptyList<String>(), deny.urls)
            val allow = TugboatNetwork.rulesOf(arrayListOf("ok.example.com"), bad)!!
            assertEquals(emptyList<String>(), allow.urls)
        }
    }

    @Test
    fun routeSkipsWebSocketHandshakes() {
        assertNull(TugboatNetwork.route(emptySet(), get("http://localhost:8081/message", upgrade = "WebSocket")))
    }
}
