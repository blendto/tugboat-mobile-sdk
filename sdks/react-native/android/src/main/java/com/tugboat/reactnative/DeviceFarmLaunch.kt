package com.tugboat.reactnative

import java.net.URI

/**
 * The `deviceFarmOverrides` option of `Tugboat.start` (BLE-784): the launch `Intent` extras of an automation run,
 * read with the spellings and parsing of the Flutter SDK (`withDeviceFarmOverrides()`, `TugboatPlugin.kt` and
 * `launch_options.dart`). Pure: `extra` is the raw extra lookup, so a JVM test needs no `Intent`.
 */
internal data class DeviceFarmLaunch(
    val emitSceneInventory: Boolean,
    val acceptActionContext: Boolean,
    /** Raw, trimmed, blank is null. Validate with [parseLocalCollectorUrl] before use. */
    val collectorBaseUrl: String?,
    /** Non-secret correlation id for logs. It is never the exploration run id. */
    val automationRunId: String?,
) {
    val captureRequested: Boolean get() = emitSceneInventory || acceptActionContext

    companion object {
        const val EMIT_SCENE_INVENTORY = "tugboat_emit_scene_inventory"
        const val ACCEPT_ACTION_CONTEXT = "tugboat_accept_action_context"
        const val COLLECTOR_BASE_URL = "tugboat_collector_base_url"
        const val AUTOMATION_RUN_ID = "tugboat_automation_run_id"

        /** Same set as `TugboatLaunchParsers.localHosts`. */
        val LOCAL_HOSTS = setOf("127.0.0.1", "localhost", "10.0.2.2")

        val OFF = DeviceFarmLaunch(false, false, null, null)

        /** `extra(name)` is `extras?.get(name)`: a string, a boolean or anything else an `am start` flag can set. */
        fun parse(extra: (String) -> Any?): DeviceFarmLaunch = DeviceFarmLaunch(
            emitSceneInventory = parseBool(extra(EMIT_SCENE_INVENTORY)),
            acceptActionContext = parseBool(extra(ACCEPT_ACTION_CONTEXT)),
            collectorBaseUrl = trimmedOrNull(extra(COLLECTOR_BASE_URL)),
            automationRunId = trimmedOrNull(extra(AUTOMATION_RUN_ID)),
        )

        /** `1`, `true` and `yes`, any case, after trimming; everything else, absent included, is off. */
        fun parseBool(value: Any?): Boolean {
            val normalized = value?.toString()?.trim()?.lowercase()
            return normalized == "1" || normalized == "true" || normalized == "yes"
        }

        private fun trimmedOrNull(value: Any?): String? = value?.toString()?.trim()?.takeIf { it.isNotEmpty() }

        /**
         * [value] only when it is a local `http` collector endpoint (`TugboatLaunchParsers.parseLocalCollectorUrl`):
         * no `https`, user-info, query, fragment or non-root path, and the host is one of [LOCAL_HOSTS].
         */
        fun parseLocalCollectorUrl(value: String?): String? {
            val normalized = value?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            val uri = try {
                URI(normalized)
            } catch (_: Exception) {
                return null
            }
            if (uri.scheme?.lowercase() != "http") return null
            if (!uri.rawUserInfo.isNullOrEmpty()) return null
            // `http://host?` and `http://host#` have an empty query / fragment that `java.net.URI` reports as null.
            if (uri.rawQuery != null || uri.rawFragment != null || '?' in normalized || '#' in normalized) return null
            val path = uri.rawPath.orEmpty()
            if (path.isNotEmpty() && path != "/") return null
            return if (uri.host?.lowercase() in LOCAL_HOSTS) normalized else null
        }
    }
}

/** What the extras change in the start config. */
internal data class DeviceFarmResolved(
    val enabled: Boolean,
    val emitSceneInventory: Boolean,
    val baseUrl: String,
)

/**
 * Additive merge, as `TugboatDeviceFarmConfig.withDeviceFarmOverrides`: a requested capability forces `enabled` and is
 * OR-ed into the config; the collector URL changes only to a validated local one in a debuggable build.
 * `tugboat-android` has no `acceptActionContext` config field (it reads the extra itself), so that flag only forces `enabled`.
 */
internal fun DeviceFarmLaunch.mergeInto(
    enabled: Boolean,
    emitSceneInventory: Boolean,
    baseUrl: String,
    debuggable: Boolean,
): DeviceFarmResolved {
    val local = if (debuggable) DeviceFarmLaunch.parseLocalCollectorUrl(collectorBaseUrl) else null
    return DeviceFarmResolved(
        enabled = enabled || captureRequested,
        emitSceneInventory = emitSceneInventory || this.emitSceneInventory,
        baseUrl = local ?: baseUrl,
    )
}
