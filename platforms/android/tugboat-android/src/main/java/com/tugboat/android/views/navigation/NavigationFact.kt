package com.tugboat.android.views.navigation

import com.tugboat.android.host.HostTime
import com.tugboat.android.views.facts.FactTypes
import com.tugboat.android.views.facts.ViewsFact
import org.json.JSONArray
import org.json.JSONObject

/** Engine `navigation.kind` values. */
internal enum class NavigationKind(val wire: String) {
    Push("push"),
    Pop("pop"),
    Replace("replace"),
    Remove("remove"),
}

/**
 * One stack change, as the engine's navigation fact (stateful-engine.md
 * 8.1): `{kind, navigatorId, parentNavigatorId?, hostRouteInstanceId?, route:
 * {instanceId, name?, type, overlayKind, transitionMs}, departing?:
 * {instanceId, name?, type}}`. A nested navigator sends its host route (the
 * hosting fragment or activity), so the engine finds the deepest visible
 * navigator a tap lands in (8.3).
 *
 * As in Flutter's `NavigatorObserver` mapping, [route] is the route visible
 * after the change (for `pop` and `remove`, the one below) and [departing]
 * the one leaving or covered. `transitionMs` is 0 (see [TRANSITION_UNKNOWN_MS]).
 */
internal class NavigationChange(
    val kind: NavigationKind,
    val navigatorId: String,
    val parentNavigatorId: String?,
    val route: RouteEntry,
    val departing: RouteEntry?,
    /** `pop` only: the screens between [route] and [departing], top first; they leave with it. */
    val skipped: List<RouteEntry> = emptyList(),
    /** The route on the parent navigator that hosts this one; sent only with [parentNavigatorId]. */
    val hostRouteInstanceId: String? = null,
) {
    fun toFact(at: HostTime): ViewsFact {
        val input = JSONObject()
            .put("kind", kind.wire)
            .put("navigatorId", navigatorId)
        putNesting(input, parentNavigatorId, hostRouteInstanceId)
        input.put("route", routeWireJson(route))
        departing?.let {
            input.put("departing", JSONObject().put("instanceId", it.instanceId).put("name", it.routeKey).put("type", it.type))
        }
        if (skipped.isNotEmpty()) {
            input.put("skippedInstanceIds", JSONArray().apply { skipped.forEach { put(it.instanceId) } })
        }
        return ViewsFact(FactTypes.NAVIGATION, input, at)
    }

    override fun toString(): String = "${kind.wire} $navigatorId $route <- $departing"
}

/**
 * The `session_start` seed of one navigator's visible stack (stateful-engine.md
 * 8.1): `{kind: session_start, navigatorId, parentNavigatorId?, hostRouteInstanceId?, routes: [route, …]}`,
 * bottom to top, each route with `transitionMs` 0. Sent only from
 * `ViewsAdapter.start`; a transition is a [NavigationChange].
 */
internal data class SessionStartSnapshot(
    val navigatorId: String,
    val parentNavigatorId: String?,
    val routes: List<RouteEntry>,
    /** Ask for a frame of the seeded route when the seed arrives after the first frame (host-named screens). */
    val captureFrame: Boolean = false,
    /** The route on the parent navigator that hosts this one; sent only with [parentNavigatorId]. */
    val hostRouteInstanceId: String? = null,
) {
    fun toFact(at: HostTime): ViewsFact {
        val input = JSONObject()
            .put("kind", "session_start")
            .put("navigatorId", navigatorId)
        putNesting(input, parentNavigatorId, hostRouteInstanceId)
        input.put("routes", JSONArray().apply { routes.forEach { put(routeWireJson(it)) } })
        if (captureFrame) input.put("captureFrame", true)
        return ViewsFact(FactTypes.NAVIGATION, input, at)
    }
}

/** A nested navigator's parent and, with it, its host route. */
private fun putNesting(input: JSONObject, parentNavigatorId: String?, hostRouteInstanceId: String?) {
    parentNavigatorId ?: return
    input.put("parentNavigatorId", parentNavigatorId)
    hostRouteInstanceId?.let { input.put("hostRouteInstanceId", it) }
}

/** Android exposes no transition duration without reading window animation resources. */
private const val TRANSITION_UNKNOWN_MS = 0

private fun routeWireJson(entry: RouteEntry): JSONObject =
    JSONObject()
        .put("instanceId", entry.instanceId)
        .put("name", entry.routeKey)
        .put("type", entry.type)
        .put("overlayKind", entry.overlayKind.wire)
        .put("transitionMs", TRANSITION_UNKNOWN_MS)
