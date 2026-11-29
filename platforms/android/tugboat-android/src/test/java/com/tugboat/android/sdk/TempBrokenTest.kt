package com.tugboat.android.sdk

import org.junit.Assert.assertEquals
import org.junit.Test

class TempBrokenTest {
    @Test
    fun deliberatelyFails() {
        assertEquals("BLE-758 proof: this test is broken on purpose", 1, 2)
    }
}
