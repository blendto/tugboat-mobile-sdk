package com.tugboat.android.okhttp;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertTrue;

import com.tugboat.android.RequestUrl;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import okhttp3.HttpUrl;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/**
 * BLE-623: {@code conformance/url_path_vectors.json}. The interceptor sends the engine the
 * ASCII (punycode) host and the raw percent-encoded path of {@code HttpUrl}; the engine
 * normalises the path to Flutter's form (its own test checks that every {@code okhttpPath}
 * here normalises to {@code path}). So a raw URL starts here and ends with the same host and
 * path Dart reads.
 */
@RunWith(RobolectricTestRunner.class)
public class UrlPathVectorsTest {
    @Test
    public void everyVectorReadsAsPinned() throws Exception {
        File evidence = new File(System.getProperty("tugboat.evidenceFixtures"));
        File file = new File(evidence.getParentFile(), "url_path_vectors.json");
        JSONArray vectors = new JSONObject(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8)).getJSONArray("vectors");
        assertTrue(vectors.length() >= 15);
        for (int i = 0; i < vectors.length(); i++) {
            JSONObject vector = vectors.getJSONObject(i);
            String name = vector.getString("name");
            HttpUrl url = HttpUrl.parse(vector.getString("url"));
            assertNotNull(name, url);
            RequestUrl read = TugboatOkHttpInterceptorKt.requestUrlOf(url);
            assertEquals(name + " host", vector.getString("host"), read.getHost());
            assertEquals(name + " path", vector.optString("okhttpPath", vector.optString("rawPath", vector.getString("path"))), read.getPath());
        }
    }
}
