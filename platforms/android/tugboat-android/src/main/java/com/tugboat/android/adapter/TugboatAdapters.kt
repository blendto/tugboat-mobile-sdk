package com.tugboat.android.adapter

import android.app.Application
import android.view.View
import com.tugboat.android.MaskLevel
import com.tugboat.android.Tugboat
import com.tugboat.android.views.identity.ViewTags
import com.tugboat.android.views.navigation.NavigationObservation
import com.tugboat.android.evidence.EngineEvidenceEncoder
import com.tugboat.android.evidence.ErrorSettings
import com.tugboat.android.evidence.EvidenceRecorder
import com.tugboat.android.evidence.ExceptionInput
import com.tugboat.android.evidence.ThrowableExceptions
import com.tugboat.android.host.HostClock
import com.tugboat.android.host.HostTime

/** What an HTTP-client adapter needs from the SDK besides the public network-call API. */
@TugboatAdapterApi
object TugboatAdapters {
    @Volatile
    internal var viewNameProvider: ((View) -> String?)? = null

    @Volatile
    internal var viewTokenMapper: ((View) -> String?)? = null

    @Volatile
    internal var viewRouteKeyProvider: ((View) -> String?)? = null

    @Volatile
    internal var maskClassifier: ((View) -> HostMask?)? = null

    @Volatile
    internal var hostNamesScreens: Boolean = false

    @Volatile
    internal var fragmentFilter: ((fragmentClassName: String) -> Boolean)? = null

    /**
     * Starts observing activities now, before [Tugboat.start], so an activity
     * created earlier is known when a session starts later (a React Native
     * app starts the SDK from JavaScript, after the first activity resumed).
     * Call from the main thread before any activity is created, for example
     * from a `ContentProvider`. Calling again, or [Tugboat.start] afterwards,
     * does nothing more. Never throws.
     */
    @JvmStatic
    fun install(application: Application) {
        Tugboat.guarded("install") { NavigationObservation.ensureInstalled(application) }
    }

    /**
     * A name for a view that has no resource-id entry name, used wherever
     * identity reads the view's id name: the path segment (so the view is
     * kept), and the alias when the view also has a unique Android view id
     * (every React Native view does). A React Native app supplies its
     * `testID`. A resource-id name wins. Null clears it. A provider that
     * throws or returns null changes nothing.
     */
    @JvmStatic
    fun setViewNameProvider(provider: ((View) -> String?)?) {
        viewNameProvider = provider
    }

    /**
     * The path token of a view, in place of its platform class name: a
     * portable role token for the views the host knows (React Native's, from
     * [ReactNativeIdentity.mapper]), null for any other view, which keeps its
     * platform token. The segment form is unchanged (`Token#<name>` or
     * `Token#<ordinal>`). Set it before the session starts. A mapper that
     * throws counts as null. Null clears it.
     */
    @JvmStatic
    fun setViewTokenMapper(mapper: ((View) -> String?)?) {
        viewTokenMapper = mapper
    }

    /**
     * The route key a host's screen marker view carries (React Native: the `nativeID`
     * `tugboat-route:<route key>`, read by the React Native module), null for any other view.
     * A tap is rooted at the route the nearest marker above the hit view names, through the
     * `routePathsJson` of [reportNavigation]; a marker whose key is unknown is skipped (the walk goes
     * on to the next marker above), and with none left the tap is rooted at the focused route. The
     * marker is no path segment and no kept view, but it is an ordinal scope: what is inside it does
     * not count toward the ordinals of views outside it. A provider that throws counts as null.
     * Null clears it.
     */
    @JvmStatic
    fun setViewRouteKeyProvider(provider: ((View) -> String?)?) {
        viewRouteKeyProvider = provider
    }

    /**
     * How the mask walk treats a view the host framework knows (React Native's own text,
     * input and image views, a view it cannot classify, its root view), asked once per
     * visible view of every capture, on the main thread, before the Views adapter's own
     * rules. Null leaves the view to those rules ([HostMask]). An answer only adds
     * coverage: a view that is a `TextView` or an `ImageView` stays masked whatever the
     * classifier says, and `tugboatSensitive` is read as before. A classifier that throws
     * counts as null, except that a failure masks the whole frame. Null clears it.
     */
    @JvmStatic
    fun setMaskClassifier(classifier: ((View) -> HostMask?)?) {
        maskClassifier = classifier
    }

    /**
     * Marks [view] as a list row of data index [index] (null or a negative value clears it): its path
     * gets one `[item:<index>]` segment in place of the view's own segment, and the ordinals of
     * everything inside it count from the row. The React Native adapter calls it on the native view of
     * `Tugboat.ListItem`. Call from the main thread. Never throws.
     */
    @JvmStatic
    fun setListItemIndex(view: View, index: Int?) {
        Tugboat.guarded("setListItemIndex") { ViewTags.setListItemIndex(view, index) }
    }

    /**
     * Fragments for which [filter] (given the fragment's class name) returns
     * true are not tracked: no navigation fact and no route key from them,
     * and the fragments they host are not tracked either. Set it before the
     * fragments appear: one already shown still leaves normally.
     * `react-native-screens` hosts every screen in a fragment of its own.
     * A throwing filter counts as no filter. Null clears it.
     */
    @JvmStatic
    fun setFragmentFilter(filter: ((fragmentClassName: String) -> Boolean)?) {
        fragmentFilter = filter
    }

    /**
     * The app names its own screens with [Tugboat.setScreen] (React Native):
     * the resumed activity is not a route, and the first screen named in a
     * session is its initial route (`session_start`), as in Flutter, with a
     * frame of its own. An app that then never names a screen reports no
     * routes. Off by default; an app that does not call this is unchanged.
     * Set it before the session starts.
     */
    @JvmStatic
    fun setHostNamesScreens(enabled: Boolean) {
        hostNamesScreens = enabled
    }

    /**
     * The host reports its own navigation (React Native, from the container state).
     * [factsJson] is a JSON array of engine `navigation` fact inputs
     * (stateful-engine.md 8.1) to send now; they are dropped when no session runs.
     * [seedsJson] is a JSON array of `session_start` facts for every navigator, the
     * visible chain last: kept, and replayed at every session start (an activation,
     * a restart), so the session has its stack whenever it begins. [focusedRoute] is
     * the route every tap anchor is rooted at (`rn:root` until set). Needs
     * [setHostNamesScreens]. Any thread; the work runs on the main thread in call
     * order. Never throws.
     */
    @JvmStatic
    fun reportNavigation(factsJson: String, seedsJson: String, focusedRoute: String?) {
        Tugboat.reportHostNavigation(factsJson, seedsJson, focusedRoute, null)
    }

    /**
     * As [reportNavigation], and [routePathsJson] is a JSON object of route key to route path
     * for the host's screen markers ([setViewRouteKeyProvider]): a tap is rooted at the nearest
     * marker's route, and at [focusedRoute] when no marker encloses the hit view.
     */
    @JvmStatic
    fun reportNavigation(factsJson: String, seedsJson: String, focusedRoute: String?, routePathsJson: String?) {
        Tugboat.reportHostNavigation(factsJson, seedsJson, focusedRoute, routePathsJson)
    }

    /**
     * [Tugboat.restart] for a new JavaScript context, whose `Tugboat.start` config names [maskLevel]: a second
     * [Tugboat.start] is ignored ("already started"), so without this a reload keeps the first level, and a
     * wider one asked for later would mask less than the app now says. The new session, and every later one,
     * masks at [maskLevel]; nothing else of the config changes. While dormant nothing restarts, and the level
     * applies to the next session. Any thread. Never throws.
     */
    @JvmStatic
    fun restartWithMaskLevel(maskLevel: MaskLevel) {
        Tugboat.setMaskLevel(maskLevel)
        Tugboat.restart()
    }

    /** Forgets what [reportNavigation] kept (a new JavaScript context starts over). Any thread. */
    @JvmStatic
    fun clearHostNavigation() {
        Tugboat.clearHostNavigation()
    }

    /**
     * Whether a call begun now would be recorded: a session is running and
     * takes evidence. Adapters check it before running the app's route
     * resolver, as `tugboat_dio` does. Never throws.
     */
    @JvmStatic
    val isAcceptingEvidence: Boolean
        get() = Tugboat.guarded("isAcceptingEvidence") { Tugboat.isAcceptingEvidence } ?: false

    /**
     * One exception of an error a host adapter records from its parts: the
     * runtime's [type] name (`TypeError`), its message ([value], null for
     * none) and its stack in the runtime's own text form ([rawStack], sent as
     * `stacktrace.raw`; null for none). Nothing is bounded here: the SDK cuts
     * the message and the stack as `captureException` does.
     */
    class ExceptionPart(val type: String, val value: String?, val rawStack: String?)

    /**
     * Records an error from its parts, for a runtime whose errors are not
     * [Throwable]s (React Native's JavaScript errors). [exceptions] are the
     * thrown one first, then its causes; only the first 11 are sent (the
     * engine keeps 10 and counts the cut). Each carries [mechanism] (`manual`,
     * `js_global`, `unhandled_rejection`, ...) and [handled]. [fatal]: the
     * error ends the process (`level: fatal`); with
     * [com.tugboat.android.ErrorTracking.autocapture] on it is written to disk
     * synchronously and goes through the durable outbox, as an uncaught
     * exception does, before this returns, so call it before the runtime ends
     * the process. [buildId] null or blank is the config's
     * ([com.tugboat.android.ErrorTracking.buildId]). Messages follow
     * [com.tugboat.android.ErrorTracking.messages]; [properties] are bounded
     * as [Tugboat.captureException]'s. Records nothing while no session runs.
     * Any thread; never throws.
     */
    @JvmStatic
    fun captureException(
        exceptions: List<ExceptionPart>,
        mechanism: String,
        handled: Boolean,
        fatal: Boolean,
        buildId: String?,
        properties: Map<String, Any?>?,
    ) {
        Tugboat.guarded("captureException") {
            val inputs = exceptions.take(ThrowableExceptions.MAX_SENT).map { part ->
                ExceptionInput(part.type, part.value, mechanism, handled, part.rawStack)
            }
            Tugboat.captureExceptionParts(inputs, fatal, buildId, properties)
        }
    }

    /**
     * An uncaught exception [filter] returns true for is passed on to the
     * handler before Tugboat's without being recorded: React Native rethrows
     * a fatal JavaScript error, which its adapter already recorded, as a
     * native exception. A filter that throws counts as false. Null clears it.
     * Any thread.
     */
    @JvmStatic
    fun setUncaughtExceptionFilter(filter: ((Throwable) -> Boolean)?) {
        Tugboat.uncaughtExceptionFilter = filter
    }

    /**
     * Tests only: until the returned handle is closed, evidence goes to
     * [sink] as the engine message type and its input JSON (what the engine
     * would receive) instead of to a session. The evidence clock is
     * `System.nanoTime`. Closing restores the previous evidence path. Not for
     * app code: it replaces the running session's evidence.
     */
    @JvmStatic
    fun tapEvidenceForTesting(sink: (type: String, inputJson: String) -> Unit): AutoCloseable {
        val clock = HostClock { HostTime(System.nanoTime() / 1000, System.currentTimeMillis() * 1000) }
        // Records errors as a session with the default `ErrorTracking()` would.
        val tap = EvidenceRecorder(clock, EngineEvidenceEncoder, hostRunning = { true }, errors = ErrorSettings.DEFAULT) { type, input, _ ->
            sink(type, input)
        }
        val previous = Tugboat.swapEvidence(tap)
        return AutoCloseable {
            tap.close()
            Tugboat.swapEvidence(previous)
        }
    }
}
