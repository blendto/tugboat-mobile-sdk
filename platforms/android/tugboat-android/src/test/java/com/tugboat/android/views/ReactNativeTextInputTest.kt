package com.tugboat.android.views

import android.view.View
import android.widget.FrameLayout
import com.facebook.react.views.textinput.ReactEditText
import com.facebook.react.views.view.ReactViewGroup
import com.tugboat.android.adapter.ReactNativeIdentity
import com.tugboat.android.adapter.TugboatAdapters
import com.tugboat.android.host.FakeClock
import com.tugboat.android.views.facts.FactClock
import com.tugboat.android.views.identity.AnchorResolver
import com.tugboat.android.views.identity.FallbackNames
import com.tugboat.android.views.identity.ResourceNames
import com.tugboat.android.views.input.FocusFactProducer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * BLE-686: React Native's `TextInput` is a `ReactEditText`, an `EditText`, so the Views adapter
 * records its taps and focus with no JavaScript. Taps carry the `TextInput` role token and the
 * same anchor fields as other controls; focus is `focus {kind}`, and the typed text is in no fact.
 */
@RunWith(RobolectricTestRunner::class)
class ReactNativeTextInputTest {
    private val clock = FakeClock(monoUs = 9_000_000)
    private val recorded = RecordingFacts()
    private val reactViews = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<View, Boolean>())
    private val names = FallbackNames(ResourceNames { null }) {
        { view: View -> ReactNativeIdentity.usableTestId(view.tag as? String) }
    }

    @After
    fun clearMapper() {
        TugboatAdapters.setViewTokenMapper(null)
        TugboatAdapters.setViewNameProvider(null)
    }

    private fun <T : View> react(view: T): T = view.apply { id = 3 + reactViews.size * 2; reactViews += this }

    private fun screen(input: ReactEditText, pressable: View): FrameLayout {
        val group = react(ReactViewGroup(context)).apply {
            addView(input, FrameLayout.LayoutParams(100, 100))
            addView(pressable, FrameLayout.LayoutParams(100, 100))
        }
        return FrameLayout(context).apply { addView(group, FrameLayout.LayoutParams(100, 100)) }.also { layOut(it) }
    }

    @Test
    fun aTapOnATextInputHasTheTextInputRoleAndTheFieldsOfAPressable() {
        val input = react(ReactEditText(context)).apply { tag = "email" }
        val button = react(ReactViewGroup(context)).apply { isClickable = true; tag = "pay" }
        val root = screen(input, button)
        TugboatAdapters.setViewTokenMapper(ReactNativeIdentity.mapper { it in reactViews })
        TugboatAdapters.setViewNameProvider { ReactNativeIdentity.usableTestId(it.tag as? String) }
        val anchors = AnchorResolver(names, FixedRoutes(root, "Tabs/Home"))

        val field = anchors.anchorFor(input, root)!!
        val control = anchors.anchorFor(button, root)!!
        assertEquals("TextInput#email", field.canonicalPath)
        assertEquals("email", field.tag)
        assertEquals("medium", field.confidence.wire)
        assertEquals("Tabs/Home", field.routeKey)
        assertEquals(control.toolkit, field.toolkit)
        assertEquals(control.toJson().keys().asSequence().toSet() - setOf("actions"), field.toJson().keys().asSequence().toSet() - setOf("actions"))
    }

    @Test
    fun focusOnATextInputIsTextInputAndLeavingItIsNone() {
        val input = react(ReactEditText(context))
        val other = react(ReactViewGroup(context))
        val focus = FocusFactProducer(FactClock(clock), recorded::emit).apply { activate() }

        focus.onGlobalFocusChanged(null, input)
        focus.onFrame(input)
        focus.onGlobalFocusChanged(input, other)
        focus.onFrame(other)
        focus.onGlobalFocusChanged(other, null)
        focus.onFrame(null)

        assertEquals(listOf("text_input", "other", "none"), recorded.inputs("focus").map { it.getString("kind") })
        recorded.inputs("focus").forEach { assertEquals(setOf("kind"), it.keys().asSequence().toSet()) }
    }

    @Test
    fun typedTextIsInNoFocusFact() {
        val input = react(ReactEditText(context)).apply { setText("hunter2") }
        val focus = FocusFactProducer(FactClock(clock), recorded::emit).apply { activate() }
        focus.onGlobalFocusChanged(null, input)
        focus.onFrame(input)
        assertFalse(recorded.facts.any { it.toString().contains("hunter2") || it.input.toString().contains("hunter2") })
    }
}
