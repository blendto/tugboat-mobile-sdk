package com.tugboat.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class CollectorConfigTest {
    @Test
    fun `a given base URL is kept`() {
        val config = CollectorConfig("http://10.0.2.2:3000", "key")
        assertEquals("http://10.0.2.2:3000", config.baseUrl)
        assertEquals("key", config.apiKey)
    }

    @Test
    fun `there is no constructor without a base URL`() {
        val constructors = CollectorConfig::class.java.constructors
        assertFalse(
            "every public constructor takes the base URL",
            constructors.any { it.parameterTypes.contentEquals(arrayOf(String::class.java)) },
        )
    }
}
