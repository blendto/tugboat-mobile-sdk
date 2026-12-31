package com.tugboat.flutter

import android.annotation.TargetApi
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/** Most of one ANR trace's main thread that crosses into Dart, in characters. */
private const val MAX_MAIN_THREAD_CHARS = 16 * 1024

/** Lines of an ANR trace read while looking for the main thread. */
private const val MAX_TRACE_LINES = 20_000

/**
 * Answers `getExits` with the system's records of how this app's processes ended (Android 11 and
 * later, null before). Runs off the main thread: the records come from another process and an ANR
 * trace is a file. Dart decides what is new and what is sent.
 */
internal fun appExitChannel(context: Context, messenger: BinaryMessenger): MethodChannel =
    MethodChannel(
        messenger,
        "tugboat/app_exit",
        StandardMethodCodec.INSTANCE,
        messenger.makeBackgroundTaskQueue(),
    ).also { channel ->
        channel.setMethodCallHandler { call, result ->
            if (call.method != "getExits") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val afterMs = call.argument<Number>("afterMs")?.toLong()
            val exits = try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) readExits(context, afterMs) else null
            } catch (_: Exception) {
                null
            }
            result.success(exits)
        }
    }

/** Every record when [afterMs] is null, without traces; otherwise the later ones. */
@TargetApi(Build.VERSION_CODES.R)
private fun readExits(context: Context, afterMs: Long?): List<Map<String, Any?>>? {
    val manager = context.getSystemService(ActivityManager::class.java) ?: return null
    return manager.getHistoricalProcessExitReasons(context.packageName, 0, 0)
        .filter { afterMs == null || it.timestamp > afterMs }
        .map { exit ->
            mapOf(
                "timestampMs" to exit.timestamp,
                "pid" to exit.pid,
                "processName" to exit.processName,
                "reason" to exit.reason,
                "importance" to exit.importance,
                "status" to exit.status,
                "pssKb" to exit.pss,
                "rssKb" to exit.rss,
                "description" to exit.description,
                "mainThread" to if (afterMs == null) null else mainThread(exit),
            )
        }
}

/** The main thread's part of an ANR trace; null for other exits and when there is no trace. */
@TargetApi(Build.VERSION_CODES.R)
private fun mainThread(exit: ApplicationExitInfo): String? {
    // Other reasons have no trace, or a binary one (native crashes, Android 12 and later).
    if (exit.reason != ApplicationExitInfo.REASON_ANR) return null
    return try {
        exit.traceInputStream?.bufferedReader()?.useLines { lines ->
            val block = StringBuilder()
            lines.take(MAX_TRACE_LINES)
                .dropWhile { !it.startsWith("\"main\"") }
                .takeWhile { it.isNotBlank() && block.length < MAX_MAIN_THREAD_CHARS }
                .forEach { block.append(it).append('\n') }
            block.takeIf { it.isNotEmpty() }?.toString()
        }
    } catch (_: Exception) {
        null
    }
}
