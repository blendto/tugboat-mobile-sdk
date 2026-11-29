package com.tugboat.reactnative

import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.io.File

/**
 * BLE-671: `networkRoutes` and `networkUnmatchedRoutes`, run against
 * `conformance/network/route_patterns.json`, the file `ReactNativeRoutesTests.swift` (iOS) and
 * `npm test` also run. Robolectric supplies a real `org.json`.
 */
@RunWith(RobolectricTestRunner::class)
class RoutePatternsTest {
    private val conformance = File(System.getProperty("tugboat.conformance")!!)

    private fun read(relative: String) = JSONObject(File(conformance, relative).readText())

    /** `JSONObject.NULL` and `JSONArray` to what `ReadableMap.toHashMap()` hands native: null and `List`. */
    private fun plain(value: Any?): Any? = when (value) {
        null, JSONObject.NULL -> null
        is JSONArray -> (0 until value.length()).map { plain(value.get(it)) }
        is JSONObject -> value.keys().asSequence().associateWith { plain(value.get(it)) }
        else -> value
    }

    @Test
    fun everyCaseRecordsTheRoutePinned() {
        val cases = read("network/route_patterns.json").getJSONArray("cases")
        assertTrue(cases.length() >= 80)
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val name = case.getString("name")
            val routes = RoutePatterns.of(plain(case.opt("networkRoutes")), plain(case.opt("networkUnmatchedRoutes")))
            val expected = if (case.isNull("route")) null else case.getString("route")
            assertEquals(name, expected, routes.route(case.getString("path")))
            assertEquals("$name warns", case.optBoolean("warns", false), routes.warning != null)
        }
    }

    @Test
    fun normalisationMatchesTheEnginesUrlPathVectors() {
        // The port of normalize_url_path reads every raw path the way the engine does.
        val vectors = read("url_path_vectors.json").getJSONArray("vectors")
        assertTrue(vectors.length() >= 15)
        for (i in 0 until vectors.length()) {
            val vector = vectors.getJSONObject(i)
            val raw = vector.optString("okhttpPath", vector.optString("rawPath", vector.getString("path")))
            assertEquals(vector.getString("name"), vector.getString("path"), normalizeUrlPath(raw))
        }
    }

    @Test
    fun aPatternLongerThanTheRouteLimitIsRefused() {
        assertNotNull(RoutePatterns.compile("/" + "a".repeat(255)))
        assertNull(RoutePatterns.compile("/" + "a".repeat(256)))
        assertTrue(RoutePatterns.of(listOf("/" + "a".repeat(256)), null).warning != null)
    }

    @Test
    fun nothingConfiguredIsTheShippedBehaviour() {
        assertSame(RoutePatterns.NONE, RoutePatterns.of(null, null))
        assertSame(RoutePatterns.NONE, RoutePatterns.of(emptyList<String>(), "path"))
        assertEquals("/reset/token", RoutePatterns.NONE.route("/reset/token"))
    }

    @Test
    fun theWarningNamesTheRefusedPattern() {
        val warning = RoutePatterns.of(listOf("/orders/:id?x=1"), null).warning!!
        assertTrue(warning, warning.contains("/orders/:id?x=1"))
        assertTrue(warning, warning.contains("not recorded"))
    }

    private fun get(url: String) = Request.Builder().url(url).build()

    @Test
    fun theRouteOfARequestIsThePatternAndNeverTheQuery() {
        val routes = RoutePatterns.of(listOf("/orders/:id"), "drop")
        assertEquals(
            "/orders/:id",
            TugboatNetwork.route(emptySet(), get("https://api.example.com/orders/8841?email=a@b.com&token=t"), routes),
        )
        assertNull(TugboatNetwork.route(emptySet(), get("https://api.example.com/reset/abc?token=t"), routes))
        assertNull(TugboatNetwork.route(null, get("https://api.example.com/orders/1"), routes))
        assertNull(TugboatNetwork.route(setOf("other.example.com"), get("https://api.example.com/orders/1"), routes))
    }

    @Test
    fun anEscapedPathMatchesThroughTheRequestUrl() {
        val routes = RoutePatterns.of(listOf("/reset/:email"), null)
        assertEquals(
            "/reset/:email",
            TugboatNetwork.route(emptySet(), get("https://api.example.com/reset/a%40b.com"), routes),
        )
    }

    @Test
    fun dotSegmentsAreResolvedByOkHttpAndByTheMatcher() {
        val routes = RoutePatterns.of(listOf("/orders/:id"), "drop")
        assertNull(TugboatNetwork.route(emptySet(), get("https://api.example.com/orders/../admin/1"), routes))
        assertEquals(
            "/orders/:id",
            TugboatNetwork.route(emptySet(), get("https://api.example.com//orders/./1"), routes),
        )
    }
}
