package com.tugboat.android.views

import com.tugboat.android.host.HostTime
import com.tugboat.android.views.navigation.HostNavigation
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** A host report that precedes `start` after a reload, resent once the new session records. */
@RunWith(RobolectricTestRunner::class)
class HostNavigationReloadTest {
    private val seeds = """[{"kind":"session_start","navigatorId":"root","routes":[{"name":"Home"}]}]"""

    @After
    fun reset() {
        HostNavigation.setRecording(null)
        HostNavigation.clear()
    }

    @Test
    fun reportBeforeSessionPostsNothingAndKeepsSeeds() {
        HostNavigation.report(seeds, seeds, "Home")
        assertEquals("Home", HostNavigation.focusedRoute)
        assertEquals(1, HostNavigation.seedFacts(HostTime(0, 0)).size)
    }

    @Test
    fun clearThenResendWithSeedsAsFactsReachesTheNewSession() {
        HostNavigation.report(seeds, seeds, "Home")
        HostNavigation.clear() // a new context starts
        val posted = mutableListOf<JSONObject>()
        HostNavigation.setRecording { posted.add(it) } // the new session records
        HostNavigation.report(seeds, seeds, "Home") // afterStart resends the seeds as facts
        assertEquals(1, posted.size)
        assertEquals("session_start", posted[0].getString("kind"))
        assertEquals("Home", HostNavigation.focusedRoute)
    }
}
