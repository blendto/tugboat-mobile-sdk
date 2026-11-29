package com.tugboat.android.views

import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import com.facebook.react.views.view.ReactViewGroup
import com.tugboat.android.adapter.ReactNativeIdentity
import com.tugboat.android.adapter.TugboatAdapters
import com.tugboat.android.views.identity.AnchorResolver
import com.tugboat.android.views.identity.FallbackNames
import com.tugboat.android.views.identity.ResourceNames
import com.tugboat.android.views.navigation.HostNavigation
import com.tugboat.android.views.navigation.NavigationObservation
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

/**
 * BLE-738: a tap is rooted at the nearest screen marker above the hit view (`Tugboat.screenLayout`:
 * a `nativeID` `tugboat-route:<route key>`), so a tab bar keeps the route that encloses it on every
 * tab. The marker is no segment and no kept view, but an ordinal scope: what is inside it does not
 * count toward the ordinals of siblings outside it.
 */
@RunWith(RobolectricTestRunner::class)
class ReactNativeRouteMarkerTest {
    private val reactViews = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<View, Boolean>())

    /** `testID`s and markers live in `View.tag` here; the React Native module reads real `nativeID` tags. */
    private val names = FallbackNames(ResourceNames { null }) {
        { view: View -> ReactNativeIdentity.usableTestId((view.tag as? String)?.takeUnless { it.startsWith(MARKER) }) }
    }

    /** Views belong to an activity: a route is only resolved for a view whose context is one. */
    private lateinit var activity: android.app.Activity

    @Before
    fun setUp() {
        activity = Robolectric.buildActivity(android.app.Activity::class.java).setup().get()
        TugboatAdapters.setHostNamesScreens(true)
        TugboatAdapters.install(application)
        TugboatAdapters.setViewTokenMapper(ReactNativeIdentity.mapper { it in reactViews })
        TugboatAdapters.setViewNameProvider { ReactNativeIdentity.usableTestId((it.tag as? String)?.takeUnless { t -> t.startsWith(MARKER) }) }
        TugboatAdapters.setViewRouteKeyProvider { (it.tag as? String)?.takeIf { t -> t.startsWith(MARKER) }?.removePrefix(MARKER) }
    }

    @After
    fun tearDown() {
        TugboatAdapters.setViewTokenMapper(null)
        TugboatAdapters.setViewNameProvider(null)
        TugboatAdapters.setViewRouteKeyProvider(null)
        TugboatAdapters.setHostNamesScreens(false)
        HostNavigation.clear()
        NavigationObservation.resetForTests()
    }

    private val application get() = androidx.test.core.app.ApplicationProvider.getApplicationContext<android.app.Application>()

    private fun rn(view: ReactViewGroup): ReactViewGroup = view.apply { reactViews += this }

    private fun group(testId: String?, vararg children: View, clickable: Boolean = false): ViewGroup =
        rn(ReactViewGroup(activity)).apply {
            tag = testId
            isClickable = clickable
            children.forEach { addView(it, FrameLayout.LayoutParams(100, 100)) }
        }

    /** The activity's content, hosting [content] under the React Native root. */
    private fun host(content: View) {
        activity.setContentView(content)
        // Views with no size are excluded from the path and from ordinals.
        layOut(content)
    }

    private fun report(focused: String, paths: String) =
        TugboatAdapters.reportNavigation("[]", "[]", focused, paths)

    private fun routeOf(view: View) = NavigationObservation.routesAccessor.routeFor(view)!!.value

    // Stack > Tabs (screen marker) > [tab bar button, Home screen (marker) > button]
    private class Tree(val root: View, val tabBarButton: View, val homeButton: View, val feedButton: View)

    private fun tree(withMarkers: Boolean): Tree {
        val tabBarButton = group("tab-feed", clickable = true)
        val homeButton = group("buy", clickable = true)
        val feedButton = group("refresh", clickable = true)
        val home = group(if (withMarkers) MARKER + "home-key" else null, homeButton)
        val feed = group(if (withMarkers) MARKER + "feed-key" else null, feedButton)
        val tabs = group(if (withMarkers) MARKER + "tabs-route" else null, home, feed, tabBarButton)
        return Tree(tabs, tabBarButton, homeButton, feedButton)
    }

    private val routePaths = """{"tabs-route":"Tabs","home-key":"Tabs/Home","feed-key":"Tabs/Feed"}"""

    @Test
    fun aTabBarTapIsRootedAtTheEnclosingRouteOnEveryTab() {
        val tree = tree(withMarkers = true)
        host(tree.root)
        report("Tabs/Home", routePaths)
        val onHome = routeOf(tree.tabBarButton)
        report("Tabs/Feed", routePaths)
        val onFeed = routeOf(tree.tabBarButton)
        assertEquals("Tabs", onHome)
        assertEquals("Tabs", onFeed)
        // A control inside a screen is rooted at that screen, focused or not.
        assertEquals("Tabs/Home", routeOf(tree.homeButton))
        assertEquals("Tabs/Feed", routeOf(tree.feedButton))
    }

    @Test
    fun theFocusedRouteIsTheFallbackWithoutAMarkerOrForAnUnknownKey() {
        val unmarked = tree(withMarkers = false)
        host(unmarked.root)
        report("Tabs/Home", routePaths)
        assertEquals("Tabs/Home", routeOf(unmarked.tabBarButton))

        TugboatAdapters.setViewRouteKeyProvider(null)
        assertEquals("Tabs/Home", routeOf(unmarked.homeButton))

        // A marker whose key the host never reported (a screen that is leaving), then one that is.
        TugboatAdapters.setViewRouteKeyProvider { (it.tag as? String)?.takeIf { t -> t.startsWith(MARKER) }?.removePrefix(MARKER) }
        val stale = group(MARKER + "gone-key", group("x", clickable = true))
        val inner = stale.getChildAt(0)
        host(stale)
        assertEquals("Tabs/Home", routeOf(inner))
    }

    @Test
    fun aProviderThatThrowsCountsAsNoMarker() {
        TugboatAdapters.setViewRouteKeyProvider { error("boom") }
        val tree = tree(withMarkers = true)
        host(tree.root)
        report("Tabs/Home", routePaths)
        assertEquals("Tabs/Home", routeOf(tree.tabBarButton))
    }

    @Test
    fun theMarkerIsNeitherASegmentNorAKeptView() {
        report("Tabs/Home", routePaths)
        val resolver = AnchorResolver(names, NavigationObservation.routesAccessor)
        val marked = tree(withMarkers = true)
        host(marked.root)
        val withMarker = resolver.anchorFor(marked.homeButton)!!
        val unmarked = tree(withMarkers = false)
        host(unmarked.root)
        val without = resolver.anchorFor(unmarked.homeButton)!!
        // The same path below the content root with and without the wrapping markers.
        assertEquals(without.canonicalPath, withMarker.canonicalPath)
        assertEquals("Pressable#buy", withMarker.canonicalPath)
        assertEquals(false, resolver.isKept(marked.root))
        assertEquals(false, resolver.isKept(marked.root.let { (it as ViewGroup).getChildAt(0) }))
    }

    @Test
    fun aTabBarButtonHasOneFingerprintOnEveryTab() {
        val tree = tree(withMarkers = true)
        host(tree.root)
        val resolver = AnchorResolver(names, NavigationObservation.routesAccessor)
        report("Tabs/Home", routePaths)
        val onHome = resolver.anchorFor(tree.tabBarButton)!!
        report("Tabs/Feed", routePaths)
        val onFeed = resolver.anchorFor(tree.tabBarButton)!!
        assertEquals("Tabs", onHome.routeKey)
        assertEquals(onHome.fingerprint, onFeed.fingerprint)
        assertEquals(onHome.routeKey, onFeed.routeKey)
        // The screen's own button follows its screen's route.
        assertNotEquals(onHome.fingerprint, resolver.anchorFor(tree.homeButton)!!.fingerprint)
    }

    @Test
    fun routePathsKeptWithTheReportAreForgottenOnClear() {
        val tree = tree(withMarkers = true)
        host(tree.root)
        report("Tabs/Home", routePaths)
        assertEquals("Tabs", routeOf(tree.tabBarButton))
        TugboatAdapters.clearHostNavigation()
        assertEquals("rn:root", routeOf(tree.tabBarButton))
        // A report without the map (an older adapter) roots everything at the focused route.
        TugboatAdapters.reportNavigation("[]", "[]", "Tabs/Home")
        assertEquals("Tabs/Home", routeOf(tree.tabBarButton))
    }

    // The marker as an ordinal scope

    private fun resolver() = AnchorResolver(names, NavigationObservation.routesAccessor)

    /** Tabs > [Home screen with some unnamed Pressables, tab buttons Home and Feed (unnamed)]. */
    private class TabsTree(val root: View, val homeButton: View, val feedButton: View)

    private fun unnamedTabs(homeUnnamed: Int, withMarkers: Boolean = true): TabsTree {
        val screenButtons = Array<View>(homeUnnamed) { group(null, clickable = true) }
        val screen = group(if (withMarkers) MARKER + "home-key" else null, *screenButtons)
        val homeButton = group(null, clickable = true)
        val feedButton = group(null, clickable = true)
        val tabs = group(if (withMarkers) MARKER + "tabs-route" else null, screen, homeButton, feedButton)
        return TabsTree(tabs, homeButton, feedButton)
    }

    @Test
    fun unnamedTabButtonsKeepOneFingerprintEachOnEveryTabAndNoTwoShareOne() {
        // The reviewer's table: Home holds one unnamed Pressable, Feed none; two unnamed tab buttons.
        val fingerprints = ArrayList<String>()
        for (screenPressables in listOf(1, 0, 3)) {
            val tree = unnamedTabs(screenPressables)
            host(tree.root)
            report(if (screenPressables == 1) "Tabs/Home" else "Tabs/Feed", routePaths)
            val home = resolver().anchorFor(tree.homeButton)!!
            val feed = resolver().anchorFor(tree.feedButton)!!
            assertEquals("Pressable#0", home.canonicalPath)
            assertEquals("Pressable#1", feed.canonicalPath)
            assertEquals("Tabs", home.routeKey)
            fingerprints += home.fingerprint
            fingerprints += feed.fingerprint
        }
        assertEquals(2, fingerprints.distinct().size)
        assertEquals(fingerprints[0], fingerprints[2])
        assertEquals(fingerprints[1], fingerprints[3])
        assertNotEquals(fingerprints[0], fingerprints[1])
    }

    @Test
    fun withoutMarkersTheSamePressablesCountTogether() {
        val tree = unnamedTabs(1, withMarkers = false)
        host(tree.root)
        report("Tabs/Home", routePaths)
        assertEquals("Pressable#1", resolver().anchorFor(tree.homeButton)!!.canonicalPath)
        assertEquals("Pressable#2", resolver().anchorFor(tree.feedButton)!!.canonicalPath)
    }

    @Test
    fun aMarkerWhoseKeyIsUnreportedStillScopesOrdinals() {
        val tree = unnamedTabs(2)
        host(tree.root)
        report("Tabs/Home", """{"tabs-route":"Tabs"}""")
        assertEquals("Pressable#0", resolver().anchorFor(tree.homeButton)!!.canonicalPath)
    }

    @Test
    fun theSharedRouteMarkerFixtureGivesTheSamePathsAsTheSwiftHost() {
        val fixture = org.json.JSONObject(java.io.File(System.getProperty("tugboat.reactNativeRouteMarkerFixture")!!).readText())
        val cases = fixture.getJSONArray("cases")
        assertTrue(cases.length() >= 8)
        report("Tabs/Home", routePaths)
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val taps = ArrayList<View>()
            val root = fromFixture(case.getJSONObject("tree"), taps)
            host(root)
            assertEquals(case.getString("name"), 1, taps.size)
            assertEquals(case.getString("name"), case.getString("path"), resolver().anchorFor(taps[0])!!.canonicalPath)
        }
    }

    private fun fromFixture(node: org.json.JSONObject, taps: MutableList<View>): View {
        val marker = node.optString("marker", "")
        val testId = node.optString("testID", "")
        val children = node.optJSONArray("children")
        val built = Array<View>(children?.length() ?: 0) { fromFixture(children!!.getJSONObject(it), taps) }
        val tag = if (marker.isNotEmpty()) MARKER + marker else testId.ifEmpty { null }
        val view = group(tag, *built, clickable = node.getString("role") == "Pressable")
        if (node.optBoolean("tap")) taps += view
        return view
    }

    @Test
    fun aControlUnderAnOuterMarkerWithNoInnerMarkerIsRootedAtTheOuterRoute() {
        // Partial adoption (`screenLayout` on the Stack only): the tab screens have no marker of their own,
        // so everything inside them is rooted at `Tabs`, not `Tabs/Home`. README: set it on every navigator.
        val home = group(null, group("buy", clickable = true))
        val tabBarButton = group("tab-feed", clickable = true)
        val tabs = group(MARKER + "tabs-route", home, tabBarButton)
        host(tabs)
        report("Tabs/Home", routePaths)
        assertEquals("Tabs", routeOf(home.getChildAt(0)))
        assertEquals("Tabs", routeOf(tabBarButton))
    }

    @Test
    fun aLeavingNestedScreenIsRootedAtTheNextKnownMarkerUp() {
        // An unknown key is skipped and the walk goes on to the next marker above, not to the focused route.
        val inner = group("x", clickable = true)
        val stale = group(MARKER + "gone-key", inner)
        val outer = group(MARKER + "tabs-route", stale)
        host(outer)
        report("Tabs/Feed", routePaths)
        assertEquals("Tabs", routeOf(inner))
    }

    private companion object {
        const val MARKER = "tugboat-route:"
    }
}
