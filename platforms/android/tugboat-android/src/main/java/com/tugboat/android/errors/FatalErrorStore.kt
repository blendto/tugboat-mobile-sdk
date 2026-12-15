package com.tugboat.android.errors

import android.util.Log
import com.tugboat.android.evidence.appendJsonString
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream

/**
 * One fatal error kept on disk until a session sends it.
 *
 * [input] is the `evidence.error` input object, without `atMonoUs` (a later
 * process's clock means nothing for it). [eventId] is the id the crashed
 * process's engine gave the event, once known: the next launch drops the
 * record when an outbox entry holds that id.
 */
internal data class FatalRecord(
    val id: String,
    /** [FatalErrors.processId] of the process that wrote it. */
    val processId: String,
    val wallMs: Long,
    val input: String,
    val eventId: String? = null,
)

/**
 * `noBackupFilesDir/tugboat/errors/v1/<id>.json`, one file per [FatalRecord].
 * [write] is synchronous and durable (temp file, `fsync`, rename) so it can
 * run in an uncaught exception handler just before the process dies. Every
 * method is total: a disk failure is logged and reported, never thrown.
 */
internal class FatalErrorStore(rootProvider: () -> File) {
    private val root: File by lazy(rootProvider)
    private val lock = Any()

    /** True when [record] is on disk. */
    fun write(record: FatalRecord): Boolean = guarded("write") {
        synchronized(lock) {
            if (!root.isDirectory && !root.mkdirs() && !root.isDirectory) return@synchronized false
            val temp = File(root, ".${record.id}.tmp")
            FileOutputStream(temp).use { stream ->
                stream.write(encode(record).toByteArray(Charsets.UTF_8))
                stream.fd.sync()
            }
            temp.renameTo(File(root, "${record.id}$SUFFIX")) || run {
                temp.delete()
                false
            }
        }
    } ?: false

    /** Every readable record, oldest first; unparseable files are deleted. */
    fun list(): List<FatalRecord> = guarded("list") {
        synchronized(lock) {
            val files = root.listFiles { file -> file.isFile && file.name.endsWith(SUFFIX) && !file.name.startsWith(".") }.orEmpty()
            files.mapNotNull { file ->
                val record = guarded("read") { decode(file.readText(Charsets.UTF_8)) }
                if (record == null) file.delete()
                record
            }.sortedWith(compareBy<FatalRecord> { it.wallMs }.thenBy { it.id })
        }
    } ?: emptyList()

    fun delete(id: String): Boolean = guarded("delete") {
        synchronized(lock) { File(root, "$id$SUFFIX").let { !it.exists() || it.delete() } }
    } ?: false

    /** Deletes records older than [maxAgeMs], then the oldest past [maxCount], and stray temp files. */
    fun prune(nowMs: Long, maxAgeMs: Long, maxCount: Int) {
        guarded("prune") {
            synchronized(lock) {
                root.listFiles { file -> file.name.startsWith(".") && file.name.endsWith(".tmp") }?.forEach { it.delete() }
            }
            val records = list()
            val fresh = records.filter { nowMs - it.wallMs <= maxAgeMs }
            (records - fresh.toSet()).forEach { delete(it.id) }
            fresh.dropLast(maxCount).forEach { delete(it.id) }
        }
    }

    private fun encode(record: FatalRecord): String {
        val out = StringBuilder(record.input.length + 256)
        out.append("{\"v\":").append(VERSION)
        out.append(",\"id\":").appendJsonString(record.id)
        out.append(",\"process\":").appendJsonString(record.processId)
        out.append(",\"wallMs\":").append(record.wallMs)
        record.eventId?.let { out.append(",\"eventId\":").appendJsonString(it) }
        // A string, not an object: org.json would re-encode lone surrogates the input escapes.
        out.append(",\"input\":").appendJsonString(record.input)
        return out.append('}').toString()
    }

    private fun decode(text: String): FatalRecord? {
        val json = JSONObject(text)
        if (json.optInt("v") != VERSION) return null
        val id = json.getString("id").takeIf { it.isNotBlank() } ?: return null
        return FatalRecord(
            id = id,
            processId = json.getString("process"),
            wallMs = json.getLong("wallMs"),
            input = json.getString("input").takeIf { it.isNotBlank() } ?: return null,
            eventId = if (json.has("eventId")) json.getString("eventId") else null,
        )
    }

    private inline fun <T> guarded(what: String, block: () -> T): T? =
        try {
            block()
        } catch (failure: Throwable) {
            try {
                Log.w(TAG, "fatal error store $what failed: ${failure.javaClass.simpleName}")
            } catch (_: Throwable) {
                // Logging must not throw either.
            }
            null
        }

    private companion object {
        const val TAG = "Tugboat"
        const val VERSION = 1
        const val SUFFIX = ".json"
    }
}
