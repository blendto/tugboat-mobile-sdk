package com.tugboat.android.capture

import com.tugboat.android.TugboatConfig

/**
 * The checked frame-size options of [TugboatConfig], with Flutter's
 * `TugboatReplayConfig` names and meaning:
 *
 * - [pixelRatio] (`capturePixelRatio`): JPEG pixels per dp before the
 *   engine's degraded scale. A non-finite, zero or negative value is
 *   [DEFAULT_PIXEL_RATIO]; above [MAX_PIXEL_RATIO] it is that bound. At
 *   capture time it is also never above the window's own density, so a
 *   frame is never upscaled.
 * - [maxWidth] / [maxHeight] (`captureMaxWidth` / `captureMaxHeight`): lower
 *   the ratio so the frame is at most this many pixels wide / tall before the
 *   degraded scale. Null, zero or negative: no limit.
 * - [degradedScale] (`degradedCaptureScale`): the engine's
 *   `capture.degradedScale`, applied while the screenshot budget is degraded.
 *   Outside (0, 1] or non-finite: [DEFAULT_DEGRADED_SCALE].
 *
 * [problems] lists each value that was replaced, for one warning at `start`.
 */
internal data class CaptureSizing(
    val pixelRatio: Double = DEFAULT_PIXEL_RATIO,
    val maxWidth: Int? = null,
    val maxHeight: Int? = null,
    val degradedScale: Double = DEFAULT_DEGRADED_SCALE,
    val problems: List<String> = emptyList(),
) {
    companion object {
        /** Flutter `TugboatReplayConfig.capturePixelRatio` default. */
        const val DEFAULT_PIXEL_RATIO = 0.75

        /** The highest ratio accepted: the densest Android screens (xxxhdpi) have 4 px per dp. */
        const val MAX_PIXEL_RATIO = 4.0

        /** Flutter `TugboatReplayConfig.degradedCaptureScale` default (the engine's own). */
        const val DEFAULT_DEGRADED_SCALE = 0.8

        val DEFAULT = CaptureSizing()

        fun of(config: TugboatConfig): CaptureSizing =
            of(config.capturePixelRatio, config.captureMaxWidth, config.captureMaxHeight, config.degradedCaptureScale)

        fun of(pixelRatio: Double, maxWidth: Int?, maxHeight: Int?, degradedScale: Double): CaptureSizing {
            val problems = mutableListOf<String>()
            val ratio = when {
                !pixelRatio.isFinite() || pixelRatio <= 0 -> {
                    problems += "capturePixelRatio $pixelRatio is not a positive number; using $DEFAULT_PIXEL_RATIO"
                    DEFAULT_PIXEL_RATIO
                }
                pixelRatio > MAX_PIXEL_RATIO -> {
                    problems += "capturePixelRatio $pixelRatio is above $MAX_PIXEL_RATIO; using $MAX_PIXEL_RATIO"
                    MAX_PIXEL_RATIO
                }
                else -> pixelRatio
            }
            fun limit(name: String, value: Int?): Int? = when {
                value == null -> null
                value <= 0 -> {
                    problems += "$name $value is not positive; no limit"
                    null
                }
                else -> value
            }
            val width = limit("captureMaxWidth", maxWidth)
            val height = limit("captureMaxHeight", maxHeight)
            val scale = if (degradedScale.isFinite() && degradedScale > 0 && degradedScale <= 1) {
                degradedScale
            } else {
                problems += "degradedCaptureScale $degradedScale is not in (0, 1]; using $DEFAULT_DEGRADED_SCALE"
                DEFAULT_DEGRADED_SCALE
            }
            return CaptureSizing(ratio, width, height, scale, problems)
        }
    }
}
