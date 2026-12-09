package com.tugboat.reactnative

/**
 * The frame-size options of `Tugboat.start` (`src/captureSizing.ts` checks them first). Raw values, as
 * `ReadableMap.toHashMap()` gives them: a wrong type is the host's default, never thrown. Range checks
 * (a non-positive ratio, a scale outside (0, 1], the ratio's bound) are the host's `TugboatConfig` rules,
 * which log one warning.
 */
internal object CaptureSizingOptions {
    const val DEFAULT_PIXEL_RATIO = 0.75
    const val DEFAULT_DEGRADED_SCALE = 0.8

    fun pixelRatio(raw: Any?): Double = (raw as? Number)?.toDouble() ?: DEFAULT_PIXEL_RATIO

    fun degradedScale(raw: Any?): Double = (raw as? Number)?.toDouble() ?: DEFAULT_DEGRADED_SCALE

    /** Whole pixels; null (no limit) unless a finite number of at least one pixel. */
    fun limit(raw: Any?): Int? =
        (raw as? Number)?.toDouble()?.takeIf { it.isFinite() && it >= 1 }?.let { minOf(it, Int.MAX_VALUE.toDouble()).toInt() }
}
