package com.tugboat.reactnative

import android.content.Context
import android.view.View
import com.facebook.react.R
import com.tugboat.android.adapter.TugboatAdapterApi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/**
 * `<Tugboat.Sensitive>` is transparent to the path: never a segment or an alias, whatever `testID` it has
 * (BLE-644). React Native's view classes need its native libraries, so the mask is a fake class here.
 */
@OptIn(TugboatAdapterApi::class)
@RunWith(RobolectricTestRunner::class)
class SensitiveIdentityTest {
    private val context: Context = RuntimeEnvironment.getApplication()

    private class Mask(context: Context) : View(context)

    private fun named(view: View, id: String) = view.apply { setTag(R.id.react_test_id, id) }

    private val isMask = { view: View -> view is Mask }

    @Test
    fun aMaskIsNeverNamedButAPlainViewWithTheSameTestIdIs() {
        assertEquals("card", pathName(named(View(context), "card"), isMask = isMask))
        assertNull(pathName(named(Mask(context), "card"), isMask = isMask))
    }

    @Test
    fun theSwitchTurnsEveryNameOffIncludingPlainViews() {
        val settings = IdentitySettings().apply { testIdInPath = false }
        assertNull(pathName(named(View(context), "card"), settings, isMask))
    }

    @Test
    fun theSensitiveViewClassIsTheMask() {
        // The default predicate is a type check on the view `<Tugboat.Sensitive>` renders.
        val predicate = TugboatSensitiveView::class.java
        assertEquals(com.facebook.react.views.view.ReactViewGroup::class.java, predicate.superclass)
    }
}
