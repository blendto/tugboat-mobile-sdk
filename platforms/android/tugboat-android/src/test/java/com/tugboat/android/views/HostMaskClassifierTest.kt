package com.tugboat.android.views

import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.tugboat.android.adapter.HostMask
import com.tugboat.android.adapter.TugboatAdapters
import com.tugboat.android.toolkit.MaskCoverageReason
import com.tugboat.android.tugboatSensitive
import com.tugboat.android.views.mask.MaskMode
import com.tugboat.android.views.mask.MaskRect
import com.tugboat.android.views.mask.WindowMasks
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * `TugboatAdapters.setMaskClassifier` (React Native's seam into the mask walk): a host answer only adds
 * coverage, a failing classifier masks the whole frame, and with no classifier the walk is unchanged.
 * Every root is 1000 x 1000 px.
 */
@RunWith(RobolectricTestRunner::class)
class HostMaskClassifierTest {
    @After
    fun clear() = TugboatAdapters.setMaskClassifier(null)

    private fun column(vararg children: Pair<View, Int>) =
        LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            children.forEach { (view, height) -> addView(view, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, height)) }
        }

    @Test
    fun noClassifierLeavesThePlatformRulesAlone() {
        val root = column(View(context) to 100, TextView(context) to 100)
        layOut(root, 1000, 1000)
        assertEquals(listOf(MaskRect(0.0, 0.1, 1.0, 0.1)), WindowMasks.compute(root).rects)
    }

    @Test
    fun textAndMediaAnswersMaskAViewThePlatformDoesNot() {
        val text = View(context)
        val media = View(context)
        val plain = View(context)
        val root = column(text to 100, media to 100, plain to 100)
        layOut(root, 1000, 1000)
        TugboatAdapters.setMaskClassifier { if (it === text) HostMask.Text else if (it === media) HostMask.Media else null }
        assertEquals(listOf(MaskRect(0.0, 0.0, 1.0, 0.1), MaskRect(0.0, 0.1, 1.0, 0.1)), WindowMasks.compute(root).rects)
    }

    @Test
    fun anAnswerNeverRemovesAMaskThePlatformAdds() {
        val text = TextView(context)
        val root = column(text to 100)
        layOut(root, 1000, 1000)
        TugboatAdapters.setMaskClassifier { null }
        assertEquals(listOf(MaskRect(0.0, 0.0, 1.0, 0.1)), WindowMasks.compute(root).rects)
    }

    @Test
    fun wholeViewMasksTheViewAndDoesNotWalkBelow() {
        val child = TextView(context)
        val box = FrameLayout(context).apply { addView(child, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 50)) }
        val root = column(box to 400, View(context) to 100)
        layOut(root, 1000, 1000)
        TugboatAdapters.setMaskClassifier { if (it === box) HostMask.WholeView else null }
        val result = WindowMasks.compute(root)
        assertEquals("one rect over the whole view, none for its child: ${result.rects}", listOf(MaskRect(0.0, 0.0, 1.0, 0.4)), result.rects)
        assertFalse(result.failClosed)
        assertEquals(MaskMode.WholeHost, result.coverage.mode)
        assertTrue(MaskCoverageReason.WalkExhausted in result.coverage.reasons)
    }

    @Test
    fun wholeViewOfASensitiveViewIsOneRect() {
        val box = FrameLayout(context).tugboatSensitive()
        val root = column(box to 400)
        layOut(root, 1000, 1000)
        TugboatAdapters.setMaskClassifier { if (it === box) HostMask.WholeView else null }
        assertEquals(listOf(MaskRect(0.0, 0.0, 1.0, 0.4)), WindowMasks.compute(root).rects)
    }

    @Test
    fun wholeFrameMasksTheFrame() {
        val root = column(View(context) to 100)
        layOut(root, 1000, 1000)
        TugboatAdapters.setMaskClassifier { if (it === root) HostMask.WholeFrame else null }
        val result = WindowMasks.compute(root)
        assertTrue(result.failClosed)
        assertEquals(listOf(MaskRect.FULL_FRAME), result.rects)
        assertTrue(MaskCoverageReason.WalkExhausted in result.coverage.reasons)
    }

    @Test
    fun aClassifierThatThrowsMasksTheWholeFrame() {
        val root = column(View(context) to 100)
        layOut(root, 1000, 1000)
        TugboatAdapters.setMaskClassifier { error("boom") }
        val result = WindowMasks.compute(root)
        assertTrue(result.failClosed)
        assertEquals(listOf(MaskRect.FULL_FRAME), result.rects)
    }

    @Test
    fun hiddenViewsAreNotAskedAndAddNothing() {
        val hidden = View(context).apply { visibility = View.INVISIBLE }
        val root = column(hidden to 100)
        layOut(root, 1000, 1000)
        TugboatAdapters.setMaskClassifier { if (it === hidden) HostMask.WholeFrame else null }
        assertTrue(WindowMasks.compute(root).rects.isEmpty())
    }
}
