package com.tugboat.reactnative

import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.widget.ProgressBar
import com.facebook.react.ReactRootView
import com.facebook.react.modules.systeminfo.ReactNativeVersion
import com.facebook.react.uimanager.ReactCompoundView
import com.facebook.react.views.image.ReactImageView
import com.facebook.react.views.textinput.ReactEditText
import com.facebook.react.views.view.ReactViewGroup
import com.tugboat.android.adapter.HostMask
import com.tugboat.android.adapter.TugboatAdapterApi
import java.lang.ref.WeakReference
import java.util.concurrent.atomic.AtomicBoolean

/**
 * What the mask walk is told about React Native (`TugboatAdapters.setMaskClassifier`), and the
 * marks `<Tugboat.Sensitive>` expects. Native reads every rectangle at draw time; JavaScript only
 * says that a mark exists (`expect`, `release`), never where it is.
 *
 * The ladder when a mark cannot be placed: the view, then the React root view, then the whole frame.
 * A mark is missing when JavaScript expects an id and no native instance was ever created for it
 * ([created]). A view created and since detached draws nothing and is not missing.
 */
@OptIn(TugboatAdapterApi::class)
internal object ReactNativeMasks {
    /** The React Native minors the mask lab passes on, on Android. Any other version masks the React root view whole. */
    private val verifiedMinors = setOf(81, 88)

    private val lock = Any()
    private val expected = HashSet<String>()
    private val created = HashMap<String, WeakReference<View>>()

    @Volatile
    private var versionVerified = isVerified(ReactNativeVersion.VERSION)

    fun isVerified(version: Map<String, Any?>): Boolean {
        val major = (version["major"] as? Number)?.toInt()
        val minor = (version["minor"] as? Number)?.toInt()
        return major == 0 && minor != null && minor in verifiedMinors
    }

    /** Where the one-per-process warning goes (tests replace it). */
    var warn: (String) -> Unit = { Log.w("TugboatRN", it) }
    private val warned = AtomicBoolean(false)

    /** At `start`: one warning per process when the React Native version is not verified. */
    fun warnIfUnverified(version: Map<String, Any?> = ReactNativeVersion.VERSION) {
        if (versionVerified || !warned.compareAndSet(false, true)) return
        warn("React Native ${version["major"]}.${version["minor"]} is not verified for Tugboat masks; the app view is masked whole")
    }

    /** JavaScript rendered a `<Tugboat.Sensitive>` with [id]. Any thread. */
    fun expect(id: String) {
        synchronized(lock) { expected += id }
    }

    /** JavaScript no longer renders [id]. The native view, if any, is forgotten when it is dropped. */
    fun release(id: String) {
        synchronized(lock) { expected -= id }
    }

    /** A native view now carries [id] (its prop was applied). */
    fun created(id: String, view: View) {
        synchronized(lock) { created[id] = WeakReference(view) }
    }

    /** The native view for [id] was dropped (its React node is gone). */
    fun dropped(id: String) {
        synchronized(lock) {
            created.remove(id)
            expected -= id
        }
    }

    /** A new JavaScript context: nothing from the old one is expected any more. */
    fun reset() {
        synchronized(lock) {
            expected.clear()
            created.clear()
        }
    }

    /** True when JavaScript expects a mark no native view was ever created for. */
    fun missingMark(): Boolean = synchronized(lock) { expected.any { it !in created } }

    /** Tests only. */
    fun resetWarningForTesting() {
        warned.set(false)
        warn = { Log.w("TugboatRN", it) }
    }

    /** Tests only. */
    fun setVersionVerifiedForTesting(verified: Boolean) {
        versionVerified = verified
    }

    /** The classifier for `TugboatAdapters.setMaskClassifier`. Main thread, nothing here throws. */
    val classifier: (View) -> HostMask? = { classify(it, ReactViewTypes) }

    /** The questions the rules ask of a view. Tests answer them without React Native's native libraries. */
    interface ViewTypes {
        fun isRoot(view: View): Boolean
        fun isText(view: View): Boolean
        fun isMedia(view: View): Boolean

        /** A plain React Native view, which draws nothing of its own (a `ReactViewGroup`). */
        fun isPlain(view: View): Boolean

        /** Whether Fabric manages [view] (the mount registry). */
        fun isManaged(view: View): Boolean

        /**
         * React Native's `DebuggingOverlay`: a full-screen, childless view that `AppContainer` renders in every
         * development build (JavaScript from Metro). It only draws the inspector's highlight rectangles.
         */
        fun isDevOverlay(view: View): Boolean
    }

    /** React Native's own classes by type, never by class name (R8 renames those). */
    internal object ReactViewTypes : ViewTypes {
        override fun isRoot(view: View) = view is ReactRootView

        // `ReactCompoundView` is what `ReactTextView` and `PreparedLayoutTextView` (a ViewGroup, and internal)
        // both implement: text that is not necessarily a `TextView`.
        override fun isText(view: View) = view is ReactCompoundView || view is ReactEditText
        override fun isMedia(view: View) = view is ReactImageView
        override fun isPlain(view: View) = view.javaClass == ReactViewGroup::class.java
        override fun isManaged(view: View) = isReactNativeView(view)

        // An internal class of React Native, so it is named, not referenced. A minified (R8) build may rename it,
        // since React Native does not keep it; the match then fails and the view is masked as an unknown leaf. That
        // fails closed (dark frames in a minified build running Metro JavaScript), never unmasked. Nothing renders
        // the overlay in a release build.
        override fun isDevOverlay(view: View) = view.javaClass.name == DEBUGGING_OVERLAY_CLASS
    }

    internal const val DEBUGGING_OVERLAY_CLASS = "com.facebook.react.views.debuggingoverlay.DebuggingOverlay"

    fun classify(view: View, types: ViewTypes): HostMask? {
        if (types.isRoot(view)) {
            return if (!versionVerified || missingMark()) HostMask.WholeView else null
        }
        if (view === view.rootView && missingMark() && findRoot(view, types) == null) return HostMask.WholeFrame
        if (types.isText(view)) return HostMask.Text
        if (types.isMedia(view)) return HostMask.Media
        // Not an unknown leaf: masked as an image it covers the whole screen, and a development build's frames go dark.
        if (types.isDevOverlay(view)) return null
        return if (isUnknownLeaf(view, types) && types.isManaged(view)) HostMask.Media else null
    }

    /**
     * A view with no children that draws something we cannot classify (a map, an SVG, a camera preview):
     * masked at its bounds, like an image. A plain `View`, a plain React Native view, a progress bar and
     * every container with children are not: containers are walked, and their children classified.
     */
    private fun isUnknownLeaf(view: View, types: ViewTypes): Boolean {
        if (view is ViewGroup && view.childCount > 0) return false
        return view.javaClass != View::class.java && !types.isPlain(view) && view !is ProgressBar
    }

    /** The first React root view at or below [view], or null. Only walked when a mark is missing. */
    private fun findRoot(view: View, types: ViewTypes): View? {
        if (types.isRoot(view)) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) findRoot(view.getChildAt(i), types)?.let { return it }
        }
        return null
    }
}
