package com.tugboat.android.views

import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import com.facebook.react.views.image.ReactImageView
import com.facebook.react.views.other.ReactOtherView
import com.facebook.react.views.scroll.ReactHorizontalScrollView
import com.facebook.react.views.scroll.ReactScrollView
import com.facebook.react.views.switchview.ReactSwitch
import com.facebook.react.views.text.ReactTextView
import com.facebook.react.views.textinput.ReactEditText
import com.facebook.react.views.view.ReactViewGroup
import com.tugboat.android.adapter.ReactNativeIdentity
import com.tugboat.android.adapter.TugboatAdapters
import com.tugboat.android.views.identity.AnchorResolver
import com.tugboat.android.views.identity.CanonicalPathBuilder
import com.tugboat.android.views.identity.FallbackNames
import com.tugboat.android.views.identity.ResourceNames
import com.tugboat.android.views.inventory.SceneInventoryBuilder
import org.junit.After
import com.tugboat.android.tugboatSensitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.json.JSONObject
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.io.File

/** React Native tokens and paths (`docs/design/capture-and-fingerprint.md`, "React Native canonicalization"). */
@RunWith(RobolectricTestRunner::class)
class ReactNativeIdentityTest {
    /** The `testID` of a view, as the React Native module reads it, here from `View.tag`. */
    private var testIdInPath = true
    /** `<Tugboat.Sensitive>` wrappers: the React Native module never names a mask (`pathName`). */
    private val masks = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<View, Boolean>())
    private val names = FallbackNames(ResourceNames { null }) {
        { view: View ->
            if (testIdInPath && view !in masks) ReactNativeIdentity.usableTestId(view.tag as? String) else null
        }
    }
    private val reactViews = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<View, Boolean>())

    /** The React Native module decides by the Fabric mount registry; here a registry of views made by [tagged]. */
    private val reactMapper = ReactNativeIdentity.mapper { it in reactViews }
    private val paths = CanonicalPathBuilder(names).apply { mapper = { reactMapper } }

    @After
    fun clearMapper() {
        TugboatAdapters.setViewTokenMapper(null)
        TugboatAdapters.setViewNameProvider(null)
    }

    /** The app installs the same provider for the kept rule and the alias. */
    private fun installProvider() = TugboatAdapters.setViewNameProvider { view ->
        if (testIdInPath) ReactNativeIdentity.usableTestId(view.tag as? String) else null
    }

    private class MyGroup(context: android.content.Context) : ReactViewGroup(context)

    /** What React Native does to every view it creates: `view.id = reactTag`. */
    private var nextReactTag = 3
    private fun <T : View> tagged(view: T): T = view.apply { id = nextReactTag; nextReactTag += 2; reactViews += this }

    private fun <T : View> T.testId(id: String): T = apply { tag = id }

    private fun group(vararg children: View): ViewGroup =
        tagged(ReactViewGroup(context)).apply { children.forEach { addView(it, FrameLayout.LayoutParams(100, 100)) } }

    private fun pressable(vararg children: View): ViewGroup =
        (group(*children) as ReactViewGroup).apply { isClickable = true }

    private fun pathOf(root: View, target: View): String {
        layOut(root)
        return paths.build(root, target)!!.value
    }

    // Tokens

    @Test
    fun reactNativeClassesMapToPortableRoleTokens() {
        assertEquals("View", ReactNativeIdentity.roleToken(tagged(ReactViewGroup(context))))
        assertEquals("Pressable", ReactNativeIdentity.roleToken(tagged(ReactViewGroup(context)).apply { isClickable = true }))
        assertEquals("Pressable", ReactNativeIdentity.roleToken(tagged(ReactViewGroup(context)).apply { isLongClickable = true }))
        assertEquals("Text", ReactNativeIdentity.roleToken(tagged(ReactTextView(context))))
        assertEquals("Image", ReactNativeIdentity.roleToken(tagged(ReactImageView(context))))
        assertEquals("TextInput", ReactNativeIdentity.roleToken(tagged(ReactEditText(context))))
        assertEquals("Switch", ReactNativeIdentity.roleToken(tagged(ReactSwitch(context))))
        // Vertical and horizontal scrollers are one token, so a carousel matches iOS.
        assertEquals("Scrollable", ReactNativeIdentity.roleToken(tagged(ReactScrollView(context))))
        assertEquals("Scrollable", ReactNativeIdentity.roleToken(tagged(ReactHorizontalScrollView(context))))
        // A subclass takes its React Native ancestor's token; an unlisted React Native class is Node.
        assertEquals("View", ReactNativeIdentity.roleToken(tagged(MyGroup(context))))
        assertEquals("Node", ReactNativeIdentity.roleToken(tagged(ReactOtherView(context))))
        assertEquals("Pressable", ReactNativeIdentity.roleToken(tagged(ReactOtherView(context)).apply { isClickable = true }))
    }

    @Test
    fun theMapperNamesOnlyViewsTheHostSaysAreReactNative() {
        val svg = tagged(object : FrameLayout(context) {})
        assertEquals("Node", reactMapper(svg))
        assertEquals("Pressable", reactMapper(tagged(object : FrameLayout(context) {}).apply { isClickable = true }))
        // A React Native class the registry does not hold (a native copy, a view added by native code) is not one.
        assertNull(reactMapper(ReactViewGroup(context).apply { id = 3 }))
        assertNull(reactMapper(object : FrameLayout(context) {}))
        assertNull(reactMapper(Button(context)))
    }

    @Test
    fun nativeViewsWithSmallOddIdsAreNotReactNative() {
        // react-native-screens hands out ids 3, 5, 7 ... to its containers and tab items; View.generateViewId counts from 1.
        val nativeButton = Button(context).apply { id = 3 }
        val nativeText = android.widget.TextView(context).apply { id = 5 }
        val container = FrameLayout(context).apply { id = 7; isClickable = true }
        val real = tagged(ReactViewGroup(context)).apply { isClickable = true }
        val root = FrameLayout(context).apply {
            addView(group(nativeButton, nativeText, container, real), FrameLayout.LayoutParams(100, 100))
        }
        layOut(root)
        assertNull(reactMapper(nativeButton))
        assertNull(reactMapper(nativeText))
        assertNull(reactMapper(container))
        assertEquals("Pressable", reactMapper(real))
        val path = { v: View -> paths.build(root, v)!!.value }
        assertEquals("Button#0", path(nativeButton))
        assertEquals("TextView#0", path(nativeText))
        assertEquals("FrameLayout#0", path(container))
    }

    // Paths

    @Test
    fun aTestIdNamesTheSegmentAndAnUnnamedViewTakesItsOrdinal() {
        val label = tagged(ReactTextView(context))
        val pay = pressable(label).testId("pay")
        val other = pressable().testId("cancel")
        val unnamed = pressable()
        val root = FrameLayout(context).apply { addView(group(pay, other, unnamed), FrameLayout.LayoutParams(100, 100)) }
        assertEquals("Pressable#pay", pathOf(root, pay))
        assertEquals("Pressable#pay/Text#0", pathOf(root, label))
        assertEquals("Pressable#cancel", pathOf(root, other))
        // Ordinals count same-token siblings: named ones do not share the unnamed count.
        assertEquals("Pressable#0", pathOf(root, unnamed))
    }

    @Test
    fun aRepeatedTestIdUnderOneParentGetsAnOrdinal() {
        val first = pressable().testId("row")
        val second = pressable().testId("row")
        val root = FrameLayout(context).apply { addView(group(first, second), FrameLayout.LayoutParams(100, 100)) }
        assertEquals("Pressable#row", pathOf(root, first))
        assertEquals("Pressable#row#1", pathOf(root, second))
    }

    @Test
    fun aPlainViewIsKeptOnlyWithAUsableTestId() {
        val label = tagged(ReactTextView(context))
        val card = group(label).testId("card")
        val root = FrameLayout(context).apply { addView(group(card), FrameLayout.LayoutParams(100, 100)) }
        assertEquals("View#card/Text#0", pathOf(root, label))

        // Without a usable testID the plain view collapses and adds no segment.
        card.tag = null
        assertEquals("Text#0", pathOf(root, label))

        // The switch off counts the testID as absent for the kept rule too: no View segment.
        card.tag = "card"
        testIdInPath = false
        assertEquals("Text#0", pathOf(root, label))
    }

    @Test
    fun textInputSwitchImageAndScrollablesUseTheirTokens() {
        val input = tagged(ReactEditText(context))
        val toggle = tagged(ReactSwitch(context))
        val image = tagged(ReactImageView(context))
        val scroll = tagged(ReactScrollView(context)).apply { addView(group(), FrameLayout.LayoutParams(100, 100)) }
        val carousel = tagged(ReactHorizontalScrollView(context)).apply { addView(group(), FrameLayout.LayoutParams(100, 100)) }
        val root = FrameLayout(context).apply { addView(group(input, toggle, image, scroll, carousel), FrameLayout.LayoutParams(100, 100)) }
        assertEquals("TextInput#0", pathOf(root, input))
        assertEquals("Switch#0", pathOf(root, toggle))
        assertEquals("Image#0", pathOf(root, image))
        assertEquals("Scrollable#0", pathOf(root, scroll))
        assertEquals("Scrollable#1", pathOf(root, carousel))
    }

    @Test
    fun theSwitchOffDropsEveryTestIdFromPaths() {
        val pay = pressable().testId("pay")
        val root = FrameLayout(context).apply { addView(group(pay), FrameLayout.LayoutParams(100, 100)) }
        assertEquals("Pressable#pay", pathOf(root, pay))
        testIdInPath = false
        assertEquals("Pressable#0", pathOf(root, pay))
    }

    @Test
    fun aDataDerivedTestIdIsNotUsedAndTheSegmentFallsBackToItsOrdinal() {
        val row = pressable().testId("item-8841")
        val root = FrameLayout(context).apply { addView(group(row), FrameLayout.LayoutParams(100, 100)) }
        assertEquals("Pressable#0", pathOf(root, row))
    }

    @Test
    fun aViewOutsideReactNativeKeepsItsPlatformTokenInTheSamePath() {
        val native = Button(context)
        val card = group(native).testId("card")
        val root = FrameLayout(context).apply { addView(group(card), FrameLayout.LayoutParams(100, 100)) }
        assertEquals("View#card/Button#0", pathOf(root, native))
    }

    @Test
    fun anUntaggedNativeViewInsideAScrollableAddsNoSegmentButOneInsideAViewKeepsItsToken() {
        val inner = pressable()
        val wrapper = FrameLayout(context).apply { isClickable = true }
        wrapper.addView(inner, FrameLayout.LayoutParams(100, 100))
        val scroll = tagged(ReactScrollView(context)).apply { addView(wrapper, FrameLayout.LayoutParams(100, 100)) }
        val root = FrameLayout(context).apply { addView(group(scroll), FrameLayout.LayoutParams(100, 100)) }
        // The clickable native wrapper is part of the scroll view: transparent.
        assertEquals("Scrollable#0/Pressable#0", pathOf(root, inner))

        // The same wrapper under a plain React Native view is a view of its own (a header toolbar, say).
        val inner2 = pressable()
        val wrapper2 = FrameLayout(context).apply { isClickable = true }
        wrapper2.addView(inner2, FrameLayout.LayoutParams(100, 100))
        val root2 = FrameLayout(context).apply { addView(group(wrapper2), FrameLayout.LayoutParams(100, 100)) }
        assertEquals("FrameLayout#0/Pressable#0", pathOf(root2, inner2))
    }

    @Test
    fun aTargetInAnotherWindowStartsWithTheModalSegment() {
        val activity = org.robolectric.Robolectric.buildActivity(android.app.Activity::class.java).setup().get()
        val button = pressable()
        val dialogContent = FrameLayout(activity).apply { addView(group(button), FrameLayout.LayoutParams(100, 100)) }
        // Not under the activity's decor view: another window's root.
        assertEquals("Window#modal/Pressable#0", pathOf(dialogContent, button))
    }

    @Test
    fun aNodeOrPlainViewWithoutATestIdIsNeitherASegmentNorATapTarget() {
        // A tagged WebView / SurfaceView / VideoView is a maskable leaf of class Node.
        val web = tagged(object : android.webkit.WebView(context) {})
        val surface = tagged(object : android.view.SurfaceView(context) {})
        val video = tagged(object : android.widget.VideoView(context) {})
        val tagged = tagged(object : android.webkit.WebView(context) {}).testId("player")
        val label = tagged(ReactTextView(context))
        val root = FrameLayout(context).apply {
            addView(group(web, surface, video, tagged, label), FrameLayout.LayoutParams(100, 100))
        }
        layOut(root)
        assertEquals("Node", reactMapper(web))
        assertEquals("Text#0", pathOf(root, label))
        // No segment without a testID; a usable one keeps it.
        assertEquals("", paths.build(root, web)!!.value)
        assertEquals("Node#player", paths.build(root, tagged)!!.value)
        // Not a fallback tap target either: a tap on it finds nothing actionable (alone in its window).
        TugboatAdapters.setViewTokenMapper(reactMapper)
        fun tapOn(v: View): String? {
            val alone = FrameLayout(context).apply { addView(group(v), FrameLayout.LayoutParams(100, 100)) }
            layOut(alone)
            return AnchorResolver(names, FixedRoutes(alone, "Tabs/Home")).tapEvidence(alone, 5f, 5f).anchor?.canonicalPath
        }
        assertNull(tapOn(tagged(object : android.view.SurfaceView(context) {})))
        assertNull(tapOn(tagged(object : android.widget.VideoView(context) {})))
        assertEquals("Node#player", tapOn(tagged(object : android.view.SurfaceView(context) {}).testId("player")))
    }

    @Test
    fun aTapWithNoTestIdGetsNoAliasFromResourceIdNames() {
        // The real names, as the app has them: the route root is android.R.id.content, whose entry name is "content".
        val activity = org.robolectric.Robolectric.buildActivity(android.app.Activity::class.java).setup().get()
        val real = FallbackNames(com.tugboat.android.views.identity.AndroidResourceNames(activity.resources)) {
            { view: View -> ReactNativeIdentity.usableTestId(view.tag as? String) }
        }
        val button = pressable()
        val content = activity.findViewById<FrameLayout>(android.R.id.content)
        content.addView(group(button), FrameLayout.LayoutParams(100, 100))
        layOut(content.rootView)
        assertEquals("content", real.entryName(content)) // the name the old alias walk picked up
        TugboatAdapters.setViewTokenMapper(reactMapper)
        installProvider()
        val anchors = AnchorResolver(real, FixedRoutes(content, "Tabs/Home"))
        val anchor = anchors.anchorFor(button, content)!!
        assertEquals("Pressable#0", anchor.canonicalPath)
        assertNull(anchor.tag)
        assertNull(anchor.tagFingerprint)
        // A usable testID above the target is still the alias.
        (button.parent as View).tag = "checkout"
        assertEquals("checkout", anchors.anchorFor(button, content)!!.tag)
    }

    @Test
    fun withoutAMapperEveryViewKeepsItsPlatformTokenAsBefore() {
        val label = tagged(ReactTextView(context))
        val root = FrameLayout(context).apply { addView(group(label), FrameLayout.LayoutParams(100, 100)) }
        layOut(root)
        assertEquals("TextView#0", CanonicalPathBuilder(names).build(root, label)!!.value)
    }

    @Test
    fun aThrowingMapperCountsAsNoMapper() {
        val label = tagged(ReactTextView(context))
        val root = FrameLayout(context).apply { addView(group(label), FrameLayout.LayoutParams(100, 100)) }
        layOut(root)
        assertEquals("TextView#0", CanonicalPathBuilder(names).apply { mapper = { { error("boom") } } }.build(root, label)!!.value)
    }

    @Test
    fun anAnchorCarriesTheReactNativePathAndAMediumConfidenceOnlyForAUsableTestId() {
        val named = pressable().testId("pay")
        val unnamed = pressable()
        val root = FrameLayout(context).apply { addView(group(named, unnamed), FrameLayout.LayoutParams(100, 100)) }
        layOut(root)
        TugboatAdapters.setViewTokenMapper(reactMapper)
        installProvider()
        val anchors = AnchorResolver(names, FixedRoutes(root, "Tabs/Home"))
        val pay = anchors.anchorFor(named, root)!!
        assertEquals("Pressable#pay", pay.canonicalPath)
        assertEquals("medium", pay.confidence.wire)
        assertEquals("low", anchors.anchorFor(unnamed, root)!!.confidence.wire)
    }

    @Test
    fun theAliasIsTheNearestUsableTestIdAtOrAboveTheTarget() {
        val label = tagged(ReactTextView(context))
        val badId = pressable(label).testId("item-8841") // not usable: skipped
        val card = group(badId).testId("card")
        val outer = group(card).testId("screen")
        val root = FrameLayout(context).apply { addView(outer, FrameLayout.LayoutParams(100, 100)) }
        layOut(root)
        TugboatAdapters.setViewTokenMapper(reactMapper)
        installProvider()
        val anchors = AnchorResolver(names, FixedRoutes(root, "Tabs/Home"))
        // The text has none; the pressable's is not usable; the card's is the nearest.
        assertEquals("card", anchors.anchorFor(label, root)!!.tag)
        assertEquals("card", anchors.anchorFor(badId, root)!!.tag)
        // Its own usable testID wins over an ancestor's.
        assertEquals("card", anchors.anchorFor(card, root)!!.tag)
        card.tag = null
        assertEquals("screen", anchors.anchorFor(label, root)!!.tag)
        outer.tag = null
        assertNull(anchors.anchorFor(label, root)!!.tag)
        assertNull(anchors.anchorFor(label, root)!!.tagFingerprint)
        // With the switch off no testID gives an alias.
        card.tag = "card"
        testIdInPath = false
        assertNull(anchors.anchorFor(label, root)!!.tag)
    }

    private class FastImage(context: android.content.Context) : android.widget.ImageView(context)

    @Test
    fun theInventoryUsesTheReactNativeKeptRule() {
        val pay = pressable().testId("pay")
        val image = tagged(FastImage(context)) // untagged, unlisted class, an ImageView: no segment
        val native = android.widget.ImageView(context) // untagged native view inside a Scrollable: transparent
        val text = tagged(ReactScrollView(context)).apply { addView(native, FrameLayout.LayoutParams(10, 10)) }
        val root = FrameLayout(context).apply { addView(group(pay, image, text), FrameLayout.LayoutParams(100, 100)) }
        layOut(root)
        TugboatAdapters.setViewTokenMapper(reactMapper)
        installProvider()
        val routes = FixedRoutes(root, "Tabs/Home")
        val anchors = AnchorResolver(names, routes)
        assertTrue(anchors.isKept(pay))
        assertTrue(!anchors.isKept(image))
        assertTrue(!anchors.isKept(native))
        val inventory = SceneInventoryBuilder(names, routes, anchors).build(root, "Tabs/Home")!!.toJson()
        val array = inventory.getJSONArray("elements")
        val fingerprints = (0 until array.length()).map { array.getJSONObject(it).getString("fingerprint") }
        assertEquals(listOf(anchors.anchorFor(pay, root)!!.fingerprint), fingerprints)
    }

    // Masks are transparent to the path

    /** One fixture node as the views React Native would create; [wrap] puts `sensitive` nodes in a mask. */
    private fun build(node: JSONObject, wrap: Boolean, targets: MutableList<View>): View {
        val view: View = when (node.getString("role")) {
            "Text" -> tagged(ReactTextView(context))
            "Image" -> tagged(ReactImageView(context))
            "TextInput" -> tagged(ReactEditText(context))
            "Scrollable" -> tagged(ReactScrollView(context))
            "Pressable" -> pressable()
            else -> group()
        }
        if (node.has("testID")) view.tag = node.getString("testID")
        val children = node.optJSONArray("children")
        for (i in 0 until (children?.length() ?: 0)) {
            (view as ViewGroup).addView(build(children!!.getJSONObject(i), wrap, targets), FrameLayout.LayoutParams(100, 100))
        }
        if (node.optBoolean("target")) targets += view
        if (!wrap || !node.optBoolean("sensitive")) return view
        val mask = group().tugboatSensitive()
        masks += mask
        if (node.has("sensitiveTestID")) mask.tag = node.getString("sensitiveTestID")
        (mask as ViewGroup).addView(view, FrameLayout.LayoutParams(100, 100))
        return mask
    }

    @Test
    fun aSensitiveWrapperIsNeitherASegmentNorAnExcludedSubtreeAndNeverChangesTheFingerprint() {
        // The fixture is shared with the Swift host: conformance/fingerprint/react_native_mask/transparent.json.
        val fixture = JSONObject(File(System.getProperty("tugboat.reactNativeMaskFixture")!!).readText())
        val cases = fixture.getJSONArray("cases")
        assertTrue(cases.length() >= 4)
        TugboatAdapters.setViewTokenMapper(reactMapper)
        installProvider()
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val name = case.getString("name")
            val resolved = listOf(false, true).map { wrap ->
                val targets = ArrayList<View>()
                val root = FrameLayout(context).apply {
                    addView(build(case.getJSONObject("tree"), wrap, targets), FrameLayout.LayoutParams(100, 100))
                }
                layOut(root)
                assertEquals("$name: one target", 1, targets.size)
                val anchor = AnchorResolver(names, FixedRoutes(root, "Tabs/Home")).anchorFor(targets[0], root)
                assertEquals("$name (wrapped=$wrap)", case.getString("canonicalPath"), paths.build(root, targets[0])!!.value)
                anchor?.fingerprint
            }
            assertEquals("$name: the wrapper changed the fingerprint", resolved[0], resolved[1])
        }
        assertFalse("a wrapper is a mask, never a name", masks.any { names.entryName(it) != null })
    }

    // The testID filter

    @Test
    fun theTestIdFilterKeepsStableNamesAndRejectsDataDerivedOnes() {
        // The fixture is shared with the Swift host: conformance/fingerprint/react_native_testid/usable.json.
        val fixture = JSONObject(File(System.getProperty("tugboat.reactNativeTestIdFixture")!!).readText())
        val usable = fixture.getJSONArray("usable")
        assertTrue(usable.length() >= 8)
        for (i in 0 until usable.length()) {
            val id = usable.getString(i)
            assertEquals(id, ReactNativeIdentity.usableTestId(id))
        }
        val rejected = fixture.getJSONArray("notUsable")
        assertTrue(rejected.length() >= 10)
        for (i in 0 until rejected.length()) {
            val entry = rejected.getJSONObject(i)
            assertNull(entry.getString("rule"), ReactNativeIdentity.usableTestId(entry.getString("value")))
        }
        assertNull(ReactNativeIdentity.usableTestId(null))
    }

    // List rows (BLE-729)

    /** A fixture node as the view React Native would build for it; [tap] collects the node marked `tap`. */
    private fun fromFixture(node: JSONObject, tap: MutableList<View>): View {
        val role = node.getString("role")
        val view: View = when (role) {
            "Scrollable" -> tagged(ReactScrollView(context))
            "Text" -> tagged(ReactTextView(context))
            else -> group()
        }
        if (role == "Pressable") view.isClickable = true
        if (node.has("testID")) view.testId(node.getString("testID"))
        if (node.has("item")) TugboatAdapters.setListItemIndex(view, node.getInt("item"))
        if (node.optBoolean("tap")) tap += view
        val children = node.optJSONArray("children")
        if (children != null && view is ViewGroup) {
            for (i in 0 until children.length()) {
                view.addView(fromFixture(children.getJSONObject(i), tap), FrameLayout.LayoutParams(100, 100))
            }
        }
        return view
    }

    @Test
    fun theSharedListRowFixtureGivesTheSamePathsAsTheSwiftHost() {
        val fixture = JSONObject(File(System.getProperty("tugboat.reactNativeListItemFixture")!!).readText())
        val cases = fixture.getJSONArray("cases")
        assertTrue(cases.length() >= 8)
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val taps = ArrayList<View>()
            val tree = case.getJSONObject("tree")
            // The root of the tree is the route root: a plain view, not in the path.
            val root = FrameLayout(context)
            val children = tree.getJSONArray("children")
            for (c in 0 until children.length()) {
                root.addView(fromFixture(children.getJSONObject(c), taps), FrameLayout.LayoutParams(100, 100))
            }
            assertEquals(case.getString("name"), 1, taps.size)
            assertEquals(case.getString("name"), case.getString("path"), pathOf(root, taps[0]))
            TugboatAdapters.setViewTokenMapper(reactMapper)
            installProvider()
            val anchor = AnchorResolver(names, FixedRoutes(root, "Tabs/Home")).anchorFor(taps[0], root)!!
            assertEquals(case.getString("name"), case.getString("confidence"), anchor.confidence.wire)
        }
    }

    @Test
    fun aListRowWrapperIsNoTargetAndATapOnItsEmptyAreaResolvesToTheNearestKeptAncestor() {
        TugboatAdapters.setViewTokenMapper(reactMapper)
        installProvider()
        // `Tugboat.ListItem testID="row"`: a named wrapper holding nothing actionable.
        val wrapper = group().testId("row")
        TugboatAdapters.setListItemIndex(wrapper, 13)
        val scroll = tagged(ReactScrollView(context)).apply { addView(group(wrapper), FrameLayout.LayoutParams(100, 100)) }
        val root = FrameLayout(context).apply { addView(group(scroll), FrameLayout.LayoutParams(100, 100)) }
        layOut(root)
        val anchor = AnchorResolver(names, FixedRoutes(root, "Tabs/Home")).tapEvidence(root, 5f, 5f).anchor
        assertEquals("Scrollable#0", anchor?.canonicalPath)
        assertEquals("low", anchor?.confidence?.wire)
    }

    @Test
    fun aRowWithoutTheHintKeepsOrdinalsAmongAttachedViewsAndAHintedRowDoesNot() {
        fun list(first: Int, hinted: Boolean): Pair<FrameLayout, View> {
            val rows = (first until first + 3).map { index ->
                pressable().testId("like").also { if (hinted) TugboatAdapters.setListItemIndex(it, index) }
            }
            val content = group(*rows.toTypedArray())
            val scroll = tagged(ReactScrollView(context)).apply { addView(content, FrameLayout.LayoutParams(100, 100)) }
            return FrameLayout(context).apply { addView(scroll, FrameLayout.LayoutParams(100, 100)) } to rows[2 - first % 3]
        }
        // Unhinted: the row for data index 2 is the third attached view, then the first after a scroll of two.
        val (beforeRoot, beforeRow) = list(0, hinted = false)
        val (afterRoot, afterRow) = list(2, hinted = false)
        assertEquals("Scrollable#0/Pressable#like#2", pathOf(beforeRoot, beforeRow))
        assertEquals("Scrollable#0/Pressable#like", pathOf(afterRoot, afterRow))
        // Hinted: the same row has the same path in both.
        val (hintedBeforeRoot, hintedBeforeRow) = list(0, hinted = true)
        val (hintedAfterRoot, hintedAfterRow) = list(2, hinted = true)
        assertEquals("Scrollable#0/[item:2]", pathOf(hintedBeforeRoot, hintedBeforeRow))
        assertEquals("Scrollable#0/[item:2]", pathOf(hintedAfterRoot, hintedAfterRow))
    }

    @Test
    fun theHintIsReadBackAndAnIndexBelowZeroOrNullClearsIt() {
        val row = group()
        TugboatAdapters.setListItemIndex(row, 5)
        assertEquals(5, CanonicalPathBuilder.itemIndex(row))
        TugboatAdapters.setListItemIndex(row, -1)
        assertNull(CanonicalPathBuilder.itemIndex(row))
        TugboatAdapters.setListItemIndex(row, 3)
        TugboatAdapters.setListItemIndex(row, null)
        assertNull(CanonicalPathBuilder.itemIndex(row))
    }
}
