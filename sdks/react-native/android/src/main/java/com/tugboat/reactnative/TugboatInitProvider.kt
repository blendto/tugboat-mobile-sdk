package com.tugboat.reactnative

import android.app.Application
import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.util.Log
import android.view.View
import com.tugboat.android.adapter.ReactNativeIdentity
import com.tugboat.android.adapter.TugboatAdapterApi
import com.tugboat.android.adapter.TugboatAdapters

/**
 * Runs before any activity exists: the SDK then knows the first activity when
 * JavaScript calls `Tugboat.start` later. Does nothing else, and nothing here
 * throws. If `Tugboat.start` never runs, it only observes activities and fragments
 * (and the OkHttp client factory it installs records nothing).
 */
@OptIn(TugboatAdapterApi::class)
class TugboatInitProvider : ContentProvider() {
    override fun onCreate(): Boolean {
        try {
            val application = context?.applicationContext as? Application ?: return true
            TugboatAdapters.install(application)
            // A usable testID is the view's name: path name, alias, `tag`.
            TugboatAdapters.setViewNameProvider(::testId)
            // React Native views (by the Fabric mount registry) take portable role tokens (View, Text, ...), the same on both OSes.
            TugboatAdapters.setViewTokenMapper(ReactNativeIdentity.mapper(::isReactNativeView))
            // react-native-screens hosts each screen in a fragment, and a development build's dev menu is
            // one (Expo); JavaScript names the screens, and the dev menu is not one.
            TugboatAdapters.setFragmentFilter {
                it.startsWith("com.swmansion.rnscreens.") || it.startsWith("expo.modules.devmenu.")
            }
            // JavaScript names every screen with setScreen; the activity is not a route.
            TugboatAdapters.setHostNamesScreens(true)
            // fetch, XHR and expo/fetch clients are built once and cached: the factory must exist before
            // the first call, and records nothing until Tugboat.start turns network capture on.
            TugboatNetwork.installFactory(application)
        } catch (t: Throwable) {
            Log.w("TugboatRN", "early install failed", t)
        }
        return true
    }

    /** None when `identity.testIdInPath` is off or the `testID` looks built from data. */
    private fun testId(view: View): String? =
        if (!identity.testIdInPath) {
            null
        } else {
            ReactNativeIdentity.usableTestId(view.getTag(com.facebook.react.R.id.react_test_id) as? String)
        }

    override fun query(uri: Uri, projection: Array<String>?, selection: String?, selectionArgs: Array<String>?, sortOrder: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<String>?) = 0
}
