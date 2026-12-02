package com.tugboat.reactnative

import android.content.Context
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ProgressBar
import android.widget.TextView
import com.tugboat.android.adapter.HostMask
import com.tugboat.android.adapter.TugboatAdapterApi
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/**
 * The mask rules React Native adds to the walk (BLE-644): the root view, the ladder, views it cannot
 * classify. React Native's classes need its native libraries, which a JVM test does not have, so the
 * rules are tested through [ReactNativeMasks.ViewTypes] with fake classes; the `is` checks behind it
 * run on a device (`example/tools/maskdrive.py`).
 */
@OptIn(TugboatAdapterApi::class)
@RunWith(RobolectricTestRunner::class)
class ReactNativeMasksTest {
    private val context: Context = RuntimeEnvironment.getApplication()

    private class Root(context: Context) : FrameLayout(context)
    private class Text(context: Context) : View(context)
    private class Image(context: Context) : View(context)
    private class Plain(context: Context) : FrameLayout(context)
    private class Svg(context: Context) : FrameLayout(context)
    private class Camera(context: Context) : View(context)
    private class DevOverlay(context: Context) : View(context)

    private var managed = true

    private val types = object : ReactNativeMasks.ViewTypes {
        override fun isRoot(view: View) = view is Root
        override fun isText(view: View) = view is Text
        override fun isMedia(view: View) = view is Image
        override fun isPlain(view: View) = view is Plain
        override fun isManaged(view: View) = managed
        override fun isDevOverlay(view: View) = view is DevOverlay
    }

    private fun classify(view: View) = ReactNativeMasks.classify(view, types)

    @After
    fun reset() {
        ReactNativeMasks.reset()
        ReactNativeMasks.setVersionVerifiedForTesting(true)
        ReactNativeMasks.resetWarningForTesting()
    }

    @Test
    fun anUnverifiedVersionWarnsOnceNamingTheVersionAndTheEffect() {
        val messages = ArrayList<String>()
        ReactNativeMasks.warn = { messages += it }
        val unverified = mapOf<String, Any?>("major" to 0, "minor" to 89, "patch" to 0)
        ReactNativeMasks.warnIfUnverified(unverified)
        assertTrue("a verified version says nothing", messages.isEmpty())
        ReactNativeMasks.setVersionVerifiedForTesting(false)
        ReactNativeMasks.warnIfUnverified(unverified)
        ReactNativeMasks.warnIfUnverified(unverified)
        assertEquals("one warning per process", 1, messages.size)
        assertTrue(messages[0], messages[0].contains("React Native 0.89 is not verified for Tugboat masks"))
        assertTrue(messages[0], messages[0].contains("the app view is masked whole"))
    }

    @Test
    fun textAndImageClassesAreTextAndMediaByType() {
        assertEquals(HostMask.Text, classify(Text(context)))
        assertEquals(HostMask.Media, classify(Image(context)))
    }

    @Test
    fun aChildlessViewOfAClassItDoesNotKnowIsMediaWhenFabricManagesIt() {
        assertEquals(HostMask.Media, classify(Svg(context)))
        assertEquals(HostMask.Media, classify(Camera(context)))
        managed = false
        assertNull("not a React Native view", classify(Camera(context)))
    }

    @Test
    fun theDevelopmentOverlayIsNotBoxedAsAnUnknownLeaf() {
        // BLE-774: React Native's full-screen DebuggingOverlay (dev builds) was masked as an image: every frame dark.
        assertNull(classify(DevOverlay(context)))
        assertEquals("an unknown leaf next to it still is", HostMask.Media, classify(Camera(context)))
    }

    @Test
    fun plainViewsProgressBarsAndContainersWithChildrenAreNotBoxed() {
        assertNull(classify(View(context)))
        assertNull(classify(Plain(context)))
        assertNull(classify(ProgressBar(context)))
        val container = Svg(context).apply { addView(TextView(context)) }
        assertNull("a container is walked, its children classified", classify(container))
    }

    @Test
    fun theRootViewIsMaskedWholeOnAnUnverifiedVersionOnly() {
        val root = Root(context)
        assertNull(classify(root))
        ReactNativeMasks.setVersionVerifiedForTesting(false)
        assertEquals(HostMask.WholeView, classify(root))
    }

    @Test
    fun verifiedVersionsAreTheTestedMinorsOnly() {
        fun version(major: Int, minor: Int) = mapOf<String, Any?>("major" to major, "minor" to minor, "patch" to 0)
        assertTrue(ReactNativeMasks.isVerified(version(0, 88)))
        assertTrue("BLE-774: the mask lab passes on 0.81 on Android", ReactNativeMasks.isVerified(version(0, 81)))
        assertFalse(ReactNativeMasks.isVerified(version(0, 82)))
        assertFalse(ReactNativeMasks.isVerified(version(0, 87)))
        assertFalse(ReactNativeMasks.isVerified(version(0, 89)))
        assertFalse(ReactNativeMasks.isVerified(version(1, 88)))
        assertFalse(ReactNativeMasks.isVerified(emptyMap()))
    }

    @Test
    fun aMarkWithoutANativeViewMasksTheRootViewThenTheFrame() {
        val root = Root(context)
        val decor = FrameLayout(context).apply { addView(root) }
        ReactNativeMasks.expect("m1")
        assertEquals("the React root view", HostMask.WholeView, classify(root))
        assertNull("the decor view holds the root view: the root view is masked, not the frame", classify(decor))
        val noRoot = FrameLayout(context).apply { addView(View(context)) }
        assertEquals("no root view can be found: the whole frame", HostMask.WholeFrame, classify(noRoot))
    }

    @Test
    fun aCreatedViewSatisfiesTheMarkWhateverTheOrder() {
        val root = Root(context)
        ReactNativeMasks.created("early", View(context))
        ReactNativeMasks.expect("early")
        assertNull("the view was created before JavaScript said so", classify(root))
        ReactNativeMasks.expect("late")
        assertEquals(HostMask.WholeView, classify(root))
        ReactNativeMasks.created("late", View(context))
        assertNull("created after the expectation", classify(root))
    }

    @Test
    fun aReleasedMarkIsNotMissingAndAHiddenOneKeepsItsView() {
        val root = Root(context)
        ReactNativeMasks.expect("m")
        assertEquals(HostMask.WholeView, classify(root))
        ReactNativeMasks.release("m")
        assertNull(classify(root))
        // A frozen screen releases and expects again with its view alive: it is not missing.
        ReactNativeMasks.created("h", View(context))
        ReactNativeMasks.expect("h")
        ReactNativeMasks.release("h")
        ReactNativeMasks.expect("h")
        assertNull(classify(root))
        // The view is dropped for good: nothing is expected of it any more.
        ReactNativeMasks.dropped("h")
        assertNull(classify(root))
    }

    @Test
    fun aNewJavaScriptContextForgetsEveryMark() {
        val root = Root(context)
        ReactNativeMasks.expect("stale")
        ReactNativeMasks.reset()
        assertNull(classify(root))
    }

    // The real class name, against react-android on the classpath: a typo or a React Native rename fails here,
    // not only on a device (where it would fail closed, as dark development frames).
    @Test
    fun theDebuggingOverlayClassNameIsReactNativesRealViewClass() {
        val cls = Class.forName(ReactNativeMasks.DEBUGGING_OVERLAY_CLASS)
        assertTrue(View::class.java.isAssignableFrom(cls))
        assertFalse(ViewGroup::class.java.isAssignableFrom(cls))
    }

    @Test
    fun theRealTypeCheckRecognisesTheRealOverlayAndNothingElse() {
        val cls = Class.forName(ReactNativeMasks.DEBUGGING_OVERLAY_CLASS)
        val overlay = cls.getConstructor(Context::class.java).newInstance(context) as View
        assertTrue(ReactNativeMasks.ReactViewTypes.isDevOverlay(overlay))
        assertFalse(ReactNativeMasks.ReactViewTypes.isDevOverlay(View(context)))
        assertFalse(ReactNativeMasks.ReactViewTypes.isDevOverlay(FrameLayout(context)))
    }
}
