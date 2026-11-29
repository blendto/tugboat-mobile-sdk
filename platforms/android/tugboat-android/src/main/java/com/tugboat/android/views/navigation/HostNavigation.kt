package com.tugboat.android.views.navigation

import com.tugboat.android.host.HostTime
import com.tugboat.android.views.facts.FactTypes
import com.tugboat.android.views.facts.ViewsFact
import org.json.JSONArray
import org.json.JSONObject

/**
 * Navigation a host reports itself (React Native: the container state, diffed in
 * JavaScript, `TugboatAdapters.reportNavigation`). The host sends the facts to
 * post now, the `session_start` seeds of every navigator, and the route path every
 * tap anchor is rooted at. The seeds are kept and replayed at every session start
 * (an activation, a restart), so the engine has the stack whenever a session
 * begins and survives an activity recreation: nothing here depends on an activity.
 * Facts reach the engine only while a session records; a fact reported while none
 * runs is dropped, and the next session starts from the seeds. Main thread only.
 */
internal object HostNavigation {
    private var seeds: List<JSONObject> = emptyList()
    private var recording: ((JSONObject) -> Unit)? = null

    /** The route path tap anchors are rooted at, or null before the host names one. */
    var focusedRoute: String? = null
        private set

    /** [post] sends one navigation fact input to the engine, stamped when it runs; null stops posting. */
    fun setRecording(post: ((JSONObject) -> Unit)?) {
        recording = post
    }

    /** Applies one host report: keeps [seedsJson] and [focused], then posts [factsJson] when a session records. */
    fun report(factsJson: String, seedsJson: String, focused: String?) {
        seeds = parse(seedsJson)
        focusedRoute = focused?.takeIf { it.isNotBlank() }
        val post = recording ?: return
        for (input in parse(factsJson)) post(input)
    }

    /** The kept seeds as facts, the visible chain last (the host orders them). */
    fun seedFacts(at: HostTime): List<ViewsFact> = seeds.map { ViewsFact(FactTypes.NAVIGATION, JSONObject(it.toString()), at) }

    /** Forgets the seeds and the focused route (a new JavaScript context starts over). */
    fun clear() {
        seeds = emptyList()
        focusedRoute = null
    }

    private fun parse(json: String): List<JSONObject> =
        try {
            val array = JSONArray(json)
            (0 until array.length()).mapNotNull { array.optJSONObject(it) }
        } catch (_: org.json.JSONException) {
            emptyList()
        }
}
