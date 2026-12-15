package com.tugboat.android

/**
 * What [Tugboat.start] needs. Everything not here comes from the session
 * engine's defaults (stateful-engine.md section 6). The activation request
 * id is not here: it comes from [Tugboat.activate], as in Flutter.
 */
data class TugboatConfig @JvmOverloads constructor(
    val collector: CollectorConfig,
    val app: AppInfo,
    /**
     * Flutter's `TugboatReplayConfig.enabled`. When `true`,
     * [Tugboat.start] starts a session at once, with no activation request
     * id. When `false` (the default) the SDK is dormant until
     * [Tugboat.activate]: no engine, window callbacks, threads, or network,
     * and nothing recorded; only process-scoped activity lifecycle callbacks
     * keep navigation state. The user id, traits, and event hooks keep their
     * state for the next session. After [Tugboat.deactivate], a `true` here
     * does not start a session again until the next [Tugboat.activate].
     */
    val enabled: Boolean = false,
    /** Default [MaskLevel.AllTextAndMedia]. A narrower level never turns off fail-closed masks. */
    val maskLevel: MaskLevel = MaskLevel.AllTextAndMedia,
    /** Records `focus_changed` for text-input focus transitions (engine capability `focusChanges`). */
    val captureFocusChanges: Boolean = false,
    /** Records `system_input` for allowlisted keys such as back (engine capability `systemInput`). */
    val captureSystemInput: Boolean = false,
    /** Records bounded `capture_diagnostic` events (engine capability `captureDiagnostics`). */
    val captureDiagnostics: Boolean = false,
    /**
     * Passed on `session.start` when non-blank; omitted when null or blank
     * (blank is normalised to omitted, not sent as `""`).
     */
    val explorationRunId: String? = null,
    /** Emits native `scene.inventory` facts after captured frames (engine capability `nativeSceneInventory`). */
    val emitSceneInventory: Boolean = false,
    /**
     * Keeps collector requests the collector has not confirmed on disk (the
     * app's no-backup files directory, OS encryption only) and sends them
     * again in a later session, after a process restart included. Entries
     * hold only what is already sent: masked JPEGs and the same bodies, never
     * the API key. Replays run only while a session runs, never while
     * dormant. When `false` (the default), [Tugboat.start] deletes whatever
     * an earlier launch kept; [Tugboat.clearPendingData] deletes it any time.
     */
    val durableOutbox: Boolean = false,
    /** Disk bound of the outbox; past it, entries of ended sessions go first, frames before events. */
    val outboxMaxBytes: Long = 20L * 1024 * 1024,
    /** Entry bound of the outbox (one per frame, per event batch, per lifecycle post). */
    val outboxMaxEntries: Int = 1000,
    /** An entry older than this is deleted unsent. */
    val outboxMaxAgeMs: Long = 72L * 60 * 60 * 1000,
    /** Sends of one entry, across launches, before it is deleted unsent. */
    val outboxMaxAttempts: Int = 8,
    /**
     * The `X-Sdk-Version` of every collector request, for a wrapper (React Native)
     * that reports its own package version, as Flutter reports its package's.
     * Blank or null: this library's version.
     */
    val sdkVersion: String? = null,
    /**
     * Takes one more frame of what a tap's network calls rendered (engine
     * `interaction.resultFrames`, BLE-782; Flutter's
     * `TugboatReplayConfig.captureResultFrames`). A call that starts within 1 s
     * after a pointer release, before the next pointer-down, is caused by that
     * interaction; once the caused calls have been quiet for 300 ms the engine
     * requests one frame with trigger `result`, and each caused `network_call`
     * carries `relatedEventId` and `afterFrame`. Off by default: a contract
     * change when on (a new frame trigger, new `network_call` envelope fields),
     * so turn it on only once the collector accepts them.
     */
    val captureResultFrames: Boolean = false,
    /**
     * JPEG pixels per dp of a replay frame, before [degradedCaptureScale]
     * (Flutter's `TugboatReplayConfig.capturePixelRatio`). Default 0.75: a
     * 411 x 914 dp window gives 309 x 686 px frames. Higher is sharper and
     * costs more capture time, memory and upload bytes, and fewer frames fit
     * the engine's 8 MiB of frames waiting to upload. Never above the
     * window's own density (frames are not upscaled), and at most 4.0. A
     * non-finite, zero or negative value is the default, with a warning when
     * a session starts. Mask rectangles and pointer positions do not depend on it.
     */
    val capturePixelRatio: Double = 0.75,
    /**
     * Lowers [capturePixelRatio] so a frame is at most this many pixels wide
     * (before [degradedCaptureScale]), as Flutter's `captureMaxWidth`. Null
     * (the default), zero or negative: no limit.
     */
    val captureMaxWidth: Int? = null,
    /** As [captureMaxWidth], for the frame's height (Flutter's `captureMaxHeight`). */
    val captureMaxHeight: Int? = null,
    /**
     * Multiplies [capturePixelRatio] while the screenshot budget (60 ms per
     * 5 s) is exceeded: the engine's `capture.degradedScale`, Flutter's
     * `degradedCaptureScale`. Default 0.8; a value outside (0, 1] is the
     * default, with a warning when a session starts.
     */
    val degradedCaptureScale: Double = 0.8,
    /**
     * Error tracking: [Tugboat.captureException] and the uncaught exception
     * hook. Null (the default): off, and [Tugboat.captureException] records
     * nothing. Set it, for example to `ErrorTracking()`, to record handled
     * errors; automatic capture stays off until [ErrorTracking.autocapture].
     * Do not set it until the collector accepts `error` events: today's
     * collector rejects the whole batch that holds one.
     */
    val errorTracking: ErrorTracking? = null,
)

/**
 * The collector the SDK delivers to. `CollectorConfig(apiKey)` delivers to
 * Tugboat's collector, [DEFAULT_BASE_URL].
 */
data class CollectorConfig(
    /**
     * For example `https://collector.example.com`; request paths are resolved
     * against it. `Tugboat.start` refuses a URL that is not absolute `http` or
     * `https` with a host.
     */
    val baseUrl: String,
    val apiKey: String,
) {
    /** Delivers to Tugboat's collector, [DEFAULT_BASE_URL]. */
    constructor(apiKey: String) : this(DEFAULT_BASE_URL, apiKey)

    companion object {
        /** Tugboat's collector, `https://collector.gettugboat.com`. */
        const val DEFAULT_BASE_URL: String = "https://collector.gettugboat.com"
    }

    /** Never prints the API key. */
    override fun toString(): String = "CollectorConfig(baseUrl=$baseUrl)"
}

/**
 * The app as the collector files it. Every field is required: the collector
 * rejects a `session_start` without the version and build number, so
 * [Tugboat.start] refuses to start (and logs why) when one is blank.
 */
data class AppInfo(
    val name: String,
    val version: String,
    val buildNumber: String,
    /** The application id (package name). Also sent as the `X-App-Id` header. */
    val appId: String,
    /**
     * Stable per install. Optional: when blank the SDK mints a random UUID on
     * first launch and keeps it in its own file (`filesDir/tugboat/installation_id`,
     * where Flutter keeps it), so it lasts across launches and updates. It is
     * a plain app file: clearing app data removes it, and a backup restore can
     * bring it back. A non-blank id the app passes wins over the SDK's.
     */
    val installationId: String = "",
)

/** What screenshots mask before they are encoded. */
enum class MaskLevel {
    /**
     * Text (every `TextView`, `EditText`, button), media (`ImageView`,
     * `VideoView`), fail-closed bounds for content the SDK cannot see
     * into (`WebView`, `SurfaceView`, `TextureView`, Compose hosts), and
     * every view marked with `View.tugboatSensitive()` (with its subtree)
     * or Compose `Modifier.tugboatSensitive()`.
     */
    AllTextAndMedia,

    /**
     * The `text` dimension only: every `TextView` (so every `EditText`, button and label) is masked.
     * Images are not. Everything [AllTextAndMedia] masks for content the SDK cannot see into stays
     * masked, as do marked views.
     */
    AllText,

    /**
     * Secure inputs only: an `EditText`-like field that obscures its value (a password), or whose
     * input type is email address, phone number or visible password. Other text and images are not
     * masked. Content the SDK cannot see into (`WebView`, `SurfaceView` incl. `VideoView`,
     * `TextureView`, Compose hosts) and marked views stay masked, as at every level.
     */
    SensitiveInputsOnly,
}
