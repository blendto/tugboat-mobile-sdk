package com.tugboat.probe

import android.app.Application

class ProbeApp : Application() {
    override fun onCreate() {
        super.onCreate()
        ProbeVariant.onCreate(this)
    }
}
