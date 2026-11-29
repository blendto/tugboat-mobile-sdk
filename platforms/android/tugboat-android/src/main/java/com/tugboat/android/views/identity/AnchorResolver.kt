package com.tugboat.android.views.identity

import android.view.View
import com.tugboat.android.adapter.TugboatAdapters
import com.tugboat.android.views.region.Regions

/**
 * Resolves target anchors against the live View tree (design note 6, 6.1).
 *
 * - **Fingerprint**: hash of `routeKey` + the canonical path.
 * - **Alias**: the `tugboatTag`, else the resource entry name when no other
 *   view under the route root has the same id. It gives `tagFingerprint`
 *   (`routeKey` + `tag`) and leaves the structural fingerprint unchanged.
 * - **Confidence**: the floor of the route's and the path's. The path is
 *   medium when the target has its own id or sits in a list item, and low
 *   otherwise. An alias does not raise it (Flutter 0.12.x: no target anchor is
 *   `high`; `high` is reserved).
 * - **Toolkit regions**: a touch inside a region host (Compose) is resolved
 *   by its region first ([RegionAnchors]); the Views rules apply only when
 *   the region defers.
 */
internal class AnchorResolver(
    private val names: ResourceNames,
    private val routes: RouteResolver,
) {
    private val paths = CanonicalPathBuilder(names).apply {
        mapper = { TugboatAdapters.viewTokenMapper }
        routeKeys = { TugboatAdapters.viewRouteKeyProvider }
    }

    /** Anchors inside toolkit regions, sharing this resolver's routes and paths. */
    val regions = RegionAnchors(names, routes, paths)

    /** Tap evidence for a touch at ([x], [y]) in [window]'s decor coordinates. */
    fun tapEvidence(window: View, x: Float, y: Float): TapEvidence {
        val hit = HitTester.hit(window, x, y) ?: return TapEvidence.failed(TapEvidence.NO_TARGET_AT_POINT)
        regions.tapEvidence(hit, window, x, y)?.let { return it }
        val target = nearest(hit, window) { isTarget(it) }
            // A list row's wrapper (`Tugboat.ListItem`) is a path segment, not a fallback target: a tap on the
            // row's empty area resolves to the nearest kept ancestor, as on iOS.
            ?: nearest(hit, window) { paths.isKept(it) && !paths.isTransparent(it) && ViewTags.listItemIndex(it) == null }
            ?: return TapEvidence.failed(TapEvidence.NO_ACTIONABLE_CANDIDATE)
        val anchor = anchorFor(target, window) ?: return TapEvidence.failed(TapEvidence.RESOLUTION_ERROR)
        return TapEvidence.of(anchor)
    }

    /**
     * The anchor of [view], or null when it is not attached under [window]. A
     * region host anchors as its region. [ids] can be shared across calls
     * (one inventory walk) so each route root's ids are counted once.
     */
    fun anchorFor(view: View, window: View = view.rootView, ids: IdCounts = IdCounts()): TargetAnchor? {
        Regions.hostOf(view)?.let { return regions.anchor(it, target = null, window) }
        val route = routes.routeFor(view) ?: return null
        val path = paths.build(route.root, view) ?: return null
        val tag = alias(route.root, view, ids)
        val fingerprint = IdentityHash.fingerprint(mapOf("routeKey" to route.value, "path" to path.value))
        val role = ViewRoles.role(view)
        return TargetAnchor(
            widgetType = PlatformToken.name(view),
            role = role,
            fingerprint = fingerprint,
            confidence = Confidence.floor(route.confidence, pathConfidence(view, path)),
            tagFingerprint = tag?.let { IdentityHash.fingerprint(mapOf("routeKey" to route.value, "tag" to it)) },
            routeKey = route.value,
            tag = tag,
            canonicalPath = path.value,
            relativePosition = RelativePosition.of(window, ViewGeometry.boundsIn(window, view)),
            enabled = if (role != null) view.isEnabled else null,
            actions = ViewRoles.actions(view),
        )
    }

    /**
     * Whether [view] gets a path segment of its own: the kept rule the tap path uses, so an inventory
     * entry never carries an ancestor's fingerprint. With a token mapper (React Native) a mapped view
     * needs a testID and an untagged view inside a component is not kept; without one it is
     * [ViewRules.isKept].
     */
    fun isKept(view: View): Boolean = paths.isKept(view) && !paths.isTransparent(view)

    private fun pathConfidence(view: View, path: CanonicalPath): Confidence =
        when {
            names.entryName(view) != null || path.inListItem -> Confidence.Medium
            else -> Confidence.Low
        }

    private fun alias(root: View, view: View, ids: IdCounts): String? {
        // A React Native target: the nearest usable testID (or Tugboat tag) at or above it, up to the
        // route root, and nothing else; resource-id names (`content`, `action_bar_root`) never count.
        if (paths.mappedToken(view) != null) {
            var current: View? = view
            while (current != null) {
                (ViewTags.alias(current) ?: if (paths.mappedToken(current) != null) testId(current) else null)?.let { return it }
                if (current === root) break
                current = current.parent as? View
            }
            return null
        }
        ViewTags.alias(view)?.let { return it }
        val name = names.entryName(view) ?: return null
        return name.takeIf { ids.count(root, view.id) == 1 }
    }

    private fun testId(view: View): String? = ViewTokens.mapped(TugboatAdapters.viewNameProvider, view)

    /**
     * The view a tap resolves to first: an actionable view; with a token mapper (React Native) the
     * nearest `Pressable`, `TextInput` or `Switch` (a `Text` or `Image` is not a target while one
     * encloses it), and never an untagged view inside another component.
     */
    private fun isTarget(view: View): Boolean {
        if (!ViewRules.isActionable(view)) return false
        if (paths.isTransparent(view)) return false
        val role = paths.mappedToken(view) ?: return true
        return role == "Pressable" || role == "TextInput" || role == "Switch"
    }

    private inline fun nearest(start: View, stop: View, predicate: (View) -> Boolean): View? {
        var current: View? = start
        while (current != null) {
            if (predicate(current)) return current
            if (current === stop) return null
            current = current.parent as? View
        }
        return null
    }
}
