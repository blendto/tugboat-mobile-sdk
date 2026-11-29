# Binary size and cold-start cost

Measured 2026-11-29 on `main` at `ba167e9a` plus the measurement scripts in
this change (BLE-632). Versions: `tugboat-android` 0.1.2, `capture-runtime`
0.3.1, `Tugboat` (Swift) 0.1.1; the Android SDK artifacts are the in-repo
sources at that commit (`tugboat-android` 0.1.2 is also on Maven Central; `main`
has since gained engine changes that the numbers include). Raw data is in
[`data/`](data/).

Nothing here is a shipping claim for other apps: sizes depend on the host
app's own dependencies and R8 settings, and the cold-start numbers come from
one low-end phone.

## Summary

| What an app adds | Android arm64-v8a | Android armeabi-v7a | iOS arm64 (binary) |
| --- | --- | --- | --- |
| Pixel runtime alone (`capture-runtime` / `TugboatCaptureRuntime`) | +136 KiB | +117 KiB | +61 KiB |
| Native SDK (`tugboat-android` / `Tugboat`): host, engine, pixel runtime | +800 KiB | +713 KiB | +1.50 MiB |
| `tugboat-compose` on top | +20 KiB | +20 KiB | n/a (SwiftUI adapter is in `Tugboat`) |
| `tugboat-okhttp` on top | +4.8 KiB | +3.3 KiB | n/a (`TugboatAlamofire`: not measured) |

Android figures are the per-ABI APK **download size** (`apkanalyzer apk
download-size`) of a release build diffed against the same app without the
piece. iOS figures are the arm64 Mach-O of a Release link, stripped the way
Xcode strips an app executable (`strip -u -r -T`, i.e. `STRIP_STYLE = all` plus
Swift symbols), and uncompressed. The App Store encrypts `__TEXT`, which then
barely compresses, so this is close to the real download cost of the code, but
asset catalogs and other resources are not counted. Android's number is
compressed and iOS's is not: do not compare the columns with each other. Keeping
global symbols (`strip -x`, the framework style) would give +1.61 MiB for the
native SDK, an upper bound (the earlier draft of this page used it).

Cold start on a Nokia 5.4 (low-end Android), release build with R8, 24
cold-process launches per app (two rounds of 12, alternating between the apps).
The two apps are identical except for the Tugboat SDK: the same Compose Activity,
the same OkHttp client (minus the Tugboat interceptor), the same loopback
collector thread, the same `INTERNET` permission.

| | median | p90 |
| --- | --- | --- |
| `Tugboat.start()` blocks the main thread | 12.6 ms | 13.9 ms |
| `TugboatCompose.install()` (timed separately) | 0.1 ms | 0.2 ms |
| From the `start` call to the first request carrying `session_start` | 24.7 ms | 34.4 ms |
| `am start -W` TotalTime, app without the SDK | 261.5 ms | 313 ms |
| `am start -W` TotalTime, same app with the SDK | 276.5 ms | 290 ms |

The launch-time difference is **+15 ms at the median, +3 ms on the mean**, and
the two distributions overlap almost completely (237-352 ms without the SDK,
237-324 ms with it; the first round of 12 differed by +1.5 ms at the median, the
second by +27.5 ms). Read it as "about the cost of `start()`, 12 ms, and
otherwise lost in the noise of this phone", not as a precise figure. An earlier
version of this page compared an app with Compose, Material 3 and OkHttp against
one with a plain Activity and reported +35 ms; that mostly measured Compose and
was withdrawn.

iOS Simulator (**simulator number, not a phone**; iPhone 17 simulator on an
Apple-silicon Mac), 12 launches: `Tugboat.start()` median 4.6 ms, p90 5.9 ms
(the first launch after install took 7.6 ms); first request with
`session_start` median 23 ms, p90 495 ms. Three of the 12 launches were slow
(276.5, 495 and 684 ms; the other nine took 13-55 ms). That is unexplained: it
could be the SDK's work on its own thread, the probe's `NWListener`, or the
simulator and the Mac, which was busy with other work. It was not investigated
further, so treat the p90 as unreliable. Not measured on a physical iPhone (see
"Not measured yet").

## Method

### Android size

`platforms/android/size-probe` is a measurement-only app (not published, not
in any CI build; Gradle includes it only with `-Ptugboat.sizeProbe=<variant>`).
`tool/ci/measure-android-size.sh` builds each variant in release (R8 and
resource shrinking on, debug-signed) with ABI splits, so there is one APK per
ABI plus a universal one, and writes `variant,abi,file_bytes,download_bytes`.

| Variant | Contains |
| --- | --- |
| `base` | an Activity, nothing else |
| `runtime` | `capture-runtime` |
| `android` | `tugboat-android` (host, engine `.so`, pixel runtime), session started |
| `base-okhttp` / `android-okhttp` / `okhttp` | OkHttp 4.12 / + `tugboat-android` / + `tugboat-okhttp` interceptor |
| `base-compose` / `android-compose` / `compose` | Compose BOM 2025.06.01 / + `tugboat-android` / + `tugboat-compose` |
| `full` | everything, plus the cold-start hook |

A piece's cost is a variant minus the app without it: `runtime − base`,
`android − base`, `okhttp − android-okhttp`, `compose − android-compose`.
The adapters are diffed against an app that already has OkHttp or Compose,
because both are `compileOnly` in the adapters: an app has them anyway.

`bundletool` is not installed on the measuring machine, so there is no AAB
size. The per-ABI APK (base plus that ABI's libraries in one file) is the
closest stand-in for the base split plus the ABI split a store delivers. The
universal APK in `data/android-size.csv` is the all-ABI total.

Raw numbers, download bytes (arm64-v8a / armeabi-v7a / x86_64):

| Variant | arm64-v8a | armeabi-v7a | x86_64 |
| --- | --- | --- | --- |
| base | 14,040 | 14,040 | 14,040 |
| runtime | 153,381 | 134,108 | 153,877 |
| android | 833,670 | 743,627 | 855,658 |
| base-okhttp | 157,550 | 157,550 | 157,550 |
| android-okhttp | 964,860 | 876,222 | 988,363 |
| okhttp | 969,750 | 879,614 | 992,599 |
| base-compose | 526,005 | 525,676 | 526,247 |
| android-compose | 1,300,368 | 1,210,451 | 1,322,448 |
| compose | 1,320,441 | 1,230,593 | 1,342,666 |
| full | 1,455,725 | 1,364,850 | 1,478,488 |

By component (release AARs, compressed `.so` per ABI; `.so` uncompressed on
arm64 from the APK): the engine library `libtugboat_engine.so` is 1,331,728
bytes, the pixel runtime's JNI library `libtugboat_image_jni.so` 348,160
bytes. Compressed, `capture-runtime` ships 113,535 bytes of `.so` on arm64
and `tugboat-android` 569,698 bytes (engine plus image library). Release AAR
files: `capture-runtime` 394,189, `tugboat-android` 2,445,322,
`tugboat-compose` 61,607, `tugboat-okhttp` 14,675 bytes (from the Linux CI run; AARs carry all three
ABIs, a debug-symbol table and unshrunk classes, so they are not what an app
pays).

The OkHttp adapter's few KiB (2.3 KiB in a first run, 4.8 KiB in the final one;
R8 output moves by that much between builds) is small because R8 removes what
the app does not reach. An early run showed 229 bytes: R8 had stripped the interceptor's
methods, since the probe never made a request. The variants now reference a
call behind a runtime check, so the interceptor stays; this is a limit of the
method, and a real app with more call sites will keep the same code.

### iOS size

`tool/ci/measure-apple-size.sh` builds the package for iOS arm64 in Release
(`xcodebuild`, no signing), then links three tiny apps from
`platforms/apple/SizeProbe` with `swiftc -O`, dead-stripping, and strips them
the way Xcode strips an app executable (`strip -u -r -T`):

| Variant | Binary | `__TEXT` |
| --- | --- | --- |
| `base` (UIKit app) | 71,120 | 32,768 |
| `runtime` (+ `TugboatCaptureRuntime`, image core) | 133,064 | 81,920 |
| `tugboat` (+ `Tugboat`, session engine, runtime) | 1,641,016 | 1,425,408 |

(`data/apple-size.csv` also has the same binaries stripped with `-x` only:
73,448 / 150,640 / 1,759,072 bytes.)

Link-map contributions after dead-stripping: `Tugboat.o` (Swift host and
SwiftUI adapter) about 769 KB, `TugboatSessionEngine.o` (the C++ engine) about
614 KB, `TugboatCaptureRuntime.o` about 34 KB, the image-core bridge and core
under 4 KB. The Release link is a static one against the package's objects, so
it is a faithful measure of what the linker keeps, not of an Xcode project's
exact output (asset catalogs, resources and the privacy manifest are not
counted; they are small). The `tugboat` probe uses SwiftUI and a
`UIHostingController` while `base` is UIKit only, so a little of the probe's own
SwiftUI glue is counted as Tugboat.

### Cold start

Android: `tool/ci/measure-android-startup.sh`. The measured app is the `full`
probe (`size-probe/src/variants/full`: Compose Activity, an `OkHttpClient` with
the Tugboat interceptor, `tugboat-android`, `tugboat-compose`) against its twin
`full-nosdk`, which is the same app without any Tugboat code: same Activity, same
Compose and OkHttp, same loopback collector and thread, same `INTERNET`
permission. Only the SDK differs, so the difference of the `am start -W`
TotalTime is the SDK's cost. Both read the platform's process start time. In
`full`, `Tugboat.start` and `TugboatCompose.install` are timed separately
(`start_ms`, `install_ms`), and the collector timestamps the first request whose
body contains `session_start`. Each app is launched 12 times per round, two
rounds alternating between the apps (so slow drift of the phone lands on both),
with `am force-stop` between launches and `am start -W` for the launch time.
Median is the average of the 12th and 13th of 24, p90 is nearest-rank (the 22nd
of 24). "Cold" means a cold process: the OS file cache stays warm. Other apps are
installed on the phone; none was launched during a run.

The "first `session_start`" number is delivery to a collector on loopback, so
it includes the engine's own work and one local TCP round, and excludes
network latency. In these runs the first request left well before the
engine's 3 s periodic flush.

iOS: `tool/ci/measure-apple-startup.sh`, same idea with a `Network`-framework
loopback listener. The simulator uses the Mac's CPU; use these numbers for
relative change over time only.

Data: `data/android-nokia-5.4-startup.csv` (one row per launch; `full-nosdk`
rows have no Tugboat timings), `data/apple-simulator-startup.txt`. One earlier
run was discarded.

## Regression check

`tool/ci/check-binary-size.sh` compares sizes with
`tool/ci/binary-size-baseline.csv`. A metric fails when it grows by more than
the larger of 5% and 16 KiB, and also whenever it grows by more than 64 KiB
(the cap, so the 2.4 MB `tugboat-android` AAR cannot take 121 KiB steps). Each
`--update` resets the baseline, so growth in small steps is caught by review of
the baseline diff, not by the check; the per-ABI `.so` rows (about 28 KB per step
on arm64) are the most useful ones.

- `aar` (CI): the four release AARs that `build-android-runtime.sh` already
  builds: file size and compressed `.so` per ABI. It is the **last** step of the
  `aar` job of `android-runtime.yml` (so a size mismatch cannot skip the API
  dump or Flutter-plugin checks), on nightly and manual runs (the pull-request
  `--runtime-only` run does not build all four). It adds no build. The
  baseline comes from a Linux CI run on this branch (a manual
  `workflow_dispatch`, green; the numbers differed from the first Mac
  measurement by 0.01-0.6%, an engine change and the host). Re-seed it from a
  CI run, not a Mac, after an intended change.
- `apk <csv>` and `apple <csv>`: the per-piece deltas above, from the CSVs
  that `measure-android-size.sh` and `measure-apple-size.sh` write. These
  build ten release apps or link three, so they are run by hand before a
  release, not in CI. No heavy job was added.

After an intended size change: run the measurement, then
`tool/ci/check-binary-size.sh <mode> [csv] --update`, and commit the baseline.

## Not measured yet

- **React Native package size.** `@tugboat-ai/react-native` is a TurboModule over
  `tugboat-android` and the Swift host, and the iOS side is being vendored
  (BLE-734), which changes what it adds to an iOS app. Needs a React Native app
  built with and without the package.
- **An older physical iPhone.** The iOS cold-start numbers are from the
  simulator on an Apple-silicon Mac.
- **AAB size through `bundletool`.** Android sizes are per-ABI APK download size
  as a stand-in.
- **`TugboatAlamofire`.** The iOS adapter has no size row.
- Also open: `base` vs `android` and the other pairs have no cold-start
  comparison (only the full app has one), and no Android device other than the
  Nokia 5.4.
