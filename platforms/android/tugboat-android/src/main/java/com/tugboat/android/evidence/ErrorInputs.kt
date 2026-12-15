package com.tugboat.android.evidence

/** `level` of an `evidence.error` message. */
internal enum class ErrorLevel(val wire: String) {
    /** The app survived it. */
    Error("error"),

    /** An uncaught exception that ends the process. */
    Fatal("fatal"),
}

/** Where an error came from (`mechanism.type`). */
internal object ErrorMechanisms {
    const val MANUAL = "manual"
    const val UNCAUGHT_EXCEPTION_HANDLER = "uncaught_exception_handler"
}

/**
 * One `exceptions` entry, as passed: nothing is bounded here. [value] and
 * [raw] are cut by the encoder (evidence-messages.md 6.4), the rest by the
 * engine.
 */
internal class ExceptionInput(
    val type: String,
    val value: String?,
    val mechanismType: String,
    val handled: Boolean,
    /** The stack in the runtime's text form (`stacktrace.raw`); null for none. */
    val raw: String?,
)

/**
 * One `evidence.error` message, as passed. [exceptions] are the thrown one
 * first, then its causes. [dropMessages] is the `drop` message policy: no
 * `value` is sent. [atMonoUs] null leaves the time to the message's `at`.
 */
internal class ErrorInput(
    val level: ErrorLevel,
    val dropMessages: Boolean,
    val exceptions: List<ExceptionInput>,
    val buildId: String?,
    val properties: Map<*, *>?,
    val atMonoUs: Long?,
)

/**
 * A [Throwable] and its causes as `exceptions` entries (evidence-messages.md
 * 6.4): the cause chain is walked from [throwable], stopping at the 11th
 * entry (the engine counts the cut) or at an exception already in the list
 * (a cycle).
 *
 * - `type` is the class's binary name (`java.lang.IllegalStateException`).
 * - `value` is [Throwable.message]; null when it has none or messages are dropped.
 * - `raw` is the throwable's own frames in [Throwable.printStackTrace]'s form,
 *   one `\tat <frame>` line each, without the header line (`type` and `value`
 *   carry it, and a dropped message must not ride along in the stack) and
 *   without `Caused by:` sections (each cause is its own entry). Only the
 *   first 129 frames are read: the engine keeps 128 lines.
 */
internal object ThrowableExceptions {
    /** 10 kept, plus one so the engine counts the cut. */
    const val MAX_SENT = 11

    /** One line more than the engine keeps, so it sees the cut. */
    const val MAX_FRAMES_READ = 129

    fun of(throwable: Throwable, mechanismType: String, handled: Boolean, dropMessages: Boolean): List<ExceptionInput> {
        val seen = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<Throwable, Boolean>())
        val out = ArrayList<ExceptionInput>(2)
        var current: Throwable? = throwable
        while (current != null && out.size < MAX_SENT && seen.add(current)) {
            out += ExceptionInput(
                type = current.javaClass.name,
                value = if (dropMessages) null else safeMessage(current),
                mechanismType = mechanismType,
                handled = handled,
                raw = rawStack(current),
            )
            current = safeCause(current)
        }
        return out
    }

    /** The frames of [throwable] alone, `\tat <frame>\n` each; null when it has none. */
    fun rawStack(throwable: Throwable): String? {
        val frames = try {
            throwable.stackTrace
        } catch (_: Throwable) {
            return null
        }
        if (frames.isEmpty()) return null
        val out = StringBuilder(64 * minOf(frames.size, MAX_FRAMES_READ))
        for (index in 0 until minOf(frames.size, MAX_FRAMES_READ)) {
            out.append("\tat ").append(frames[index]).append('\n')
        }
        return out.toString()
    }

    /** An app's `getMessage` override can throw; the error is still recorded, without a message. */
    private fun safeMessage(throwable: Throwable): String? =
        try {
            throwable.message
        } catch (_: Throwable) {
            null
        }

    private fun safeCause(throwable: Throwable): Throwable? =
        try {
            throwable.cause
        } catch (_: Throwable) {
            null
        }
}
