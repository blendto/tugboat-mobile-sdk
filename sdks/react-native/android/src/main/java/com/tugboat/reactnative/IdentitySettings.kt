package com.tugboat.reactnative

/** `identity.*` from `Tugboat.start`, read by the view-name provider the init provider installs. */
internal class IdentitySettings {
    /** `identity.testIdInPath` (default true): off, no `testID` enters a path or gives an alias. */
    @Volatile
    var testIdInPath: Boolean = true
}

/** One per process: the init provider runs before the module and JavaScript exist. */
internal val identity = IdentitySettings()

/**
 * The name of [view] in a path: its usable `testID`. None when `identity.testIdInPath` is off, the `testID`
 * looks built from data, or [view] is a `<Tugboat.Sensitive>`: a mask is transparent to the path, never a
 * segment and never an alias, whatever `testID` it got.
 */
@OptIn(com.tugboat.android.adapter.TugboatAdapterApi::class)
internal fun pathName(
    view: android.view.View,
    settings: IdentitySettings = identity,
    isMask: (android.view.View) -> Boolean = { it is TugboatSensitiveView },
): String? =
    if (!settings.testIdInPath || isMask(view)) {
        null
    } else {
        com.tugboat.android.adapter.ReactNativeIdentity.usableTestId(view.getTag(com.facebook.react.R.id.react_test_id) as? String)
    }

/** The `nativeID` prefix of the view `Tugboat.screenLayout` puts around each screen (`navigation.ts`). */
internal const val ROUTE_MARKER_PREFIX = "tugboat-route:"

/**
 * The route key [view] marks: the part of its `nativeID` after [ROUTE_MARKER_PREFIX], null for any other
 * view. Read only: the marker is no path segment and no name (it has no `testID`).
 */
internal fun routeKeyOf(view: android.view.View): String? =
    (view.getTag(com.facebook.react.R.id.view_tag_native_id) as? String)
        ?.takeIf { it.startsWith(ROUTE_MARKER_PREFIX) && it.length > ROUTE_MARKER_PREFIX.length }
        ?.substring(ROUTE_MARKER_PREFIX.length)
