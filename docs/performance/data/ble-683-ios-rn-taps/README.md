# BLE-683: iOS React Native tap resolution, raw runs

RN example, Release, iPhone 17 simulator (iOS 27.2), `script-main.txt` via XCUITest `testTapScript`,
3 cold launches per build, Swift host 0.1.2 (PR #238 after review fixes). `noid-*` is the build with
`STRIP_TESTID=1` (no app `testID` literal in `main.jsbundle`: `catalog-*` ids appear 0 times; the
`withid` bundle has them). Per launch: `steps.tsv` (the script's steps) and `requests.jsonl` (the
collector's requests, which carry the interaction events). `metrics-<label>.txt` is the output of
`sdks/react-native/example/tools/metrics.py`. Frames are not committed.
