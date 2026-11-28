package com.tugboat.reactnative

import java.lang.ref.WeakReference

/**
 * Tells a new JavaScript context from a repeated `start` in the same one. The process outlives a
 * reload; the module instance (one per context) does not, so the instance that last started is the
 * context's identity. Held weakly: a context that is gone must not be kept alive.
 */
internal class JsContextTracker {
    private var starter: WeakReference<Any>? = null

    /** Records [owner] as the starting context. True when another context had started before. */
    @Synchronized
    fun startedFromNewContext(owner: Any): Boolean {
        val previous = starter
        starter = WeakReference(owner)
        return previous != null && previous.get() !== owner
    }

    /** Forgets the starter (`stop`), so the next `start` is a first start. */
    @Synchronized
    fun reset() {
        starter = null
    }
}
