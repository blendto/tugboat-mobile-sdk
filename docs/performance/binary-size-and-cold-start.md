# Binary size and cold-start cost

Measured 2026-11-29 on `main` at `fd4a6fbc` plus the measurement scripts in
this change (BLE-632). Versions: `tugboat-android` 0.1.2, `capture-runtime`
0.3.1, `Tugboat` (Swift) 0.1.1. Raw data is in [`data/`](data/).

Nothing here is a shipping claim for other apps: sizes depend on the host
app's own dependencies and R8 settings, and the cold-start numbers come from
one low-end phone.

## Summary

| What an app adds | Android arm64-v8a | Android armeabi-v7a | iOS arm64 (binary) |
| --- | --- | --- | --- |
| Pixel runtime alone (`capture-runtime` / `TugboatCaptureRuntime`) | +136 KiB | +117 KiB | +75 KiB |
| Native SDK (`tugboat-android` / `Tugboat`): host, engine, pixel runtime | +795 KiB | +708 KiB | +1.59 MiB |
| `tugboat-compose` on top | +20 KiB | +20 KiB | n/a (SwiftUI adapter is in `Tugboat`) |
| `tugboat-okhttp` on top | +2.3 KiB | +3.0 KiB | n/a (`TugboatAlamofire`: not measured) |

Android figures are the per-ABI APK **download size** (`apkanalyzer apk
download-size`) of a release build diffed against the same app without the
piece. iOS figures are the stripped arm64 Mach-O of a Release link, which is
uncompressed (an App Store download compresses it). Android's number is
compressed and iOS's is not: do not compare the columns with each other.

Cold start on a Nokia 5.4 (low-end Android), 12 cold-process launches, release
build with R8:

| | median | p90 |
| --- | --- | --- |
| `Tugboat.start()` blocks the main thread | 11.8 ms | 14.6 ms |
| From the `start` call to the first request carrying `session_start` | 23.9 ms | 32.5 ms |
| `am start -W` TotalTime, app without the SDK | 229.5 ms | 268 ms |
| `am start -W` TotalTime, app with the full SDK | 264.5 ms | 287 ms |

The SDK adds about 35 ms to launch-to-displayed at the median (the difference
of two medians over 12 launches each; the ranges overlap, so read it as "tens
of milliseconds", not a precise figure). Most of that is not `start()` itself
(12 ms): the Compose adapter, OkHttp and the in-process collector of the
instrumented build are in the "full" app too.

iOS Simulator (**simulator number, not a phone**; iPhone 17 simulator on an
Apple-silicon Mac), 12 launches: `Tugboat.start()` median 4.6 ms, p90 5.9 ms
(the first launch after install took 7.6 ms); first request with
`session_start` median 23 ms, p90 495 ms (two launches at 495 and 684 ms; the
engine hands the request to the network stack on its own thread). TODO: needs
an older iPhone; no physical iPhone was available.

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
| runtime | 153,381 | 134,106 | 153,874 |
| android | 828,434 | 738,807 | 851,511 |
| base-okhttp | 157,552 | 157,552 | 157,552 |
| android-okhttp | 961,648 | 872,132 | 984,262 |
| okhttp | 963,998 | 875,207 | 987,773 |
| base-compose | 526,002 | 525,675 | 526,248 |
| android-compose | 1,295,712 | 1,205,718 | 1,318,586 |
| compose | 1,315,814 | 1,225,838 | 1,338,859 |
| full | 1,449,956 | 1,360,641 | 1,474,495 |

By component (release AARs, compressed `.so` per ABI; `.so` uncompressed on
arm64 from the APK): the engine library `libtugboat_engine.so` is 1,323,136
bytes, the pixel runtime's JNI library `libtugboat_image_jni.so` 348,160
bytes. Compressed, `capture-runtime` ships 113,546 bytes of `.so` on arm64
and `tugboat-android` 564,662 bytes (engine plus image library). Release AAR
files: `capture-runtime` 394,230, `tugboat-android` 2,431,653,
`tugboat-compose` 61,607, `tugboat-okhttp` 14,159 bytes (AARs carry all three
ABIs, a debug-symbol table and unshrunk classes, so they are not what an app
pays).

The OkHttp adapter's 2.3 KiB is small because R8 removes what the app does not
reach. An early run showed 229 bytes: R8 had stripped the interceptor's
methods, since the probe never made a request. The variants now reference a
call behind a runtime check, so the interceptor stays; this is a limit of the
method, and a real app with more call sites will keep the same code.

### iOS size

`tool/ci/measure-apple-size.sh` builds the package for iOS arm64 in Release
(`xcodebuild`, no signing), then links three tiny apps from
`platforms/apple/SizeProbe` with `swiftc -O`, dead-stripping, and strips them
as an App Store build does:

| Variant | Binary | `__TEXT` |
| --- | --- | --- |
| `base` (UIKit app) | 73,448 | 32,768 |
| `runtime` (+ `TugboatCaptureRuntime`, image core) | 150,640 | 81,920 |
| `tugboat` (+ `Tugboat`, session engine, runtime) | 1,742,688 | 1,409,024 |

Link-map contributions after dead-stripping: `Tugboat.o` (Swift host and
SwiftUI adapter) about 769 KB, `TugboatSessionEngine.o` (the C++ engine) about
605 KB, `TugboatCaptureRuntime.o` about 34 KB, the image-core bridge and core
under 4 KB. The Release link is a static one against the package's objects, so
it is a faithful measure of what the linker keeps, not of an Xcode project's
exact output (asset catalogs, resources and the privacy manifest are not
counted; they are small).

### Cold start

Android: `tool/ci/measure-android-startup.sh`. The `full` probe
(`size-probe/src/variants/full`) reads the platform's process start time,
brackets `Tugboat.start` with `System.nanoTime`, and runs a loopback collector
inside the process that timestamps the first request whose body contains
`session_start`. The `base` probe has no SDK. Each variant is launched 12 times
with `am force-stop` between launches and `am start -W` for the launch time.
Median is the 6th/7th average, p90 is nearest-rank (the 11th of 12).
"Cold" means a cold process: the OS file cache stays warm. Other apps are installed on the phone; none was launched during a run.

The "first `session_start`" number is delivery to a collector on loopback, so
it includes the engine's own work and one local TCP round, and excludes
network latency. In these runs the first request left well before the
engine's 3 s periodic flush.

iOS: `tool/ci/measure-apple-startup.sh`, same idea with a `Network`-framework
loopback listener. The simulator uses the Mac's CPU; use these numbers for
relative change over time only.

Data: `data/android-nokia-5.4-startup.csv` (one row per launch),
`data/apple-simulator-startup.txt`. The Android run was repeated once after
another agent removed the device lock mid-run; the first run is discarded and
the repeat is the one reported (the two runs gave similar medians).

## Regression check

`tool/ci/check-binary-size.sh` compares sizes with
`tool/ci/binary-size-baseline.csv`. A metric fails when it grows by more than
5% and 16 KiB.

- `aar` (CI): the four release AARs that `build-android-runtime.sh` already
  builds: file size and compressed `.so` per ABI. It is a step in the
  `aar` job of `android-runtime.yml`, on nightly and manual runs (the
  pull-request `--runtime-only` run does not build all four). It adds no build.
  The baseline was taken on a Mac; CI builds on Linux with the same pinned
  NDK, and the 5% / 16 KiB tolerance is there for host differences. If the
  first CI run fails on that alone, update the baseline from the CI artifact.
- `apk <csv>` and `apple <csv>`: the per-piece deltas above, from the CSVs
  that `measure-android-size.sh` and `measure-apple-size.sh` write. These
  build ten release apps or link three, so they are run by hand before a
  release, not in CI. No heavy job was added.

After an intended size change: run the measurement, then
`tool/ci/check-binary-size.sh <mode> [csv] --update`, and commit the baseline.

## Not measured

- **React Native package.** Not measured: the example app has no
  `node_modules` here and a full React Native app build with and without the
  package is a large job. The package is a TurboModule over `tugboat-android`
  and the Swift host, so its native cost is at most the rows above plus the
  module glue and a small JS bundle; measure it with the example app in a
  follow-up.
- AAB size through `bundletool`, `TugboatAlamofire`, and a physical iPhone.
