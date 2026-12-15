package com.tugboat.android.evidence

import com.tugboat.android.ErrorBodyUrlRules
import com.tugboat.android.NetworkCall
import com.tugboat.android.ParameterPolicy
import com.tugboat.android.RequestUrl
import com.tugboat.android.host.HostClock
import com.tugboat.android.host.HostTime

/**
 * Turns [com.tugboat.android.EventHook.record] and [NetworkCall] calls into
 * `evidence.externalEvent` and `evidence.networkCall` messages for one
 * running engine.
 *
 * The engine does the bounding and the policy: limits, label bounds, the
 * `namesOnly` / `allowList` rules, the error-body rule (status 400 or more),
 * method and route validity, and `durationMs`
 * (`core/session-engine/docs/evidence-messages.md`). This class takes the
 * time, keeps the one-finish rule, and hands typed values to the [encoder]
 * (which runs a transform policy's function) on the calling thread.
 * Every method may be called from any thread; the time is taken on the
 * calling thread and [post] is the engine host's any-thread submission path.
 */
internal class EvidenceRecorder(
    private val clock: HostClock,
    private val encoder: EvidenceEncoder,
    /** `EngineHost.isRunning`: false once the host closed or disabled itself. */
    private val hostRunning: () -> Boolean,
    /** The session config's error-tracking rules (the message policy and the build id); null: errors are not recorded. */
    val errors: ErrorSettings? = null,
    private val post: (type: String, inputJson: String, at: HostTime) -> Unit,
) {
    @Volatile
    private var closed = false

    /** Whether new evidence is taken. */
    val isAccepting: Boolean
        get() = !closed && hostRunning()

    /** Called when the session ends: later evidence, finishes of earlier calls included, is ignored. */
    fun close() {
        closed = true
    }

    fun now(): HostTime = clock.now()

    fun recordExternalEvent(name: String, source: String?, policy: ParameterPolicy, parameters: Map<*, *>?) {
        val at = clock.now()
        if (!isAccepting) return
        val event = ExternalEventInput(
            name = name,
            source = source,
            policy = policy,
            parameters = parameters,
            atMonoUs = at.monoUs,
        )
        post(EvidenceMessages.EXTERNAL_EVENT, encoder.externalEvent(event), at)
    }

    /** A no-op call when not accepting or when [route] is null or blank (the engine bounds the rest). */
    fun beginNetworkCall(method: String, route: String?): NetworkCall {
        val start = clock.now()
        if (route.isNullOrBlank() || !isAccepting) return NetworkCall.NOOP
        return NetworkCall(this, BegunCall(method, route, start.monoUs))
    }

    fun finishNetworkCall(
        call: BegunCall,
        end: HostTime,
        outcome: NetworkOutcome,
        statusCode: Int?,
        attemptCount: Int?,
        errorResponseBody: Any?,
        errorBodyUrlRules: ErrorBodyUrlRules? = null,
        requestUrls: List<RequestUrl>? = null,
    ) {
        if (!isAccepting) return
        val input = NetworkCallInput(
            method = call.method,
            route = call.route,
            startMonoUs = call.startMonoUs,
            endMonoUs = end.monoUs,
            statusCode = statusCode,
            outcome = outcome,
            attemptCount = attemptCount,
            errorResponseBody = errorResponseBody,
            errorBodyUrlRules = errorBodyUrlRules,
            requestUrls = requestUrls,
        )
        post(EvidenceMessages.NETWORK_CALL, encoder.networkCall(input), end)
    }

    /**
     * `Tugboat.captureException`: a handled error (`level: error`, mechanism
     * `manual`). The cause chain, the message, the frames, and [properties]
     * are read here, on the calling thread, before this returns.
     */
    fun recordError(throwable: Throwable, properties: Map<*, *>?) {
        val at = clock.now()
        val errors = errors ?: return
        if (!isAccepting) return
        val input = errors.input(throwable, ErrorLevel.Error, ErrorMechanisms.MANUAL, handled = true, properties, at.monoUs)
        post(EvidenceMessages.ERROR, encoder.error(input), at)
    }

    /**
     * An error a host adapter built from its parts (React Native's JavaScript
     * errors): [exceptions] as given, the thrown one first. [buildId] null or
     * blank is the config's. Read before this returns; any thread.
     */
    fun recordErrorParts(exceptions: List<ExceptionInput>, level: ErrorLevel, buildId: String?, properties: Map<*, *>?) {
        val at = clock.now()
        val errors = errors ?: return
        if (!isAccepting || exceptions.isEmpty()) return
        post(EvidenceMessages.ERROR, encoder.error(errors.input(exceptions, level, buildId, properties, at.monoUs)), at)
    }

    /** What [beginNetworkCall] keeps until the call finishes. */
    class BegunCall(val method: String, val route: String, val startMonoUs: Long)
}

/** The engine messages this package sends. */
internal object EvidenceMessages {
    const val EXTERNAL_EVENT = "evidence.externalEvent"
    const val NETWORK_CALL = "evidence.networkCall"
    const val ERROR = "evidence.error"
}

/** The error-tracking rules of one session's config ([com.tugboat.android.ErrorTracking]). */
internal class ErrorSettings(val dropMessages: Boolean, val buildId: String?) {
    /** An `evidence.error` input for [throwable] and its causes. */
    fun input(
        throwable: Throwable,
        level: ErrorLevel,
        mechanismType: String,
        handled: Boolean,
        properties: Map<*, *>?,
        atMonoUs: Long?,
    ) = ErrorInput(
        level = level,
        dropMessages = dropMessages,
        exceptions = ThrowableExceptions.of(throwable, mechanismType, handled, dropMessages),
        buildId = buildId,
        properties = properties,
        atMonoUs = atMonoUs,
    )

    /** An `evidence.error` input for [exceptions] built by a host adapter; [buildId] null or blank is the config's. */
    fun input(
        exceptions: List<ExceptionInput>,
        level: ErrorLevel,
        buildId: String?,
        properties: Map<*, *>?,
        atMonoUs: Long?,
    ) = ErrorInput(
        level = level,
        dropMessages = dropMessages,
        exceptions = exceptions.take(ThrowableExceptions.MAX_SENT),
        buildId = buildId?.takeIf { it.isNotBlank() } ?: this.buildId,
        properties = properties,
        atMonoUs = atMonoUs,
    )

    companion object {
        val DEFAULT = ErrorSettings(dropMessages = false, buildId = null)

        /** Null when [com.tugboat.android.TugboatConfig.errorTracking] is not set: nothing is recorded. */
        fun of(config: com.tugboat.android.TugboatConfig): ErrorSettings? {
            val tracking = config.errorTracking ?: return null
            return ErrorSettings(
                dropMessages = tracking.messages == com.tugboat.android.ErrorMessages.Drop,
                buildId = tracking.buildId?.takeIf { it.isNotBlank() } ?: defaultBuildId(config.app),
            )
        }

        /** `<appId>@<version>+<buildNumber>`, the release a mapping is uploaded for. */
        fun defaultBuildId(app: com.tugboat.android.AppInfo): String = "${app.appId}@${app.version}+${app.buildNumber}"
    }
}
