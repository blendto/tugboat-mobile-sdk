package com.tugboat.probe

import android.app.Activity
import android.os.Bundle

class ProbeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(ProbeVariant.content(this))
    }
}
