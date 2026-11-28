package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView

/** A Compose app (ComposeProbeActivity draws the UI), without Tugboat. */
object ProbeVariant {
    fun onCreate(app: Application) {}

    fun content(activity: Activity): View = TextView(activity)
}
