# Release process

Adapters and native runtimes version independently. See
[0008](../decisions/0008-independent-versioning.md) and
[compatibility.md](compatibility.md).

## Releases are tag-based

Merging to `main` never publishes anything. `main` can hold changes that are
not released yet, so unfinished work must be off by default or live in a
package that has no publish workflow.

Each package is released by a tag on a commit of `main`:

| Package | Tag | Workflow |
| --- | --- | --- |
| `tugboat`, `tugboat_dio` and `tugboat_http` (lockstep) | `v<version>` | **Publish to pub.dev** (`publish.yml`) |
| `com.gettugboat.sdk:capture-runtime` | `capture-runtime-v<version>` | **Publish Android runtime** (`publish-android.yml`) |
| `TugboatCaptureRuntime` | None: CocoaPods trunk is read-only; each SDK compiles it from source | None |
| `com.gettugboat.sdk:tugboat-android` | `tugboat-android-v<version>` | **Publish Android SDK** (`publish-android-sdk.yml`) |
| `com.gettugboat.sdk:tugboat-okhttp` | `tugboat-okhttp-v<version>` | **Publish Android SDK** (`publish-android-sdk.yml`) |
| `Tugboat` (SwiftPM, [blendto/tugboat-ios-sdk](https://github.com/blendto/tugboat-ios-sdk) tag `<version>`) | `apple-host-v<version>` | **Publish Apple SDK (SwiftPM)** (`publish-apple-swiftpm.yml`) |
| `@tugboat-ai/react-native` | `react-native-v<version>` | **Publish React Native** (`publish-react-native.yml`) |

To cut a release:

1. Make sure the version in `pubspec.yaml`, `platforms/android/gradle.properties`
   (`VERSION_NAME`), `TugboatCaptureRuntime.podspec` (`s.version`) or
   `sdks/react-native/package.json` is the one to release, and that its changelog section is written.
2. Either run the package's workflow on `main` (Actions > the workflow > Run
   workflow, branch `main`), or push the tag yourself:
   `git tag -a v0.12.5 -m "tugboat 0.12.5" <commit> && git push origin v0.12.5`.
   The native SDK workflows (`publish-android-sdk.yml`, `publish-apple-swiftpm.yml`)
   release only from a pushed tag; run from the Actions tab, they are a dry
   run (see "Native SDKs").
3. Running the workflow on `main` (the `cut_release` job) checks that the
   version is not published yet, tags the current `main` commit, and
   dispatches the workflow on the tag. `GITHUB_TOKEN` tag pushes do not start
   other workflows, so the dispatch is what runs the publish.
4. On the tag, the publish jobs check that the tag matches the package
   version and skip anything already published, so re-running on a tag is
   safe.

To release a fix while `main` holds changes that are not ready, branch from
the last release tag, fix and bump there, and tag that branch's commit.

## Local (this milestone)

1. `bash tool/ci/run-image-core-tests.sh`
2. `bash tool/ci/build-android-runtime.sh` — publishes `.local-maven`
3. `bash tool/ci/run-flutter-tests.sh`
4. `bash tool/ci/verify-native-capture-pigeon.sh`
5. `bash tool/ci/check-license.sh`
6. `bash tool/ci/verify-android-runtime-api.sh`
7. `BASE_SHA=<pr-base> bash tool/ci/check-version-policy.sh`

Do not make native capture the default until privacy and performance gates
pass. Flutter `tugboat` / `tugboat_dio` `0.8.x` already publish to pub.dev.
Production replay acceptance is an internal canary, not a public docs
procedure.

## Version policy

- Documentation-only and C++ test/fuzz-only changes do not bump Flutter.
- Public Kotlin API or C ABI header changes bump `capture-runtime`
  (`VERSION_NAME` in `platforms/android/gradle.properties`).
- Flutter adapter source (`lib/`, `android/`, `ios/`, `pigeons/`, `pubspec.yaml`)
  bumps `tugboat` and updates this compatibility table.
- A runtime public API change that adapters consume also updates the table.
- The Flutter plugin's `capture-runtime` Maven pin must not be newer than
  `VERSION_NAME`. Changing the pin requires it to equal `VERSION_NAME`.
  Runtime-only PRs may leave the pin lagging until Central has the new AAR.
- The Flutter iOS plugin has no CocoaPods pin: it compiles a copy of the Apple
  capture runtime (`tool/ci/vendor-flutter-ios.sh`). A PR that changes
  `platforms/apple/Sources/TugboatCaptureRuntime`, the image bridge or
  `core/image-processing` refreshes the copy in the same PR (CI fails on a
  stale copy), which bumps `tugboat`.

## Native SDKs (Android `tugboat-android`, iOS `Tugboat`)

These release only by pushing the tag on a `main` commit; running the
workflow from the Actions tab is a dry run instead. On a branch it builds the
chosen module and prints its POM (Android), or assembles and builds the
SwiftPM mirror (iOS), and publishes nothing. Use it before tagging: Maven
Central releases and mirror tags are permanent.

Versions live in `val tugboatAndroidVersion` / `val tugboatOkHttpVersion`
(`platforms/android/<module>/build.gradle.kts`) and in
`TugboatVersion.current` (`platforms/apple/Sources/Tugboat/TugboatVersion.swift`).

iOS ships through Swift Package Manager only. CocoaPods trunk is read-only from
December 2, 2026 (`Tugboat` 0.1.3 and `TugboatSessionEngine` 0.1.1 are the last
pods; the root podspecs are kept for `pod lib lint` and are not published). SwiftPM
needs plain semver tags, which this repository cannot carry (its `v<version>` tags
are pub.dev releases), so `publish-apple-swiftpm.yml` assembles the package with
`tool/ci/build-ios-mirror.sh` (the root `Package.swift` without test targets, plus
the sources it names), commits it to
[blendto/tugboat-ios-sdk](https://github.com/blendto/tugboat-ios-sdk) and tags it
`<version>`. The session engine and capture runtime ship inside it, so there is no
separate engine release. The workflow needs repository secret `IOS_MIRROR_TOKEN`
(fine-grained, Contents read and write on that repository only). Never commit to
the mirror by hand.

Release in dependency order, waiting for each to appear before the next:

1. `capture-runtime-v<version>` (Maven Central)
2. `tugboat-android-v<version>`, then `tugboat-okhttp-v<version>`
3. `apple-host-v<version>` (SwiftPM mirror; independent of the Android ones)

The Android job refuses to publish while a `com.gettugboat.sdk` dependency in
the module's POM is not on Maven Central
(`tool/ci/check-maven-pom-deps-published.sh`).
The Android job fails if its registry secrets are missing
(`MAVEN_CENTRAL_*` and `MAVEN_GPG_*`); the iOS job fails without
`IOS_MIRROR_TOKEN`, and refuses a tag that is not `apple-host-v` plus
`TugboatVersion.current` or whose version has no CHANGELOG section.

## npm (`@tugboat-ai/react-native`)

Tag `react-native-v<version>` publishes `sdks/react-native` to npm under the
`tugboat-ai` org. `package.json` `version` and `src/sdkVersion.ts` must match
the tag; the publish job checks both.

iOS and Android reach the package differently:

- **iOS is vendored at pack time.** `prepack` runs
  `sdks/react-native/scripts/vendor-ios.sh`, which copies the Swift host, the
  capture runtime, the session engine and the image core from the commit being
  released into `ios/vendor/`. `TugboatReactNative.podspec` compiles them as one
  pod. There is no `Tugboat` pod pin and no CocoaPods trunk dependency, so iOS needs
  no native SDK published first. The iOS gate is the `ios-build` job in
  `publish-react-native.yml`: it builds a fresh app from the packed tarball (static
  and `use_frameworks! :linkage => :static`) and `publish` needs it.
- **Android uses pinned published artifacts.** `tugboatAndroidVersion` in
  `android/build.gradle` pins `com.gettugboat.sdk:tugboat-android` and
  `tugboat-okhttp`. `tool/ci/check-react-native-native-deps.sh` checks only these
  Maven artifacts and fails the release until they are on Maven Central, because
  an npm version cannot be republished once it is out. Publish the Android SDK
  first.

So each React Native release ships the iOS host, engine and runtime from the
tagged commit, while Android uses the pinned published artifacts. Dynamic
frameworks are not tested.

### Tap identity gate (before every React Native release and version bump)

Run it from a Mac with the Nokia test phone on adb and Xcode (BLE-730):

```sh
sdks/react-native/example/tools/gate.sh            # --android or --ios for one platform
```

It builds the example in Release with and without `testID`s (it checks the stripped
bundle), runs the fixed tap script for 3 cold launches of each build on the phone and on
an iOS simulator, and prints a verdict. It **passes** only when no two distinct controls
share a fingerprint, every step keeps its fingerprint across launches, and a tab-bar
button (a `# tab-bar <step>` line of `script-main.txt`, tapped from two or more tabs) has one
route key and one fingerprint on every tab, in both builds (BLE-738; a screen marker scopes ordinals,
so the focused screen's own controls do not move an unnamed button's ordinal; the example sets
`Tugboat.screenLayout` on its root Stack and its Tab navigator only, not on the nested ProfileStack or the Mask Lab tab navigator). It also prints,
without gating, the resolved-tap share per OS (a warning under 90%) and the share of steps
whose `canonicalPath` and fingerprint match across the two OSes. It fails when a run is missing, a launch ran fewer steps than the script, or a control tap
resolved to nothing (unless allowlisted). It picks a free collector port, takes the shared device
lock, and removes its collector, build output, simulator and lock. It leaves one thing behind: an
example app that was already on the phone is replaced by the gate's build.

Known exceptions are listed in `sdks/react-native/example/tools/gate-allowlist.txt`
(`Text onPress` taps resolve to no control). A failure is a new collision or an unstable
step: fix the cause, or add an allowlist entry only with a reason and an issue. Commit the
run's `summary.txt` with the release PR or paste it into the release issue. The release
checklist (BLE-668) runs the gate; a React Native version bump runs it too. CI cannot run
it (it needs a phone and a simulator), so it is a manual step.

Authentication is npm trusted publishing (GitHub Actions OIDC; npm adds
provenance). The trusted publisher is set on npmjs.com: the package's
**Settings** > **Trusted publishing**, GitHub Actions, organization
`blendto`, repository `tugboat-mobile-sdk`, workflow
`publish-react-native.yml`. A new trusted publisher expires unless it
publishes within 2 days. If npm will not let you add one before the package
exists:

1. First release: add a repository secret `NPM_TOKEN`, a granular npm token
   that can publish to the `tugboat-ai` scope, then release as above.
2. Within 2 days before the next release, add the trusted publisher.
3. After that release has gone out through OIDC, delete the `NPM_TOKEN`
   secret and revoke the token.

`package.json` `repository.url` must match the GitHub repository exactly, or
npm rejects the provenance.

## pub.dev (Flutter 0.8.x)

Tag `v<version>` publishes `tugboat` and `tugboat_dio` from
`sdks/flutter/packages/` (see "Releases are tag-based" above). pub.dev GitHub Actions must be enabled on both
package Admin tabs with repository `blendto/tugboat-flutter`, tag pattern
`v{{version}}`, and both `push` and `workflow_dispatch` events. Hosts should
depend on the hosted packages, not a GitHub git dependency.

## Android AAR (`capture-runtime`)

Tag `capture-runtime-v<version>` publishes `com.gettugboat.sdk:capture-runtime`
from `platforms/android`. Running the workflow on `main` creates that tag and
dispatches `publish-android.yml` on it (same pattern as pub.dev).

### GitHub Packages (default)

No extra secrets. The publish job uploads to

`https://maven.pkg.github.com/blendto/tugboat-mobile-sdk`

After the first successful publish, open the package on GitHub and set
visibility to **public** if native Android hosts should resolve it with only
a token. GitHub Packages still requires credentials for downloads.

The Blend org must allow GitHub Actions to create packages for this
repository (`packages: write` is already on the workflow).

Consumers need a GitHub token even for a public package:

```kotlin
repositories {
    maven {
        url = uri("https://maven.pkg.github.com/blendto/tugboat-mobile-sdk")
        credentials {
            username = providers.gradleProperty("gpr.user").orElse(System.getenv("GITHUB_ACTOR")).get()
            password = providers.gradleProperty("gpr.key").orElse(System.getenv("GITHUB_TOKEN")).get()
        }
    }
}
dependencies {
    implementation("com.gettugboat.sdk:capture-runtime:0.1.0")
}
```

The Flutter plugin depends on Maven Central
`com.gettugboat.sdk:capture-runtime:0.1.0`. Do not point it at GitHub
Packages; pub.dev hosts cannot supply GitHub credentials. iOS native capture
compiles the vendored Apple capture runtime and requires iOS 15.

### Sequence for a new AAR

1. Runtime PR: bump `VERSION_NAME` (for example `0.1.1`) and merge. Release it
   with tag `capture-runtime-v0.1.1`, then wait until `publish-android.yml`
   has put that version on Maven Central (repo1 POM returns 200).
2. Flutter PR: pin
   `implementation("com.gettugboat.sdk:capture-runtime:<that version>")`,
   bump `tugboat` / `tugboat_dio`, and merge. Release it with tag
   `v<version>` to publish to pub.dev.

Do not merge a Flutter pin for a version that is not on repo1 yet. After a
`capture-runtime-v*` tag publish, `publish-android.yml` waits for repo1 and
opens `chore/pin-capture-runtime-<version>` when the plugin still lags. That
job is a no-op if the pin already matches `VERSION_NAME` or the branch/PR
already exists. Recovery: re-run **Publish Android runtime** on the tag.
The repository must allow GitHub Actions to create pull requests.

### Maven Central (public hosts)

Required before the Flutter plugin can depend on the AAR from pub.dev.

1. Create a Central Portal account at [central.sonatype.com](https://central.sonatype.com/).
2. Verify namespace `com.gettugboat` with a DNS TXT record on
   [gettugboat.com](https://gettugboat.com). That namespace covers
   `com.gettugboat.sdk`.
3. Generate a user token and a signing GPG key.
4. Add repository secrets:
   - `MAVEN_CENTRAL_USERNAME`
   - `MAVEN_CENTRAL_PASSWORD`
   - `MAVEN_GPG_KEY` (ASCII-armored private key)
   - `MAVEN_GPG_PASSPHRASE`
5. Re-run `publish-android.yml` on tag `capture-runtime-v0.1.0` (or release
   a new version). The job skips GitHub Packages if that version already exists
   and publishes Central when the secrets are present.

## Apple capture runtime (`TugboatCaptureRuntime`)

CocoaPods trunk is read-only from December 2, 2026: `0.2.0` is the last
`TugboatCaptureRuntime` on trunk and `publish-apple.yml` is gone. Nothing
publishes the runtime on its own any more. Every SDK compiles it from source:

- Flutter: `sdks/flutter/packages/tugboat/ios/tugboat/Sources`, a committed copy
  made by `tool/ci/vendor-flutter-ios.sh`, built by the plugin's
  `Package.swift` (Swift Package Manager, Flutter's default from 3.44) or its
  podspec (CocoaPods). `version-bump-check.yml` fails when the copy is stale.
- React Native: `sdks/react-native/scripts/vendor-ios.sh` at `npm pack`.
- Native: the root `Package.swift`.

### Sequence for a runtime change

1. Change `platforms/apple` (or `core/image-processing`), run
   `bash tool/ci/vendor-flutter-ios.sh`, bump `tugboat` / `tugboat_dio` /
   `tugboat_http` with changelog entries, and merge.
2. Release Flutter with tag `v<version>`.

## After native gates pass

1. Confirm `capture-runtime` `0.1.0` is on Maven Central (done for 0.8.14).
2. Point the Flutter Android plugin at the published coordinate (done in 0.8.14).
3. Publish Apple `TugboatCaptureRuntime` `0.1.0` to CocoaPods (0.8.15) and keep
   native capture opt-in until gates pass, then consider making it the default.
4. Bump Flutter to `0.9.0` when native capture becomes the default.
5. Tag `v0.9.0` (same pattern as 0.8.x) so GitHub Actions publishes the pub packages.
