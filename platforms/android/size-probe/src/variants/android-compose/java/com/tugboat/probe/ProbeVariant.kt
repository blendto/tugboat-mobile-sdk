package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView

/** A Compose app with tugboat-android, no Compose adapter. */
object ProbeVariant {
    fun onCreate(app: Application) = TugboatProbe.start(app, "http://127.0.0.1:9")

    fun content(activity: Activity): View = TextView(activity)
}
