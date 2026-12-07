package com.tugboat.android.views

import android.text.InputType
import android.text.method.PasswordTransformationMethod
import android.view.SurfaceView
import android.view.TextureView
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import android.widget.Button
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.VideoView
import com.tugboat.android.AppInfo
import com.tugboat.android.CollectorConfig
import com.tugboat.android.MaskLevel
import com.tugboat.android.TugboatConfig
import com.tugboat.android.adapter.HostMask
import com.tugboat.android.adapter.TugboatAdapterApi
import com.tugboat.android.adapter.TugboatAdapters
import com.tugboat.android.tugboatSensitive
import com.tugboat.android.views.mask.MaskRect
import com.tugboat.android.views.mask.MaskSource
import com.tugboat.android.views.mask.WindowMasks
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * The mask levels (BLE-780): `allTextAndMedia` (default), `allText` and `sensitiveInputsOnly`. A narrower level
 * drops only text and image masks; content the SDK cannot see into, `tugboatSensitive` marks and the host
 * classifier's fail-closed answers stay masked at every level. Every root is 1000 x 1000 px, rows 100 px high.
 */
@OptIn(TugboatAdapterApi::class)
@RunWith(RobolectricTestRunner::class)
class MaskLevelsTest {
    @After
    fun clear() = TugboatAdapters.setMaskClassifier(null)

    private fun editText(inputType: Int) = EditText(context).apply { this.inputType = inputType }

    private val password get() = editText(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
    private val visiblePassword get() = editText(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD)
    private val webPassword get() = editText(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD)
    private val numberPassword get() = editText(InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD)
    private val email get() = editText(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS)
    private val webEmail get() = editText(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS)
    private val phone get() = editText(InputType.TYPE_CLASS_PHONE)
    private val obscured get() = EditText(context).apply { transformationMethod = PasswordTransformationMethod.getInstance() }
    private val plainField get() = editText(InputType.TYPE_CLASS_TEXT)
    private val numberField get() = editText(InputType.TYPE_CLASS_NUMBER)

    private fun sourceOf(view: View, level: MaskLevel) = WindowMasks.sourceOf(view, level)

    @Test
    fun theDefaultLevelIsTheOldBehaviour() {
        val config = TugboatConfig(CollectorConfig("https://c.example", "k"), AppInfo("a", "1", "1", "a.b"))
        assertEquals(MaskLevel.AllTextAndMedia, config.maskLevel)
        assertEquals(MaskSource.Text, WindowMasks.sourceOf(TextView(context)))
        assertEquals(MaskSource.Media, WindowMasks.sourceOf(ImageView(context)))
    }

    @Test
    fun allTextAndMediaMasksEveryTextViewAndImage() {
        val level = MaskLevel.AllTextAndMedia
        for (text in listOf(TextView(context), Button(context), plainField, password, email)) {
            assertEquals(MaskSource.Text, sourceOf(text, level))
        }
        assertEquals(MaskSource.Media, sourceOf(ImageView(context), level))
    }

    @Test
    fun allTextMasksEveryTextViewAndEditableFieldButNoImage() {
        val level = MaskLevel.AllText
        for (text in listOf(TextView(context), Button(context), plainField, numberField, password, email, phone)) {
            assertEquals(MaskSource.Text, sourceOf(text, level))
        }
        assertEquals(null, sourceOf(ImageView(context), level))
    }

    @Test
    fun sensitiveInputsOnlyMasksSecureInputsAndNothingElseOfText() {
        val level = MaskLevel.SensitiveInputsOnly
        for (secure in listOf(password, visiblePassword, webPassword, numberPassword, email, webEmail, phone, obscured)) {
            assertEquals(MaskSource.Text, sourceOf(secure, level))
        }
        for (open in listOf(TextView(context), Button(context), plainField, numberField)) {
            assertEquals(null, sourceOf(open, level))
        }
        assertEquals(null, sourceOf(ImageView(context), level))
    }

    @Test
    fun aLabelIsNeverASecureInput() {
        val label = TextView(context)
        assertFalse(WindowMasks.isSecureInput(label))
        assertFalse(WindowMasks.isSecureInput(View(context)))
        assertEquals(null, sourceOf(label, MaskLevel.SensitiveInputsOnly))
        assertEquals(MaskSource.Text, sourceOf(label, MaskLevel.AllText))
    }

    @Test
    fun opaqueSurfacesAreFailClosedAtEveryLevel() {
        for (level in MaskLevel.values()) {
            for (opaque in listOf(WebView(context), SurfaceView(context), TextureView(context), VideoView(context))) {
                assertEquals("$level ${opaque.javaClass.simpleName}", MaskSource.FailClosed, sourceOf(opaque, level))
            }
        }
    }

    @Test
    fun computeMasksPerLevel() {
        fun rects(level: MaskLevel): List<MaskRect> {
            val root = column(
                TextView(context) to 100, // 0
                password to 100, // 1
                ImageView(context) to 100, // 2
                SurfaceView(context) to 100, // 3
                TextureView(context) to 100, // 4
                View(context) to 100, // 5: plain
                plainField to 100, // 6
                View(context).tugboatSensitive() to 100, // 7
            )
            layOut(root, 1000, 1000)
            val result = WindowMasks.compute(root, level)
            assertFalse(result.failClosed)
            return result.rects
        }
        fun row(i: Int) = MaskRect(0.0, i * 0.1, 1.0, 0.1).round()
        assertEquals(listOf(0, 1, 2, 3, 4, 6, 7).map(::row), rects(MaskLevel.AllTextAndMedia).map { it.round() })
        assertEquals(listOf(0, 1, 3, 4, 6, 7).map(::row), rects(MaskLevel.AllText).map { it.round() })
        assertEquals(listOf(1, 3, 4, 7).map(::row), rects(MaskLevel.SensitiveInputsOnly).map { it.round() })
    }

    @Test
    fun aMarkedViewMasksItsWholeSubtreeAtEveryLevel() {
        for (level in MaskLevel.values()) {
            val inside = TextView(context)
            val group = LinearLayout(context).tugboatSensitive()
            group.addView(inside, ViewGroup.LayoutParams(1000, 100))
            val root = column(group to 200)
            layOut(root, 1000, 1000)
            val rects = WindowMasks.compute(root, level).rects
            assertTrue("$level: the marked group is masked", rects.any { it.round() == MaskRect(0.0, 0.0, 1.0, 0.2) })
        }
    }

    @Test
    fun hostAnswersFollowTheLevelExceptTheFailClosedOnes() {
        val text = View(context)
        val media = View(context)
        val whole = View(context)
        val root = column(text to 100, media to 100, whole to 100)
        layOut(root, 1000, 1000)
        TugboatAdapters.setMaskClassifier {
            when {
                it === text -> HostMask.Text
                it === media -> HostMask.Media
                it === whole -> HostMask.WholeView
                else -> null
            }
        }
        fun row(i: Int) = MaskRect(0.0, i * 0.1, 1.0, 0.1).round()
        fun rects(level: MaskLevel) = WindowMasks.compute(root, level).rects.map { it.round() }
        assertEquals(listOf(row(0), row(1), row(2)), rects(MaskLevel.AllTextAndMedia))
        assertEquals(listOf(row(0), row(2)), rects(MaskLevel.AllText))
        // A host `Text` view that is not a secure input is not masked at sensitiveInputsOnly; WholeView still is.
        assertEquals(listOf(row(2)), rects(MaskLevel.SensitiveInputsOnly))
    }

    @Test
    fun aHostTextFieldIsMaskedAtSensitiveInputsOnlyWhenItIsASecureInput() {
        val secure = password
        val open = plainField
        val root = column(secure to 100, open to 100)
        layOut(root, 1000, 1000)
        TugboatAdapters.setMaskClassifier { HostMask.Text }
        val rects = WindowMasks.compute(root, MaskLevel.SensitiveInputsOnly).rects.map { it.round() }
        assertEquals(listOf(MaskRect(0.0, 0.0, 1.0, 0.1)), rects)
    }

    @Test
    fun aHostWholeFrameAnswerAndAFailingClassifierMaskTheFrameAtEveryLevel() {
        for (level in MaskLevel.values()) {
            val root = column(TextView(context) to 100)
            layOut(root, 1000, 1000)
            TugboatAdapters.setMaskClassifier { HostMask.WholeFrame }
            assertTrue("$level whole frame", WindowMasks.compute(root, level).failClosed)
            TugboatAdapters.setMaskClassifier { throw IllegalStateException("boom") }
            assertTrue("$level failing classifier", WindowMasks.compute(root, level).failClosed)
        }
    }

    @Test
    fun unplaceableWindowsAreFailClosedAtEveryLevel() {
        for (level in MaskLevel.values()) {
            assertTrue("$level no size", WindowMasks.compute(LinearLayout(context), level).failClosed)
        }
    }

    private fun MaskRect.round() = MaskRect(Math.round(x * 1e6) / 1e6, Math.round(y * 1e6) / 1e6, Math.round(width * 1e6) / 1e6, Math.round(height * 1e6) / 1e6)

    private fun column(vararg children: Pair<View, Int>) =
        LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            children.forEach { (view, height) -> addView(view, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, height)) }
        }
}
