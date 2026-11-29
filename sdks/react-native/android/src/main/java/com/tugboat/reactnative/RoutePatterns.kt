package com.tugboat.reactnative

/**
 * `networkRoutes` / `networkUnmatchedRoutes` (BLE-671): the route a recorded call gets, decided in
 * native code for every request (no JavaScript runs per request). The same rules and the same
 * cases (`conformance/network/route_patterns.json`) as `ReactNativeRoutes.swift`.
 *
 * A pattern is a path: `/orders/:id`, `/users/:userId/addresses`, `/health`. `:name` matches exactly
 * one path segment (one or more characters, never a `/`). Every other segment must match
 * literally, case-sensitively. The first pattern that matches wins, and the call is recorded with
 * the PATTERN as its route: whatever the segment held (an id, an email, a token) never leaves the
 * device. A path no pattern matches is recorded as its path (`'path'`, the default and the
 * behaviour before this option) or not recorded at all (`'drop'`).
 *
 * Only the path is read, never the query. The path is normalised first, exactly as the engine
 * normalises the path it is sent for the error-body URL rules ([normalizeUrlPath], a port of the
 * engine's `normalize_url_path`, run against the same vectors): escapes of unreserved characters
 * are decoded, dot segments resolved, runs of `/` collapsed. So `/orders/./7`, `//orders/7` and
 * `/%6Frders/7` match `/orders/:id`, and `/orders/../admin` does not. A segment that still holds a
 * `%` escape after that (`/orders/a%40b.com`) is one segment and matches `:id`: that is how an
 * application records a path the engine would otherwise refuse (it refuses a `%` in a route).
 * One trailing `/` is ignored on the path and on a pattern.
 *
 * Why this is not the engine's own function: the engine normalises the path it is sent (the C ABI
 * takes the raw path), and exports no normaliser, so the route has to be chosen before the engine
 * sees it. The port is small and pinned by `conformance/url_path_vectors.json`.
 *
 * A pattern is refused when it is not a path of plain segments: it has a `?`, `#` or `%`, a host
 * or scheme (it does not start with a single `/`), an empty, `.` or `..` segment, a `:name` that is
 * not a letter or `_` followed by letters, digits and `_`, a character outside the unreserved and
 * sub-delimiter characters, `:` and `@` (a path with any other character reaches the engine
 * percent-encoded and would never match), or it is longer than the engine's 256-character route
 * limit. A refused pattern is skipped, and [warning] says so, once. Because the application meant
 * that pattern to hide a path, any refused pattern also turns on `'drop'` for the others: a refused
 * pattern never records the raw path it was written to replace. (A well-formed pattern that matches
 * nothing, such as `/order/:id` for `/orders/...`, does not: its paths are recorded under `'path'`.) A `networkRoutes` that is not a list of
 * strings, or a `networkUnmatchedRoutes` that is neither `"path"` nor `"drop"`, fails closed the
 * same way.
 */
internal class RoutePatterns private constructor(
    private val patterns: List<List<Segment>>,
    private val routes: List<String>,
    private val dropUnmatched: Boolean,
    /** One warning for the options, or null when they are fine. */
    val warning: String?,
) {
    /** A `:name` segment ([literal] null) or a literal one. */
    internal class Segment(val literal: String?)

    /**
     * The route to record for [rawPath], the raw percent-encoded URL path (OkHttp's `encodedPath`):
     * the matching pattern, the path itself when nothing matches and unmatched paths are recorded,
     * or null: record nothing.
     */
    fun route(rawPath: String): String? {
        if (patterns.isEmpty()) return if (dropUnmatched) null else rawPath
        val segments = pathSegments(normalizeUrlPath(rawPath))
        for (index in patterns.indices) {
            if (matches(patterns[index], segments)) return routes[index]
        }
        return if (dropUnmatched) null else rawPath
    }

    private fun matches(pattern: List<Segment>, segments: List<String>): Boolean {
        if (pattern.size != segments.size) return false
        for (i in pattern.indices) {
            val literal = pattern[i].literal ?: continue
            if (literal != segments[i]) return false
        }
        return true
    }

    companion object {
        /** Every path is recorded as it is: the default. */
        val NONE = RoutePatterns(emptyList(), emptyList(), false, null)

        /** The engine's `Limits::kMaxRouteLength`: a longer route is not recorded. */
        private const val MAX_ROUTE_LENGTH = 256

        /**
         * From the raw option values: [networkRoutes] (null: unset) and [networkUnmatchedRoutes]
         * (null: `"path"`).
         */
        fun of(networkRoutes: Any?, networkUnmatchedRoutes: Any?): RoutePatterns {
            var drop = false
            val problems = mutableListOf<String>()
            when (networkUnmatchedRoutes) {
                null, "path" -> Unit
                "drop" -> drop = true
                else -> {
                    drop = true
                    problems += "networkUnmatchedRoutes must be \"path\" or \"drop\" (got ${describe(networkUnmatchedRoutes)})"
                }
            }
            val compiled = mutableListOf<List<Segment>>()
            val kept = mutableListOf<String>()
            when {
                networkRoutes == null -> Unit
                networkRoutes is List<*> && networkRoutes.all { it is String } -> {
                    for (pattern in networkRoutes.map { it as String }) {
                        val segments = compile(pattern)
                        if (segments == null) {
                            drop = true
                            problems += "refused route pattern ${describe(pattern)}"
                        } else {
                            compiled += segments
                            kept += recordedRoute(pattern)
                        }
                    }
                }
                else -> {
                    drop = true
                    problems += "networkRoutes must be an array of strings"
                }
            }
            val warning = if (problems.isEmpty()) {
                null
            } else {
                problems.joinToString("; ") + ". A route pattern is a path such as /orders/:id: no query (?), fragment (#), " +
                    "percent escape (%) or host. Paths no pattern matches are not recorded until this is fixed."
            }
            if (compiled.isEmpty() && !drop) return NONE
            return RoutePatterns(compiled, kept, drop, warning)
        }

        /** The route a call is recorded with: the pattern as written, minus one trailing `/` (matching ignores it). */
        internal fun recordedRoute(pattern: String): String =
            if (pattern.length > 1 && pattern.endsWith("/")) pattern.dropLast(1) else pattern

        /** The compiled pattern, or null when it is refused. */
        internal fun compile(pattern: String): List<Segment>? {
            if (pattern.length > MAX_ROUTE_LENGTH || pattern.isEmpty() || pattern[0] != '/') return null
            if (pattern.any { !isPathCharacter(it) }) return null
            val body = pattern.removePrefix("/").removeSuffix("/")
            if (body.isEmpty()) return if (pattern == "/") emptyList() else null
            val segments = mutableListOf<Segment>()
            for (part in body.split('/')) {
                if (part.isEmpty() || part == "." || part == "..") return null
                if (part[0] == ':') {
                    if (!isParameterName(part, 1)) return null
                    segments += Segment(null)
                } else {
                    segments += Segment(part)
                }
            }
            return segments
        }

        private fun isParameterName(text: String, from: Int): Boolean {
            if (from >= text.length) return false
            if (!(isAlpha(text[from]) || text[from] == '_')) return false
            return (from + 1 until text.length).all { isAlnum(text[it]) || text[it] == '_' }
        }

        /** Unreserved, sub-delimiters, `:` and `@`, and `/`: what a path keeps as typed (no `%`, `?`, `#`, `[`, `]`). */
        private fun isPathCharacter(c: Char): Boolean =
            c == '/' || c == ':' || c == '@' || c == '-' || c == '.' || c == '_' || c == '~' || isAlnum(c) ||
                c in "!$&'()*+,;="

        private fun describe(value: Any): String {
            val text = value.toString()
            return "\"" + (if (text.length > 60) text.take(60) + "..." else text) + "\""
        }
    }
}

/** The segments of an already normalised path (one trailing `/` ignored). */
internal fun pathSegments(normalized: String): List<String> {
    val body = normalized.removePrefix("/").removeSuffix("/")
    return if (body.isEmpty()) emptyList() else body.split('/')
}

private fun isAlpha(c: Char) = c in 'a'..'z' || c in 'A'..'Z'

private fun isAlnum(c: Char) = isAlpha(c) || c in '0'..'9'

private fun hexValue(c: Char): Int = when (c) {
    in '0'..'9' -> c - '0'
    in 'a'..'f' -> c - 'a' + 10
    in 'A'..'F' -> c - 'A' + 10
    else -> -1
}

/**
 * A URL path as the engine reads it for the error-body URL rules: a port of `normalize_url_path`
 * (`core/session-engine/src/evidence_url_rules.cpp`). Escapes of unreserved characters are decoded
 * (`%61` to `a`, `%2e` to `.`), `[` and `]` encoded, `.` and `..` segments resolved (RFC 3986,
 * before runs of `/` collapse), runs of `/` collapsed, and `/` when empty. Case is left alone.
 * Checked against `conformance/url_path_vectors.json`.
 */
internal fun normalizeUrlPath(raw: String): String {
    val path = StringBuilder()
    var i = 0
    while (i < raw.length) {
        val c = raw[i]
        if (c == '%' && i + 2 < raw.length && hexValue(raw[i + 1]) >= 0 && hexValue(raw[i + 2]) >= 0) {
            val decoded = (hexValue(raw[i + 1]) * 16 + hexValue(raw[i + 2])).toChar()
            if (decoded == '-' || decoded == '.' || decoded == '_' || decoded == '~' || isAlnum(decoded)) {
                path.append(decoded)
            } else {
                path.append(raw, i, i + 3)
            }
            i += 3
        } else {
            when (c) {
                '[' -> path.append("%5B")
                ']' -> path.append("%5D")
                else -> path.append(c)
            }
            i += 1
        }
    }
    val kept = mutableListOf<String>()
    var rest = path.toString()
    if (rest.startsWith("/")) rest = rest.substring(1)
    var trailingDot = false
    var start = 0
    while (start <= rest.length) {
        var end = rest.indexOf('/', start)
        if (end < 0) end = rest.length
        val segment = rest.substring(start, end)
        trailingDot = segment.isEmpty() || segment == "." || segment == ".."
        if (segment == "..") {
            if (kept.isNotEmpty()) kept.removeAt(kept.size - 1)
        } else if (segment != ".") {
            kept += segment
        }
        start = end + 1
    }
    val out = StringBuilder()
    for (segment in kept) {
        if (segment.isEmpty()) continue
        out.append('/').append(segment)
    }
    if (trailingDot && out.isNotEmpty()) out.append('/')
    return if (out.isEmpty()) "/" else out.toString()
}
