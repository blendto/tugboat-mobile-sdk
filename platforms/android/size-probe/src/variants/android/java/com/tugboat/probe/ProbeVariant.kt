package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView

/** tugboat-android: the Views adapter, the host, the engine library and the pixel runtime. */
object ProbeVariant {
    fun onCreate(app: Application) = TugboatProbe.start(app, "http://127.0.0.1:9")

    fun content(activity: Activity): View = TextView(activity).apply { text = "probe" }
}
