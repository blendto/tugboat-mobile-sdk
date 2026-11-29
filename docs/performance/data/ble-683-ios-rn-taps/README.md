# BLE-683: iOS React Native tap resolution, raw runs

RN example, Release, iPhone 17 Pro simulator (iOS 27.2), `script-main.txt` via XCUITest `testTapScript`,
3 cold launches per build. Built from current `main` (vendored Swift host, 0.1.2) plus PR #238 after the
native-chrome fix (a tap in a hosting view resolves to the `UIControl` under the finger,
`Host#0/Control#<n>`, else no target); every request carries `X-Sdk-Version: 0.0.11`. `noid-*` is the build
with `STRIP_TESTID=1` (no app `testID` literal in `main.jsbundle`); `withid-*` keeps them. Per launch:
`steps.tsv` (the script's steps) and `requests.jsonl` (the collector's requests, which carry the interaction
events; API keys are redacted by the collector). `metrics-<label>.txt` is the output of
`sdks/react-native/example/tools/metrics.py`. Frames are not committed.

The collector ran on port 3017 (OrbStack holds 3000 on the measuring Mac), so the example's iOS collector URL
was changed locally for the build; that change is not committed.

`noid-2` is a re-run: the first launch 2 recorded 26 of 32 events (56 requests) and is kept as
`noid-2-short-requests.jsonl`; no other launch lost events.

Result: 84 of 87 control taps resolve (97%) in both builds, 32 of 32 steps stable, no fingerprint shared by two
intended targets. The 3 misses per build are `Text onPress` "Dismiss" (known limit); the native header back
button resolves to `Host#0/Control#0`. Before the fix the same back button was `Host#0` with no role.

`header-1` (added after the headerRight fix): `tools/script-header.txt` on the Cart screen, whose native header has a
React Native `Pressable` (`testID="cart-header-help"`) as `headerRight`. Both taps on it resolve to
`Host#0/Pressable#cart-header-help`, fingerprint `4f5a8b0e93f12072`, tag fingerprint `7acb1d7fe22c6d4b`, role
`button`; the back button is `Host#0/Control#0` (`a96af8705935283d`). Requests carry `X-Sdk-Version: 0.0.12`; the
collector ran on port 3017.
