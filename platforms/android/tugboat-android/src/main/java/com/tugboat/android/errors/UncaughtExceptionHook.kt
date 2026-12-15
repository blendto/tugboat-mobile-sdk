package com.tugboat.android.errors

/**
 * Tugboat's link in the `Thread.setDefaultUncaughtExceptionHandler` chain.
 * It lets [onUncaught] record the exception, then hands it to the handler
 * that was the default when it was installed ([previous]), so the app
 * crashes (or not) exactly as it would have. It never replaces that handler
 * and never swallows the exception: whatever [onUncaught] does or throws,
 * [previous] runs.
 *
 * Installed at most once per process ([install]): a second install, even
 * after another SDK wrapped this one, adds no second link.
 */
internal class UncaughtExceptionHook private constructor(
    /** The default handler before Tugboat's; null when there was none. */
    val previous: Thread.UncaughtExceptionHandler?,
) : Thread.UncaughtExceptionHandler {
    override fun uncaughtException(thread: Thread, throwable: Throwable) {
        // A throw while recording on this thread is never recorded again; it cannot reach here anyway.
        if (!recording.get()) {
            recording.set(true)
            try {
                onUncaught?.invoke(throwable)
            } catch (_: Throwable) {
                // Recording never changes what happens to the exception.
            } finally {
                recording.set(false)
            }
        }
        val next = previous
        if (next != null) {
            next.uncaughtException(thread, throwable)
        } else {
            // What the runtime does with no default handler (ThreadGroup.uncaughtException).
            System.err.print("Exception in thread \"" + thread.name + "\" ")
            throwable.printStackTrace(System.err)
        }
    }

    companion object {
        private val recording = object : ThreadLocal<Boolean>() {
            override fun initialValue() = false
        }

        /** What runs for each uncaught exception, before the chain goes on; null records nothing. */
        @Volatile
        var onUncaught: ((Throwable) -> Unit)? = null

        private var installed: UncaughtExceptionHook? = null

        /** The hook in place, or null before [install]. */
        val current: UncaughtExceptionHook?
            get() = synchronized(this) { installed }

        /**
         * Makes Tugboat's hook the default handler, chaining to the one in
         * place now. True when this call installed it; false when it was
         * already installed in this process (nothing changes).
         */
        fun install(): Boolean = synchronized(this) {
            if (installed != null) return false
            val existing = Thread.getDefaultUncaughtExceptionHandler()
            if (existing is UncaughtExceptionHook) {
                installed = existing
                return false
            }
            val hook = UncaughtExceptionHook(existing)
            Thread.setDefaultUncaughtExceptionHandler(hook)
            installed = hook
            true
        }

        /** JVM tests only: restores the handler Tugboat chained to and forgets the hook. */
        internal fun resetForTests() = synchronized(this) {
            val hook = installed
            if (hook != null && Thread.getDefaultUncaughtExceptionHandler() === hook) {
                Thread.setDefaultUncaughtExceptionHandler(hook.previous)
            }
            installed = null
            onUncaught = null
        }
    }
}
