package com.tugboat.probe

import android.app.Activity
import android.app.Application
import android.view.View
import android.widget.TextView
import com.tugboat.capture.CaptureRuntime

/** The pixel runtime (capture-runtime AAR) alone, as the Flutter plugin uses it. */
object ProbeVariant {
    fun onCreate(app: Application) {}

    fun content(activity: Activity): View {
        val runtime = CaptureRuntime()
        val caps = runtime.capabilities()
        runtime.dispose()
        return TextView(activity).apply { text = "probe ${caps.nativeCaptureSupported}" }
    }
}
