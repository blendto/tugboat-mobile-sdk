package com.tugboat.probe

import android.app.Application
import com.tugboat.android.AppInfo
import com.tugboat.android.CollectorConfig
import com.tugboat.android.Tugboat
import com.tugboat.android.TugboatConfig

/** The integration every Tugboat variant starts: the same call the sample makes, a live session. */
object TugboatProbe {
    fun start(app: Application, collectorUrl: String) {
        Tugboat.start(
            app,
            TugboatConfig(
                collector = CollectorConfig(collectorUrl, "probe-key"),
                app = AppInfo(
                    name = "size-probe",
                    version = "1.0",
                    buildNumber = "1",
                    appId = "com.tugboat.probe",
                ),
                enabled = true,
            ),
        )
    }
}
