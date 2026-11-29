package com.tugboat.reactnative

import android.content.ContextWrapper
import android.view.View
import com.facebook.react.bridge.ReactContext
import com.facebook.react.uimanager.UIManagerHelper
import com.facebook.react.uimanager.common.UIManagerType

/**
 * Whether React Native manages [view], decided by the Fabric mount registry: the registry holds
 * this exact object under the view's React tag. An id range cannot tell: `react-native-screens`
 * and `View.generateViewId` hand native views small ids too. Must run on the main thread (a tap,
 * a scene walk); any failure (no active instance, a stopped surface, a tag with no view yet)
 * counts as not React Native. Nothing here throws.
 */
internal fun isReactNativeView(view: View): Boolean {
    val tag = view.id
    if (tag <= 0) return false
    return try {
        var context = view.context
        if (context !is ReactContext && context is ContextWrapper) context = context.baseContext
        val reactContext = context as? ReactContext ?: return false
        if (!reactContext.hasActiveReactInstance()) return false
        val uiManager = UIManagerHelper.getUIManager(reactContext, UIManagerType.FABRIC) ?: return false
        uiManager.resolveView(tag) === view
    } catch (_: Exception) {
        false
    }
}
