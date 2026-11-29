package com.tugboat.android.adapter

/**
 * How a host framework (React Native) asks the mask walk to treat one View
 * ([TugboatAdapters.setMaskClassifier]). A `null` answer leaves the view to the
 * Views adapter's own rules.
 */
@TugboatAdapterApi
enum class HostMask {
    /** The view draws text: masked at its bounds, as a `TextView` is. */
    Text,

    /** The view draws pixels the SDK cannot read: masked at its bounds, as an `ImageView` is. */
    Media,

    /** The view and everything below it, over the view's bounds; nothing below is walked. */
    WholeView,

    /** The whole frame is masked and the walk stops. */
    WholeFrame,
}
