package com.tugboat.reactnative

import android.content.Context
import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.uimanager.ViewGroupManager
import com.facebook.react.uimanager.ViewManagerDelegate
import com.facebook.react.uimanager.annotations.ReactProp
import com.facebook.react.viewmanagers.TugboatSensitiveViewManagerDelegate
import com.facebook.react.viewmanagers.TugboatSensitiveViewManagerInterface
import com.facebook.react.views.view.ReactViewGroup
import com.tugboat.android.tugboatSensitive

/** The native view behind `<Tugboat.Sensitive>`. [markId] is the id JavaScript expects it under. */
class TugboatSensitiveView(context: Context) : ReactViewGroup(context) {
    internal var markId: String? = null
}

/**
 * `<Tugboat.Sensitive>`: a view of its own class, which view flattening never removes, that the Views
 * adapter masks with its whole subtree. JavaScript sends its mark id (`markId`); the mask rectangles are
 * read from this view at draw time.
 */
class TugboatSensitiveViewManager :
    ViewGroupManager<TugboatSensitiveView>(),
    TugboatSensitiveViewManagerInterface<TugboatSensitiveView> {
    private val delegate = TugboatSensitiveViewManagerDelegate(this)

    override fun getDelegate(): ViewManagerDelegate<TugboatSensitiveView> = delegate

    override fun getName(): String = NAME

    override fun createViewInstance(context: ThemedReactContext): TugboatSensitiveView =
        TugboatSensitiveView(context).also { view ->
            try {
                view.tugboatSensitive()
            } catch (_: Throwable) {
                // Never throw into the app.
            }
        }

    @ReactProp(name = "markId")
    override fun setMarkId(view: TugboatSensitiveView, value: String?) {
        try {
            view.markId?.let(ReactNativeMasks::dropped)
            view.markId = value
            if (value != null) ReactNativeMasks.created(value, view)
        } catch (_: Throwable) {
            // Never throw into the app.
        }
    }

    override fun onDropViewInstance(view: TugboatSensitiveView) {
        try {
            view.markId?.let(ReactNativeMasks::dropped)
            view.markId = null
        } catch (_: Throwable) {
            // Never throw into the app.
        }
        super.onDropViewInstance(view)
    }

    companion object {
        const val NAME = "TugboatSensitiveView"
    }
}
