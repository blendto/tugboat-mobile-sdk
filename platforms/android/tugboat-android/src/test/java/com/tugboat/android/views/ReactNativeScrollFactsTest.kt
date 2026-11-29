package com.tugboat.android.views

import android.view.View
import android.widget.FrameLayout
import com.facebook.react.views.scroll.ReactHorizontalScrollView
import com.facebook.react.views.scroll.ReactScrollView
import com.facebook.react.views.view.ReactViewGroup
import com.tugboat.android.adapter.ReactNativeIdentity
import com.tugboat.android.adapter.TugboatAdapters
import com.tugboat.android.host.FakeClock
import com.tugboat.android.views.facts.FactClock
import com.tugboat.android.views.identity.AnchorResolver
import com.tugboat.android.views.identity.FallbackNames
import com.tugboat.android.views.identity.ResourceNames
import com.tugboat.android.views.scroll.OffsetScrollTracker
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * BLE-685: the scroll facts of React Native scroll views (`ScrollView`, `FlatList`, horizontal lists, nested
 * scrollers) carry the React Native path grammar in their `start` anchor, and are the same shape as any other
 * scrollable's: `scrollableId`, `phase`, `offset`, `axis`, `maxScrollExtent` (dp, density 2).
 */
@RunWith(RobolectricTestRunner::class)
@Config(qualifiers = "xhdpi")
class ReactNativeScrollFactsTest {
    private val clock = FakeClock(monoUs = 5_000_000)
    private val recorded = RecordingFacts()
    private val reactViews = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<View, Boolean>())
    private var nextReactTag = 3

    @Before
    fun installReactNativeIdentity() {
        TugboatAdapters.setViewTokenMapper(ReactNativeIdentity.mapper { it in reactViews })
        TugboatAdapters.setViewNameProvider { view -> ReactNativeIdentity.usableTestId(view.tag as? String) }
    }

    @After
    fun clearIdentity() {
        TugboatAdapters.setViewTokenMapper(null)
        TugboatAdapters.setViewNameProvider(null)
    }

    /** What React Native does to every view it creates: `view.id = reactTag`; the testID is `View.tag` here. */
    private fun <T : View> react(view: T, testId: String? = null): T =
        view.apply {
            id = nextReactTag
            nextReactTag += 2
            reactViews += this
            if (testId != null) tag = testId
        }

    private fun content(widthPx: Int, heightPx: Int) = View(context).apply {
        minimumWidth = widthPx
        minimumHeight = heightPx
    }

    private fun tracker(root: View): OffsetScrollTracker {
        layOut(root)
        val names = FallbackNames(ResourceNames { null }) {
            { view: View -> ReactNativeIdentity.usableTestId(view.tag as? String) }
        }
        val resolver = AnchorResolver(names, FixedRoutes(root, "Tabs/Home"))
        val tracker = OffsetScrollTracker(root, FactClock(clock), resolver::anchorFor, recorded::emit, {})
        tracker.onFrame() // discovery: the resting offsets are the baseline
        return tracker
    }

    private fun scrollVertical(scroll: ReactScrollView, tracker: OffsetScrollTracker, to: Int) {
        scroll.scrollTo(0, to)
        tracker.onScrollChanged()
        tracker.onFrame()
        clock.monoUs += 200_000 // idle: the scroll ends
        tracker.onFrame()
    }

    private fun scrollHorizontal(scroll: ReactHorizontalScrollView, tracker: OffsetScrollTracker, to: Int) {
        scroll.scrollTo(to, 0)
        tracker.onScrollChanged()
        tracker.onFrame()
        clock.monoUs += 200_000
        tracker.onFrame()
    }

    private fun phases() = recorded.inputs("scroll").map { it.getString("phase") }

    private fun starts() = recorded.inputs("scroll").filter { it.getString("phase") == "start" }

    @Test
    fun aVerticalReactNativeListIsOneScrollWithTheListPathAsItsAnchor() {
        val list = react(ReactScrollView(context), "feed").apply { addView(content(100, 4_000)) }
        val root = FrameLayout(context).apply { addView(react(ReactViewGroup(context)).apply { addView(list) }) }
        val tracker = tracker(root)

        scrollVertical(list, tracker, 300)

        assertEquals(listOf("start", "update", "end"), phases())
        val start = starts().single()
        assertEquals("vertical", start.getString("axis"))
        assertEquals(0.0, start.getDouble("offset"), 0.0)
        assertEquals((4_000 - 1_280) / 2.0, start.getDouble("maxScrollExtent"), 0.0)
        val anchor = start.getJSONObject("anchor")
        assertEquals("Scrollable#feed", anchor.getString("canonicalPath"))
        assertEquals("scrollable", anchor.getString("role"))
        assertEquals("view", anchor.getString("toolkit"))
        assertEquals(150.0, recorded.inputs("scroll")[1].getDouble("offset"), 0.0)
        assertFalse(recorded.inputs("scroll")[1].has("anchor"))
    }

    @Test
    fun aHorizontalListIsTheSameScrollableTokenAsAVerticalOne() {
        val feed = react(ReactScrollView(context)).apply { addView(content(100, 4_000)) }
        val carousel = react(ReactHorizontalScrollView(context)).apply { addView(content(4_000, 100)) }
        val page = react(ReactViewGroup(context)).apply {
            addView(feed, FrameLayout.LayoutParams(300, 300))
            addView(carousel, FrameLayout.LayoutParams(300, 300))
        }
        val root = FrameLayout(context).apply { addView(page) }
        val tracker = tracker(root)

        scrollHorizontal(carousel, tracker, 200)

        val start = starts().single()
        assertEquals("horizontal", start.getString("axis"))
        // `Scrollable`, not `AndroidHorizontalScrollView`: a carousel matches iOS, and the index counts scrollables of both axes.
        assertEquals("Scrollable#1", start.getJSONObject("anchor").getString("canonicalPath"))
        assertEquals((4_000 - 300) / 2.0, start.getDouble("maxScrollExtent"), 0.0)
        assertEquals(listOf("start", "update", "end"), phases())

        recorded.facts.clear()
        scrollVertical(feed, tracker, 100)
        assertEquals("Scrollable#0", starts().single().getJSONObject("anchor").getString("canonicalPath"))
    }

    @Test
    fun aScrollerInsideAScrollerHasItsOwnFactsAndAPathThatNamesBoth() {
        val inner = react(ReactScrollView(context), "page-0").apply { addView(content(100, 3_000)) }
        val pager = react(ReactHorizontalScrollView(context), "pager").apply {
            // A horizontal scroll view sizes its child to the content, so a spacer gives the pages their width.
            addView(react(ReactViewGroup(context)).apply {
                addView(content(1_500, 500))
                addView(inner, FrameLayout.LayoutParams(500, 500))
            })
        }
        val root = FrameLayout(context).apply { addView(pager) }
        val tracker = tracker(root)

        scrollVertical(inner, tracker, 400)
        scrollHorizontal(pager, tracker, 300)

        val starts = starts()
        assertEquals(recorded.inputs("scroll").toString(), 2, starts.size)
        assertEquals("Scrollable#pager/Scrollable#page-0", starts[0].getJSONObject("anchor").getString("canonicalPath"))
        assertEquals("vertical", starts[0].getString("axis"))
        assertEquals("Scrollable#pager", starts[1].getJSONObject("anchor").getString("canonicalPath"))
        assertEquals("horizontal", starts[1].getString("axis"))
        assertEquals("one scrollable id per scroll view", 2, recorded.inputs("scroll").map { it.getString("scrollableId") }.toSet().size)
        assertEquals(listOf("start", "update", "end", "start", "update", "end"), phases())
    }

    @Test
    fun aListWithAndWithoutRowHintsHasTheSameScrollAnchor() {
        fun anchorOfList(hinted: Boolean): String {
            recorded.facts.clear()
            val rows = (0 until 3).map { index ->
                react(ReactViewGroup(context), "row").also { if (hinted) TugboatAdapters.setListItemIndex(it, index) }
            }
            val cells = react(ReactViewGroup(context)).apply { rows.forEach { addView(it, FrameLayout.LayoutParams(100, 1_500)) } }
            val list = react(ReactScrollView(context), "feed").apply { addView(cells) }
            val root = FrameLayout(context).apply { addView(list) }
            val tracker = tracker(root)
            scrollVertical(list, tracker, 200)
            return starts().single().getJSONObject("anchor").getString("canonicalPath")
        }

        assertEquals("Scrollable#feed", anchorOfList(hinted = false))
        assertEquals("Scrollable#feed", anchorOfList(hinted = true))
    }

    @Test
    fun aScrollWithoutAHostMapperIsStillTheSameFactShape() {
        TugboatAdapters.setViewTokenMapper(null)
        val list = ReactScrollView(context).apply { addView(content(100, 4_000)) }
        val root = FrameLayout(context).apply { addView(list) }
        val tracker = tracker(root)

        scrollVertical(list, tracker, 300)

        assertEquals(listOf("start", "update", "end"), phases())
        assertEquals(setOf("scrollableId", "phase", "offset", "axis", "maxScrollExtent", "anchor"), starts().single().keys().asSequence().toSet())
    }
}
