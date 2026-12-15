package com.tugboat.android

/**
 * Error tracking (`error` evidence, BLE-653): what [Tugboat.captureException]
 * and the uncaught exception hook record. Set on [TugboatConfig.errorTracking];
 * without it (the default) nothing is recorded, [Tugboat.captureException]
 * included.
 *
 * **Do not set it until the collector accepts `error` events.** Today's collector rejects a whole
 * batch that holds an event type it does not know, so every tap, screen and
 * network call in a batch with an error would be lost.
 */
data class ErrorTracking @JvmOverloads constructor(
    /**
     * Records uncaught exceptions (default `false`). When on, the first
     * [Tugboat.start] chains `Thread.setDefaultUncaughtExceptionHandler`: an
     * uncaught exception is recorded as a `fatal` error (mechanism
     * `uncaught_exception_handler`, not handled), written to disk before the
     * process dies, and sent on the next launch; then the handler installed
     * before Tugboat's runs, so the app crashes exactly as it would have. The
     * hook is installed once per process and never replaces that handler.
     */
    val autocapture: Boolean = false,
    /**
     * Whether exception messages are sent (default [ErrorMessages.Keep], cut
     * to 1024 UTF-16 units). Messages can hold user data;
     * [ErrorMessages.Drop] sends none. Stacks never include the message.
     */
    val messages: ErrorMessages = ErrorMessages.Keep,
    /**
     * The build identifier stacks are symbolicated against later (the R8
     * mapping they need). Null or blank (the default):
     * `<appId>@<version>+<buildNumber>` from [TugboatConfig.app], for example
     * `com.example.shop@2.4.0+240`. Pass your own, for example the R8 map id
     * (`-pg-map-id`), when you upload mappings under it.
     */
    val buildId: String? = null,
)

/** Whether error events carry exception messages ([ErrorTracking.messages]). */
enum class ErrorMessages {
    /** Each message is kept, cut to 1024 UTF-16 units. */
    Keep,

    /** No message is sent. */
    Drop,
}
