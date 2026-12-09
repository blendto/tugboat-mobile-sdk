package com.tugboat.reactnative

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CaptureSizingOptionsTest {
    @Test
    fun numbersPassThroughAndOtherTypesAreTheDefaults() {
        assertEquals(1.5, CaptureSizingOptions.pixelRatio(1.5), 0.0)
        assertEquals(2.0, CaptureSizingOptions.pixelRatio(2), 0.0)
        for (bad in listOf(null, "1.5", true, mapOf("a" to 1))) {
            assertEquals("$bad", 0.75, CaptureSizingOptions.pixelRatio(bad), 0.0)
            assertEquals("$bad", 0.8, CaptureSizingOptions.degradedScale(bad), 0.0)
            assertNull("$bad", CaptureSizingOptions.limit(bad))
        }
        assertEquals(0.5, CaptureSizingOptions.degradedScale(0.5), 0.0)
    }

    @Test
    fun limitsAreWholePixelsOfAtLeastOne() {
        assertEquals(720, CaptureSizingOptions.limit(720.0))
        assertEquals(720, CaptureSizingOptions.limit(720.9))
        assertEquals(Int.MAX_VALUE, CaptureSizingOptions.limit(1e12))
        for (bad in listOf(0.0, 0.5, -3.0, Double.NaN, Double.POSITIVE_INFINITY)) {
            assertNull("$bad", CaptureSizingOptions.limit(bad))
        }
    }
}
