package com.tugboat.android.views.identity

import android.view.View

/**
 * The seam between path building and a host's own view tokens. A mapper
 * ([com.tugboat.android.adapter.TugboatAdapters.setViewTokenMapper]) returns
 * a portable role token for the views it knows (React Native's), and null for
 * every other view, which keeps its [PlatformToken]. A mapper that throws
 * counts as null.
 */
internal object ViewTokens {
    fun mapped(mapper: ((View) -> String?)?, view: View): String? {
        if (mapper == null) return null
        return try {
            mapper(view)?.takeIf { it.isNotEmpty() }
        } catch (_: Exception) {
            null
        }
    }
}
