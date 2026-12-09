package com.tugboat.android.capture

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CaptureSizingTest {
    @Test
    fun validValuesAreKeptWithNoProblem() {
        val sizing = CaptureSizing.of(1.5, 720, 1600, 0.5)
        assertEquals(CaptureSizing(1.5, 720, 1600, 0.5), sizing)
        assertTrue(sizing.problems.isEmpty())
        assertEquals(CaptureSizing.DEFAULT, CaptureSizing.of(0.75, null, null, 0.8))
    }

    @Test
    fun aBadRatioIsTheDefaultAndATooHighOneTheBound() {
        for (bad in listOf(0.0, -1.0, Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY)) {
            val sizing = CaptureSizing.of(bad, null, null, 0.8)
            assertEquals("$bad", 0.75, sizing.pixelRatio, 0.0)
            assertEquals("$bad", 1, sizing.problems.size)
        }
        val high = CaptureSizing.of(9.0, null, null, 0.8)
        assertEquals(CaptureSizing.MAX_PIXEL_RATIO, high.pixelRatio, 0.0)
        assertEquals(1, high.problems.size)
        assertEquals(4.0, CaptureSizing.of(4.0, null, null, 0.8).pixelRatio, 0.0)
    }

    @Test
    fun nonPositiveLimitsAreNoLimit() {
        val sizing = CaptureSizing.of(0.75, 0, -5, 0.8)
        assertNull(sizing.maxWidth)
        assertNull(sizing.maxHeight)
        assertEquals(2, sizing.problems.size)
    }

    @Test
    fun aDegradedScaleOutsideZeroToOneIsTheDefault() {
        for (bad in listOf(0.0, -0.5, 1.01, Double.NaN)) {
            assertEquals("$bad", 0.8, CaptureSizing.of(0.75, null, null, bad).degradedScale, 0.0)
        }
        assertEquals(1.0, CaptureSizing.of(0.75, null, null, 1.0).degradedScale, 0.0)
    }

    /** The test device from the field report: 1080 x 2400 px at 2.625 (411.4 x 914.3 dp). */
    private val pixel = CaptureGeometry(1080, 2400, 2.625f)

    @Test
    fun theDefaultMatchesTheFieldReport() {
        assertEquals(309 to 686, pixel.pixelSize(1.0))
        assertEquals(247 to 549, pixel.pixelSize(0.8))
    }

    @Test
    fun aHigherRatioScalesBothEdgesAndTheDegradedScaleStillApplies() {
        val sizing = CaptureSizing.of(1.5, null, null, 0.8)
        assertEquals(618 to 1372, pixel.pixelSize(1.0, sizing))
        assertEquals(494 to 1098, pixel.pixelSize(0.8, sizing))
        // Same aspect as the window, so normalized masks and dp pointer positions map 1:1.
        val (w, h) = pixel.pixelSize(1.0, sizing)
        assertEquals(1080.0 / 2400.0, w.toDouble() / h, 0.002)
    }

    @Test
    fun aRatioAboveTheDensityIsNeverUpscaled() {
        assertEquals(1080 to 2400, pixel.pixelSize(1.0, CaptureSizing.of(4.0, null, null, 0.8)))
        assertEquals(1080 to 2400, pixel.pixelSize(1.0, CaptureSizing.of(2.625, null, null, 0.8)))
        // Bounded to the density first, so the degraded scale still makes the frame smaller.
        assertEquals(864 to 1920, pixel.pixelSize(0.8, CaptureSizing.of(4.0, null, null, 0.8)))
    }

    @Test
    fun maxWidthAndHeightLowerTheRatioBeforeTheDegradedScale() {
        val width = CaptureSizing.of(2.0, 540, null, 0.8)
        assertEquals(540 to 1200, pixel.pixelSize(1.0, width))
        assertEquals(432 to 960, pixel.pixelSize(0.8, width))
        val height = CaptureSizing.of(2.0, null, 1000, 0.8)
        assertEquals(450 to 1000, pixel.pixelSize(1.0, height))
        // A limit above what the ratio gives changes nothing.
        assertEquals(309 to 686, pixel.pixelSize(1.0, CaptureSizing.of(0.75, 4000, 4000, 0.8)))
    }
}
