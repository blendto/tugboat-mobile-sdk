package com.tugboat.reactnative

import com.tugboat.android.MaskLevel
import org.junit.Assert.assertEquals
import org.junit.Test

/** The native half of the `maskLevel` parse (BLE-780): the three names, and everything else is the default. */
class MaskLevelsTest {
    @Test
    fun theThreeNamesParse() {
        assertEquals(MaskLevel.AllTextAndMedia, MaskLevels.parse("allTextAndMedia"))
        assertEquals(MaskLevel.AllText, MaskLevels.parse("allText"))
        assertEquals(MaskLevel.SensitiveInputsOnly, MaskLevels.parse("sensitiveInputsOnly"))
    }

    @Test
    fun missingAndUnknownValuesAreTheDefaultNeverANarrowerLevel() {
        val unknown = listOf(
            null, "", " ", "none", "explicitOnly", "allTextExceptActionable", "nonAssetImagesOnly",
            "alltext", "ALLTEXT", "AllText", " allText", "allText ", "sensitiveinputsonly", "SensitiveInputsOnly",
            0, 1.0, true, false, listOf("allText"), mapOf("level" to "allText"), MaskLevel.AllText,
        )
        for (value in unknown) {
            assertEquals("$value", MaskLevel.AllTextAndMedia, MaskLevels.parse(value))
        }
    }
}
