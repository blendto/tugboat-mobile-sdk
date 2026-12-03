package com.tugboat.reactnative

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Device Farm launch parse (BLE-784) must agree with Flutter's `TugboatLaunchParsers` and merge. */
class DeviceFarmLaunchTest {
    @Test
    fun boolParsingIsOneTrueYesAnyCase() {
        for (on in listOf("1", "true", "TRUE", "Yes", " yes ", true, 1)) assertTrue("$on", DeviceFarmLaunch.parseBool(on))
        for (off in listOf(null, "", "0", "false", "no", "2", "on", "y", false, 2, listOf("1"))) {
            assertFalse("$off", DeviceFarmLaunch.parseBool(off))
        }
    }

    @Test
    fun parsesTheFourExtrasWithFlutterSpellings() {
        val extras = mapOf<String, Any?>(
            "tugboat_emit_scene_inventory" to true,
            "tugboat_accept_action_context" to "YES",
            "tugboat_collector_base_url" to " http://127.0.0.1:8080 ",
            "tugboat_automation_run_id" to " run-1 ",
        )
        val launch = DeviceFarmLaunch.parse { extras[it] }
        assertEquals(DeviceFarmLaunch(true, true, "http://127.0.0.1:8080", "run-1"), launch)
        assertTrue(launch.captureRequested)
    }

    @Test
    fun noExtrasIsOffAndBlankValuesAreNull() {
        assertEquals(DeviceFarmLaunch.OFF, DeviceFarmLaunch.parse { null })
        val blank = DeviceFarmLaunch.parse { " " }
        assertNull(blank.collectorBaseUrl)
        assertNull(blank.automationRunId)
        assertFalse(blank.captureRequested)
    }

    @Test
    fun localCollectorUrlRule() {
        for (ok in listOf(
            "http://127.0.0.1:8080", "http://localhost:3000/", "http://10.0.2.2:9000", "http://LOCALHOST:1",
            " http://localhost ",
            // Checked against Dart's `Uri.tryParse` + `parseLocalCollectorUrl` (Dart 3.13): all accepted.
            "HTTP://localhost", "Http://LocalHost:8080", "http://localhost:", "http://localhost:99999",
            "http://localhost:65536", "http://localhost:0", "http://localhost:08080", "http://@localhost",
        )) assertEquals(ok, ok.trim(), DeviceFarmLaunch.parseLocalCollectorUrl(ok))
        for (bad in listOf(
            null, "", "  ", "https://localhost:8080", "http://example.com", "http://192.168.1.5:8080",
            "http://user:pw@localhost", "http://localhost/api", "http://localhost?x=1", "http://localhost?",
            "http://localhost#f", "http://localhost:8080/v1/", "ftp://localhost", "localhost:8080", "not a url",
            "http://localhost.evil.com", "http://[::1]:8080",
            // Dart rejects these too (null, or a host that is not local).
            "http://localhost:80a", "http://:@localhost", "http://localhost.", "http://local host",
        )) assertNull("$bad", DeviceFarmLaunch.parseLocalCollectorUrl(bad))
    }

    @Test
    fun mergeForcesEnabledAndOrsTheFlagButNeverClearsIt() {
        val emit = DeviceFarmLaunch(true, false, null, "r")
        assertEquals(
            DeviceFarmResolved(true, true, "https://c"),
            emit.mergeInto(enabled = false, emitSceneInventory = false, baseUrl = "https://c", debuggable = true),
        )
        val accept = DeviceFarmLaunch(false, true, null, null)
        assertEquals(DeviceFarmResolved(true, false, "https://c"), accept.mergeInto(false, false, "https://c", true))
        // Nothing requested: the config stands, enabled included.
        assertEquals(
            DeviceFarmResolved(false, false, "https://c"),
            DeviceFarmLaunch.OFF.mergeInto(false, false, "https://c", true),
        )
        assertEquals(
            DeviceFarmResolved(true, true, "https://c"),
            DeviceFarmLaunch.OFF.mergeInto(true, true, "https://c", true),
        )
    }

    @Test
    fun collectorUrlAppliesOnlyWhenDebuggableAndLocal() {
        val launch = DeviceFarmLaunch(true, false, "http://127.0.0.1:8080", null)
        assertEquals("http://127.0.0.1:8080", launch.mergeInto(false, false, "https://c", debuggable = true).baseUrl)
        assertEquals("https://c", launch.mergeInto(false, false, "https://c", debuggable = false).baseUrl)
        val remote = DeviceFarmLaunch(true, false, "http://example.com", null)
        assertEquals("https://c", remote.mergeInto(false, false, "https://c", debuggable = true).baseUrl)
        // The URL applies even when no capture flag is set, as in Flutter.
        val urlOnly = DeviceFarmLaunch(false, false, "http://localhost:1", null)
        assertEquals("http://localhost:1", urlOnly.mergeInto(false, false, "https://c", true).baseUrl)
        assertFalse(urlOnly.mergeInto(false, false, "https://c", true).enabled)
    }
}
