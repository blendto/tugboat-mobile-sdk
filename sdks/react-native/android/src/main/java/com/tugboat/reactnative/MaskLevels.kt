package com.tugboat.reactnative

import com.tugboat.android.MaskLevel

/**
 * The `maskLevel` option of `Tugboat.start` (BLE-780). JavaScript sends the name; this is the native half of the
 * parse in `src/maskLevel.ts`. A privacy control fails closed: a name that is not exactly one of the three, a
 * missing value or a value of another type is the default `allTextAndMedia`, never a narrower level.
 */
internal object MaskLevels {
    fun parse(value: Any?): MaskLevel =
        when (value) {
            "allText" -> MaskLevel.AllText
            "sensitiveInputsOnly" -> MaskLevel.SensitiveInputsOnly
            else -> MaskLevel.AllTextAndMedia
        }
}
