package com.tugboat.android.errors;

import com.tugboat.android.AppInfo;
import com.tugboat.android.CollectorConfig;
import com.tugboat.android.ErrorMessages;
import com.tugboat.android.ErrorTracking;
import com.tugboat.android.Tugboat;
import com.tugboat.android.TugboatConfig;
import java.util.Collections;
import org.junit.Test;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;

/** The error-tracking API reads naturally from Java. */
public class CaptureExceptionJavaTest {
    @Test
    public void javaCallersUseTheDefaults() {
        // Not started: both overloads are no-ops that never throw.
        Tugboat.captureException(new IllegalStateException("x"));
        Tugboat.captureException(new IllegalStateException("x"), Collections.singletonMap("k", "v"));

        ErrorTracking defaults = new ErrorTracking();
        assertFalse(defaults.getAutocapture());
        assertEquals(ErrorMessages.Keep, defaults.getMessages());
        ErrorTracking on = new ErrorTracking(true, ErrorMessages.Drop);
        TugboatConfig config = new TugboatConfig(
            new CollectorConfig("https://collector.example.com", "key"),
            new AppInfo("App", "1.0", "1", "com.example", ""),
            false
        );
        assertNull("error tracking is not set by default", config.getErrorTracking());
        assertEquals(ErrorMessages.Drop, on.getMessages());
    }
}
