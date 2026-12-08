package com.tugboat.android

import org.junit.Assert.assertEquals
import org.junit.Test

class CollectorConfigTest {
    @Test
    fun `an api key alone delivers to Tugboat's collector`() {
        assertEquals("https://collector.gettugboat.com", CollectorConfig.DEFAULT_BASE_URL)
        val config = CollectorConfig("key")
        assertEquals(CollectorConfig.DEFAULT_BASE_URL, config.baseUrl)
        assertEquals("key", config.apiKey)
        assertEquals(CollectorConfig(apiKey = "key"), config)
    }

    @Test
    fun `a given base URL is kept`() {
        val config = CollectorConfig("http://10.0.2.2:3000", "key")
        assertEquals("http://10.0.2.2:3000", config.baseUrl)
        assertEquals("key", config.apiKey)
    }
}
