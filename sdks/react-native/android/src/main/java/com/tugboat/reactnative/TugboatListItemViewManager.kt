package com.tugboat.reactnative

import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.uimanager.ViewGroupManager
import com.facebook.react.uimanager.ViewManagerDelegate
import com.facebook.react.viewmanagers.TugboatListItemViewManagerDelegate
import com.facebook.react.viewmanagers.TugboatListItemViewManagerInterface
import com.facebook.react.views.view.ReactViewGroup
import com.tugboat.android.adapter.TugboatAdapterApi
import com.tugboat.android.adapter.TugboatAdapters

/**
 * `<Tugboat.ListItem index>`: a plain view that carries a list row's data index. The host reads it
 * into the path as `[item:<index>]` (`TugboatAdapters.setListItemIndex`); below 0 is no hint.
 */
@OptIn(TugboatAdapterApi::class)
class TugboatListItemViewManager :
    ViewGroupManager<ReactViewGroup>(),
    TugboatListItemViewManagerInterface<ReactViewGroup> {
    private val delegate = TugboatListItemViewManagerDelegate(this)

    override fun getDelegate(): ViewManagerDelegate<ReactViewGroup> = delegate

    override fun getName(): String = NAME

    override fun createViewInstance(context: ThemedReactContext): ReactViewGroup = ReactViewGroup(context)

    override fun setIndex(view: ReactViewGroup, value: Int) {
        try {
            TugboatAdapters.setListItemIndex(view, value)
        } catch (_: Throwable) {
            // Never throw into the app.
        }
    }

    companion object {
        const val NAME = "TugboatListItemView"
    }
}
