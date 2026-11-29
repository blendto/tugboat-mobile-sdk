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
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

/**
 * BLE-738: a tap is rooted at the nearest screen marker above the hit view (`Tugboat.screenLayout`:
 * a `nativeID` `tugboat-route:<route key>`), so a tab bar keeps the route that encloses it on every
 * tab. The marker is transparent to the path grammar: no segment, no kept view.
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
    private fun host(content: View) = activity.setContentView(content)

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

    private companion object {
        const val MARKER = "tugboat-route:"
    }
}
