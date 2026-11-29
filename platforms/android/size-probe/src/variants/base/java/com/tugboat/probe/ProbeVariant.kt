package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView

/** The app with nothing added: the baseline every other variant is diffed against. */
object ProbeVariant {
    fun onCreate(app: Application) {}

    fun content(activity: Activity): View = TextView(activity).apply { text = "probe" }
}
