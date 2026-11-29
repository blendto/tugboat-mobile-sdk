package com.tugboat.android.views.identity

import android.view.View
import android.view.ViewGroup
import android.widget.AbsListView
import com.tugboat.android.views.OptionalAndroidx
import com.tugboat.android.views.region.Regions

/** A target's structural path within its route root. */
internal class CanonicalPath(val segments: List<String>, val inListItem: Boolean) {
    val value: String
        get() = segments.joinToString(separator = "/")
}

/**
 * Builds canonical paths (design note 6.1).
 *
 * - A segment is the platform token ([PlatformToken]; a toolkit region host
 *   takes its region's host token; a view the host's token mapper names, a
 *   React Native view, takes the mapper's portable role token) plus `#<ordinal>`, or
 *   `#<entry name>` when the view has a resource id or name (`%`, `#` and `/` in it are percent-escaped). A repeated named token
 *   gets a further `#<ordinal>` (`Button#save#1`).
 * - Only kept views ([ViewRules.isKept]) get segments; the rest collapse.
 * - Ordinals count same-token siblings after filtering: the kept views (and
 *   list items) whose nearest kept ancestor is the same, in child order.
 * - A list child (`RecyclerView` adapter position, `AbsListView` first
 *   visible position + child index) adds `[item:<index>]` and scopes the
 *   ordinals of everything inside it. So does a view with a list row hint
 *   ([ViewTags.listItemIndex], a React Native row), which replaces its own segment.
 * - A host's screen marker ([isMarker], React Native's `tugboat-route:` view) is no segment and no
 *   kept view, but it is an ordinal scope like a list item without the segment: views inside a marker
 *   do not count toward the ordinals of siblings outside it, so a tab bar button keeps its ordinal
 *   whatever the focused screen holds. Without a route key provider nothing is a marker.
 *
 * The route root itself is not part of the path.
 */
internal class CanonicalPathBuilder(private val names: ResourceNames) {
    /** The host's token mapper, read per call so a later `setViewTokenMapper` applies ([ViewTokens]). */
    var mapper: () -> ((View) -> String?)? = { null }

    /** The host's route key provider (a screen marker's key), read per call. */
    var routeKeys: () -> ((View) -> String?)? = { null }

    /** [target]'s path below [root], or null when [target] is not inside it. */
    fun build(root: View, target: View): CanonicalPath? {
        val chain = chainBelow(root, target) ?: return null
        val segments = ArrayList<String>()
        if (inOtherWindow(root)) segments += MODAL_WINDOW
        var scope = root
        var inListItem = false
        for (view in chain) {
            val item = itemIndex(view)
            if (item != null) {
                segments += "[item:$item]"
                inListItem = true
                scope = view
                // A hinted row (React Native) is the `[item:N]` segment itself; a native list's row adds its own.
                if (ViewTags.listItemIndex(view) == null && isKept(view)) segments += segment(token(view), 0)
                continue
            }
            if (isMarker(view)) {
                scope = view
                continue
            }
            if (!isKept(view) || isTransparent(view)) continue
            val token = token(view)
            segments += segment(token, ordinal(scope, view, token))
            scope = view
        }
        return CanonicalPath(segments, inListItem)
    }

    /**
     * [ViewRules.isKept], and with a mapper (React Native) a `View` or `Node` only with a usable
     * name (its `testID`): a tagged `WebView`, `SurfaceView` or `VideoView` without one is no
     * segment. A `Pressable`, `Text`, `Image`, `TextInput`, `Switch` and `Scrollable` keep
     * the usual rule; so does every view the mapper does not know.
     */
    fun isKept(view: View): Boolean {
        if (!ViewRules.isKept(view, names)) return false
        val role = mappedToken(view)
        return (role != "View" && role != "Node") || names.entryName(view) != null
    }

    /** Whether [view] is a host screen marker: an ordinal scope, never a segment. A provider that throws counts as null. */
    fun isMarker(view: View): Boolean {
        val provider = routeKeys() ?: return false
        return try {
            provider(view) != null
        } catch (_: Exception) {
            false
        }
    }

    /** The mapper's role token for [view] (a React Native view), or null. */
    fun mappedToken(view: View): String? = ViewTokens.mapped(mapper(), view)

    /**
     * A view the mapper does not know (not a React Native view) whose nearest mapped
     * ancestor is a `TextInput`, `Switch`, `Image`, `Text` or `Scrollable` is
     * part of that component: no segment, no ordinal, and a hit on it is a hit
     * on the ancestor. Without a mapper nothing is transparent.
     */
    fun isTransparent(view: View): Boolean {
        if (mapper() == null || mappedToken(view) != null) return false
        var parent = view.parent as? View
        while (parent != null) {
            val token = mappedToken(parent)
            if (token != null) return token in TRANSPARENT_UNDER
            parent = parent.parent as? View
        }
        return false
    }

    /**
     * With a mapper (React Native), a target in a window other than the
     * activity's own (a `Modal`, a dialog) starts with [MODAL_WINDOW]; the rest
     * of the path is relative to that window's content.
     */
    private fun inOtherWindow(root: View): Boolean {
        if (mapper() == null) return false
        val main = com.tugboat.android.views.navigation.ViewRouteResolver.activityOf(root.context)?.window?.peekDecorView()
        return main != null && root.rootView !== main
    }

    /** `Button` or `Button#checkout`; a region host takes its region's host token (`Compose`). */
    fun token(view: View): String {
        val name = names.entryName(view)
        val platform = Regions.regionOf(view)?.hostToken ?: ViewTokens.mapped(mapper(), view) ?: PlatformToken.name(view)
        return if (name == null) platform else "$platform#${escape(name)}"
    }

    /**
     * Flutter keeps tag ids out of its paths, so it has no scheme to copy. A
     * name is percent-escaped for the three characters the path syntax uses:
     * `%`, `#` and `/`, so `a/b#c` stays one segment.
     */
    private fun escape(name: String): String =
        if (name.none { it == '%' || it == '#' || it == '/' }) {
            name
        } else {
            name.replace("%", "%25").replace("#", "%23").replace("/", "%2F")
        }

    private fun segment(token: String, ordinal: Int): String =
        when {
            !token.contains('#') -> "$token#$ordinal"
            ordinal == 0 -> token
            else -> "$token#$ordinal"
        }

    /** Ancestors strictly below [root] down to [target], top first. */
    private fun chainBelow(root: View, target: View): List<View>? {
        val chain = ArrayList<View>()
        var current: View = target
        while (current !== root) {
            chain += current
            current = current.parent as? View ?: return null
        }
        return chain.asReversed()
    }

    private fun ordinal(scope: View, view: View, token: String): Int {
        var ordinal = 0
        for (sibling in filteredChildren(scope)) {
            if (sibling === view) return ordinal
            if (itemIndex(sibling) == null && token(sibling) == token) ordinal++
        }
        return ordinal
    }

    /** The kept views and list items whose nearest scope is [scope], in child order; a marker's contents are another scope. */
    private fun filteredChildren(scope: View): List<View> {
        val out = ArrayList<View>()
        collect(scope, out)
        return out
    }

    private fun collect(parent: View, out: MutableList<View>) {
        if (parent !is ViewGroup) return
        for (i in 0 until parent.childCount) {
            val child = parent.getChildAt(i)
            when {
                ViewRules.isExcluded(child) || isMarker(child) -> Unit
                itemIndex(child) != null || (isKept(child) && !isTransparent(child)) -> out += child
                else -> collect(child, out)
            }
        }
    }

    companion object {
        const val MODAL_WINDOW = "Window#modal"
        private val TRANSPARENT_UNDER = setOf("TextInput", "Switch", "Image", "Text", "Scrollable")

        /**
         * [child]'s list item index: the hint a React Native list row's wrapper carries
         * ([ViewTags.listItemIndex]), else its position when its parent is a native list, else null.
         */
        fun itemIndex(child: View): Int? {
            ViewTags.listItemIndex(child)?.let { return it }
            val parent = child.parent as? View ?: return null
            if (parent is AbsListView) return parent.firstVisiblePosition + parent.indexOfChild(child)
            val recycler = OptionalAndroidx.recycler
            if (recycler.isRecyclerView(parent)) return recycler.itemIndex(parent, child) ?: (parent as ViewGroup).indexOfChild(child)
            return null
        }
    }
}
