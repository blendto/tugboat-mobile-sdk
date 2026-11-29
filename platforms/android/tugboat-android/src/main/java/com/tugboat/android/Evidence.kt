package com.tugboat.android

import com.tugboat.android.evidence.EvidenceRecorder
import com.tugboat.android.evidence.NetworkOutcome
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Records your app's own events (for example analytics events) as
 * `external_event` evidence. Get one from [Tugboat.eventHook]; keep it as
 * long as you like. Each [record] goes to the session running at that
 * moment, and is ignored while Tugboat is not started.
 */
class EventHook internal constructor(
    private val source: String?,
    private val policy: ParameterPolicy,
    private val recorder: () -> EvidenceRecorder?,
) {
    /**
     * Records one event, for example `record("USER_LOGIN", mapOf("method" to "email"))`.
     * Callable from any thread. The time is taken here, the [ParameterPolicy]
     * transform (if any) runs here, and [parameters] are read before this
     * returns, so the caller may change the map afterwards. Never throws.
     *
     * Values may be JSON-like: `null`, strings, booleans, numbers, and maps
     * and lists (also arrays) of them. Anything else is recorded as
     * unsupported, never by its `toString`.
     */
    @JvmOverloads
    fun record(name: String, parameters: Map<String, Any?>? = null) {
        Tugboat.guarded("record") { recorder()?.recordExternalEvent(name, source, policy, parameters) }
    }
}

/** Why a [NetworkCall] did not get a response. */
enum class NetworkFailure {
    /** The request failed in transport: no response arrived. */
    NETWORK_ERROR,

    /** The request was cancelled before a response arrived. */
    CANCELLED,
}

/**
 * Which request URLs may keep a retained error body (BLE-623), the native
 * counterpart of `tugboat_dio`'s `errorBodyDenyUrls` / `errorBodyUrls`. The
 * engine applies them, with Flutter's exact rules (`host[/path]` globs, `*`
 * the only wildcard, ignoring case; a [denyUrls] match always wins; a
 * non-null [urls] allows only matching URLs, an empty list none; an unusable
 * pattern in [denyUrls] drops every body). Only the host and path of each
 * URL are ever compared.
 */
class ErrorBodyUrlRules @JvmOverloads constructor(
    val denyUrls: List<String> = emptyList(),
    val urls: List<String>? = null,
)

/**
 * The host and path of one URL a call went through, for [ErrorBodyUrlRules]:
 * give the request URL and the URL of each redirect hop. Pass the host in
 * ASCII (punycode for an internationalized name) and the raw percent-encoded
 * path without a query; the engine normalises the path (escapes of unreserved
 * characters decoded, dot segments resolved, runs of `/` collapsed) and
 * compares an empty path as `/`.
 */
class RequestUrl(val host: String, val path: String)

/**
 * One logical HTTP call, begun with [Tugboat.beginNetworkCall]. Finish it
 * once with [complete] or [fail]; a second finish of either kind is
 * ignored. Callable from any thread; never throws.
 *
 * The SDK never reads URLs, query strings, headers, or request bodies: only
 * what you pass here (the host and path of a URL, when you pass an
 * [ErrorBodyUrlRules], are used to decide and never recorded).
 */
class NetworkCall internal constructor(
    private val recorder: EvidenceRecorder?,
    private val begun: EvidenceRecorder.BegunCall?,
) {
    private val finished = AtomicBoolean(false)

    /**
     * A response arrived with [statusCode]. [errorResponseBody] is kept only
     * when [statusCode] is 400 or more, bounded: a `String` is text; a `Map`
     * or `List` is JSON; a `ByteArray` (or any other binary) is not kept.
     * [attemptCount] is the number of attempts, retries included, when you
     * know it.
     *
     * This signature (and its `@JvmOverloads` forms and the Kotlin default
     * accessor) is frozen: tugboat-okhttp 0.1.0 and 0.1.1 are compiled against it.
     */
    @JvmOverloads
    fun complete(statusCode: Int? = null, attemptCount: Int? = null, errorResponseBody: Any? = null) =
        finish(NetworkOutcome.Response, statusCode, attemptCount, errorResponseBody, null, null)

    /**
     * As [complete], with the error-body URL rules (BLE-623): the body is kept
     * only when [errorBodyUrlRules] permits every URL in [requestUrls] (the
     * request URL and each redirect hop). Rules without [requestUrls] (the
     * host could not read a URL) keep no body. A separate overload with no
     * defaults, so [complete] stays binary compatible.
     */
    fun complete(
        statusCode: Int?,
        attemptCount: Int?,
        errorResponseBody: Any?,
        errorBodyUrlRules: ErrorBodyUrlRules?,
        requestUrls: List<RequestUrl>?,
    ) = finish(NetworkOutcome.Response, statusCode, attemptCount, errorResponseBody, errorBodyUrlRules, requestUrls)

    /** No response arrived, because of [failure]. The other arguments are as for [complete]. */
    @JvmOverloads
    fun fail(failure: NetworkFailure, statusCode: Int? = null, attemptCount: Int? = null, errorResponseBody: Any? = null) =
        finish(NetworkOutcome.of(failure), statusCode, attemptCount, errorResponseBody, null, null)

    /** As [fail], with the error-body URL rules, as for the matching [complete] overload. */
    fun fail(
        failure: NetworkFailure,
        statusCode: Int?,
        attemptCount: Int?,
        errorResponseBody: Any?,
        errorBodyUrlRules: ErrorBodyUrlRules?,
        requestUrls: List<RequestUrl>?,
    ) = finish(NetworkOutcome.of(failure), statusCode, attemptCount, errorResponseBody, errorBodyUrlRules, requestUrls)

    private fun finish(
        outcome: NetworkOutcome,
        statusCode: Int?,
        attemptCount: Int?,
        errorResponseBody: Any?,
        errorBodyUrlRules: ErrorBodyUrlRules?,
        requestUrls: List<RequestUrl>?,
    ) {
        Tugboat.guarded("network call") {
            val recorder = recorder ?: return@guarded
            val call = begun ?: return@guarded
            val end = recorder.now()
            if (!finished.compareAndSet(false, true)) return@guarded
            recorder.finishNetworkCall(
                call, end, outcome, statusCode, attemptCount, errorResponseBody, errorBodyUrlRules, requestUrls,
            )
        }
    }

    internal companion object {
        /** For calls that are not recorded: not started, stopped, disabled, or no route. */
        val NOOP = NetworkCall(null, null)
    }
}
