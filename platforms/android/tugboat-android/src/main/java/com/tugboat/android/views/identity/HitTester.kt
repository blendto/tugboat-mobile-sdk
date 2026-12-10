package com.tugboat.android.views.identity

import android.view.View
import android.view.ViewGroup

/**
 * Finds the view a touch at a point lands on, the way touch dispatch would
 * try children: highest `z` first, then the last-added child first. A child
 * subtree with no actionable view would not consume the touch, so dispatch
 * moves on to the siblings below it; the deepest view of the first subtree
 * that would is returned. When none would, the deepest view under the point.
 * Excluded views ([ViewRules.isExcluded]) and their subtrees are skipped.
 *
 * Which views take a touch is [takesTouch]: actionable views ([ViewRules.isActionable]) by default, as
 * tap identity resolves them. The scroll trackers also count scrollables, which take drags: a view
 * drawn over a list that takes no touch (React Native's full-screen `DebuggingOverlay` in a debug
 * build, a gradient) is then passed over, as dispatch passes over it, and the hit is in the list.
 */
internal object HitTester {
    /** The view under ([x], [y]) in [root]'s coordinates, or null. */
    fun hit(root: View, x: Float, y: Float, takesTouch: (View) -> Boolean = ViewRules::isActionable): View? {
        if (ViewRules.isExcluded(root) || !ViewGeometry.contains(root, x, y)) return null
        return visit(root, x, y, takesTouch).view
    }

    private class Hit(val view: View, val consumed: Boolean)

    private fun visit(view: View, x: Float, y: Float, takesTouch: (View) -> Boolean): Hit {
        var fallback: View? = null
        if (view is ViewGroup) {
            for (child in childrenTopmostFirst(view)) {
                if (ViewRules.isExcluded(child)) continue
                val local = ViewGeometry.toChild(child, x, y) ?: continue
                if (!ViewGeometry.contains(child, local[0], local[1])) continue
                val hit = visit(child, local[0], local[1], takesTouch)
                if (hit.consumed) return hit
                if (fallback == null) fallback = hit.view
            }
        }
        if (takesTouch(view)) return Hit(fallback ?: view, consumed = true)
        return Hit(fallback ?: view, consumed = false)
    }

    private fun childrenTopmostFirst(group: ViewGroup): List<View> {
        val children = (0 until group.childCount).map(group::getChildAt).asReversed()
        // Stable sort: equal z keeps the last-added-first order.
        return children.sortedByDescending { it.z }
    }
}
