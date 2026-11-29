package com.tugboat.android.okhttp;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import java.io.IOException;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.mockwebserver.MockResponse;
import okhttp3.mockwebserver.MockWebServer;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/**
 * BLE-623: the interceptor hands the engine the error-body URL rules and the
 * host and path of the request URL and every redirect hop (the engine
 * applies them; {@code conformance/evidence/network_call/url-*.json}). Never
 * the query.
 */
@RunWith(RobolectricTestRunner.class)
public class TugboatOkHttpErrorBodyUrlsTest {
    private static final String SECRET_QUERY = "SECRET_QUERY";

    private final MockWebServer server = new MockWebServer();
    private EvidenceTap tap;
    private String host;

    @Before
    public void setUp() throws IOException {
        server.start();
        host = server.url("/").host();
        tap = new EvidenceTap();
    }

    @After
    public void tearDown() throws Exception {
        tap.close();
        server.shutdown();
    }

    private Response run(TugboatOkHttpInterceptor interceptor, String path) throws IOException {
        OkHttpClient client = new OkHttpClient.Builder().addInterceptor(interceptor).build();
        return client.newCall(new Request.Builder().url(server.url(path + "?token=" + SECRET_QUERY)).build()).execute();
    }

    private static TugboatOkHttpInterceptor withRules(List<String> deny, List<String> allow) {
        return new TugboatOkHttpInterceptor(deny, allow, request -> request.url().encodedPath());
    }

    private String onlyCall() {
        List<String> calls = tap.raw();
        assertEquals(calls.toString(), 1, calls.size());
        assertFalse(calls.get(0), calls.get(0).contains(SECRET_QUERY));
        return calls.get(0);
    }

    @Test
    public void withoutRulesNeitherRulesNorUrlsAreSent() throws Exception {
        server.enqueue(new MockResponse().setResponseCode(500).setBody("boom"));

        run(new TugboatOkHttpInterceptor(request -> request.url().encodedPath()), "/orders").close();

        String call = onlyCall();
        assertTrue(call, call.contains("\"errorResponseBody\":{\"value\":\"boom\"}"));
        assertFalse(call, call.contains("errorBodyDenyUrls"));
        assertFalse(call, call.contains("errorBodyUrls"));
        assertFalse(call, call.contains("requestUrls"));
    }

    @Test
    public void aDenyListSendsTheRulesAndTheRequestHostAndPath() throws Exception {
        server.enqueue(new MockResponse().setResponseCode(500).setBody("boom"));

        run(withRules(Collections.singletonList("localhost/admin/*"), null), "/%61dmin//users/7").close();

        String call = onlyCall();
        assertTrue(call, call.contains("\"errorBodyDenyUrls\":[\"localhost/admin/*\"]"));
        assertFalse(call, call.contains("\"errorBodyUrls\""));
        assertTrue(call, call.contains("\"requestUrls\":[{\"host\":\"" + host + "\",\"path\":\"/%61dmin//users/7\"}]"));
    }

    @Test
    public void anAllowListSendsAnEmptyDenyListAndItself() throws Exception {
        server.enqueue(new MockResponse().setResponseCode(503).setBody("busy"));

        run(withRules(Collections.<String>emptyList(), Arrays.asList("localhost/v1/*", "api.example.com")), "/v1/orders").close();

        String call = onlyCall();
        assertTrue(call, call.contains("\"errorBodyDenyUrls\":[]"));
        assertTrue(call, call.contains("\"errorBodyUrls\":[\"localhost/v1/*\",\"api.example.com\"]"));
        assertTrue(call, call.contains("\"requestUrls\":[{\"host\":\"" + host + "\",\"path\":\"/v1/orders\"}]"));
    }

    @Test
    public void everyRedirectHopIsSentButNeverItsQuery() throws Exception {
        server.enqueue(new MockResponse().setResponseCode(302).setHeader("Location", "/final?again=" + SECRET_QUERY));
        server.enqueue(new MockResponse().setResponseCode(503).setBody("busy"));

        run(withRules(Collections.singletonList("evil.example.net"), null), "/start").close();

        String call = onlyCall();
        assertTrue(call, call.contains("{\"host\":\"" + host + "\",\"path\":\"/final\"}"));
        assertTrue(call, call.contains("{\"host\":\"" + host + "\",\"path\":\"/start\"}"));
    }

    @Test
    public void aRulesProviderIsReadForEachCall() throws Exception {
        // React Native builds its client before `Tugboat.start` brings the options.
        java.util.concurrent.atomic.AtomicReference<com.tugboat.android.ErrorBodyUrlRules> rules =
                new java.util.concurrent.atomic.AtomicReference<>();
        TugboatOkHttpInterceptor interceptor =
                new TugboatOkHttpInterceptor(rules::get, request -> request.url().encodedPath());
        server.enqueue(new MockResponse().setResponseCode(500).setBody("one"));
        server.enqueue(new MockResponse().setResponseCode(500).setBody("two"));

        run(interceptor, "/orders").close();
        rules.set(new com.tugboat.android.ErrorBodyUrlRules(Collections.singletonList("localhost"), null));
        run(interceptor, "/orders").close();

        List<String> calls = tap.raw();
        assertEquals(calls.toString(), 2, calls.size());
        assertFalse(calls.get(0), calls.get(0).contains("errorBodyDenyUrls"));
        assertTrue(calls.get(1), calls.get(1).contains("\"errorBodyDenyUrls\":[\"localhost\"]"));
    }

    @Test
    public void aBodylessSuccessSendsNoRules() throws Exception {
        server.enqueue(new MockResponse().setBody("ok"));

        run(withRules(Collections.singletonList("localhost"), null), "/orders").close();

        String call = onlyCall();
        assertFalse(call, call.contains("errorBodyDenyUrls"));
        assertFalse(call, call.contains("requestUrls"));
    }
}
