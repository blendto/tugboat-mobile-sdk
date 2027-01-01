---
name: tugboat-exploration-build
description: Set up an app's Tugboat exploration build and the CI job that uploads it. Covers turning on exploration mode in the app, choosing the build variant, signing and code chains, and registering every default-branch APK or IPA with Tugboat through a build upload key, for any framework and any CI. Use when an app needs an exploration build, or its builds need to reach Tugboat.
---

# Tugboat exploration build

Tugboat's explorer installs the newest build registered for an app, launches it
in **exploration mode**, and drives it. This skill makes that build exist: the
app turns on exploration mode when the explorer asks, CI builds a variant the
explorer can drive, and every default-branch build registers its binary with
Tugboat.

Step 2 needs the Tugboat SDK in the app (for Flutter, the
`tugboat-integrate-flutter` skill adds it). The upload, steps 3–8, works for any
app and framework.

The upload itself is [`scripts/tugboat-upload.sh`](scripts/tugboat-upload.sh):
presign → PUT → complete on `https://api.gettugboat.com/v1/builds/*`, reading
version and build from the binary. Run it with `--help` for flags. Your job is
the judgement around it: which build, which key and app id, which branch, and
where in the pipeline.

Work in the app's own conventions: read its `AGENTS.md` / `CLAUDE.md`, and run
its lints and checks.

## The upload contract

- **Key.** An org **build upload key**, `tbu_…`, sent as `Authorization: Bearer`. An org admin or owner creates it on the Tugboat console's **Apps** page (Customise › Apps, https://console.gettugboat.com/settings/apps), and the raw key is shown once. It belongs to the org, not the person who made it. It is a different key from the in-app collector key, which belongs in the build, never in the upload. Store it as `TUGBOAT_BUILD_UPLOAD_KEY` in the CI's secret store.
- **App id.** Tugboat's own app id (`app_…`, listed on Apps), not the package name or bundle id. Pass `--app-id` once per app the binary serves (up to 50).
- **Slot.** One binary per app + platform + `versionName` + `buildNumber`. A second upload to the same slot replaces the first, silently.
- **Values match the binary.** Let the script read version and build from the APK/IPA; pass flags only to override.
- **Binary.** Android: an APK (an `.aab` needs `bundletool build-apks --mode=universal` first). iOS: an IPA. The iOS path has not been exercised in a real pipeline: confirm with Tugboat which export method (development / ad-hoc / enterprise) its devices can install before relying on it.

## Steps

### 1. Survey

Find the app's platforms, framework, Tugboat SDK and version, build commands,
CI system, and default branch. Read the existing CI config and any release
workflow; the release build usually already solves signing and env setup you
can reuse. Find where the app builds its Tugboat config.

Done when you can name, per platform, the command that produces the binary, the
path it lands at ([`references/frameworks.md`](references/frameworks.md) has
the usual paths), and the file and line where the Tugboat config is built.

### 2. Turn on exploration mode

The explorer asks for exploration mode at launch. The app has to honour it, on
the launch the explorer makes, with the config it actually mounts.

- **Flutter** (`tugboat` 0.10.5+). The explorer sets Android Intent extras
  (`tugboat_emit_scene_inventory`, `tugboat_accept_action_context`,
  `tugboat_automation_run_id`), iOS environment variables
  (`TUGBOAT_EMIT_SCENE_INVENTORY`, …) or iOS launch arguments
  (`--tugboat-emit-scene-inventory`, …); the SDK README's "Device Farm launch
  options" has the full table. After `WidgetsFlutterBinding.ensureInitialized()`
  and before wrapping the app, pass the config through
  `await baseConfig.withDeviceFarmOverrides()` and mount the config it
  returns. It turns capture on when either evidence flag is set and ORs in
  `emitSceneInventory` and `acceptActionContext`. When the app builds its
  config by hand from `TugboatLaunchOptions.fromPlatform()` instead, check it
  sets `enabled: enabled || launch.captureRequested` and passes both flags
  through. From `tugboat` 0.12.20, `TugboatReplay.wrapApp` applies the same
  launch inputs itself in a debug or profile build (never in release), so an
  app on 0.12.20+ that mounts Tugboat through `wrapApp` needs no override
  call; one it already has stays harmless. Check the app does reach `wrapApp`
  on that launch.
- **The recording gate.** Trace the app's own gate around Tugboat (consent,
  sampling, a feature flag, a missing collector token, a `deactivate()` call)
  and make sure an exploration launch still mounts Tugboat with that config and
  stays active. A gate that skips the wrapper or deactivates on that launch
  leaves exploration mode with nothing to record.
- **Native Android** (`tugboat-android`). The launch extras only log; they turn
  nothing on. Exploration mode follows `TugboatConfig(emitSceneInventory = true)`,
  so set it in the exploration variant's config, behind the same switch as
  step 3's test hooks. Whether Tugboat's explorer reads native Android evidence
  yet is unconfirmed: tell the user to check with Tugboat.
- **React Native, Swift, and apps without the SDK.** No documented exploration
  launch inputs. Tell the user exploration mode isn't wired for that platform,
  and carry on with steps 3–8 so its builds still reach Tugboat.

Add one non-release log line the check can read: about ten seconds after
launch, print the mounted config's `emitSceneInventory` with the SDK's health
(Flutter: `TugboatReplay.health.toJson()`; native Android:
`Tugboat.lifecycleState`), e.g.
`TUGBOAT_HEALTH {emitSceneInventory: true, lifecycle: active, captureSessionId: …}`.
The SDK's own `TUGBOAT_LAUNCH` line only echoes the launch inputs, so it can't
show what the app did with them.

The **exploration-mode check**: cold-start the app with the flag (Android:
`adb shell am start -S -n <package>/<activity> -e tugboat_emit_scene_inventory 1`,
where `-S` force-stops first because a warm app never re-reads its launch
intent; iOS: launch with `--tugboat-emit-scene-inventory`), then read the device
log. It passes when that line shows `emitSceneInventory` true, lifecycle
`active` and a `captureSessionId`.

Done when the check passes on a local build, and the same build launched
without the flag behaves as before.

### 3. Pick the build

Decide with the user, per platform:

- **Variant.** One the explorer can drive. Use a non-release build (Flutter:
  `--profile`) unless the user has a reason for release: test hooks, debug
  switches and code chains all stay out of release builds. When the app has
  test switches (a test billing store, a sign-in bypass, seeded data), keep
  them behind one compile-time flag that also requires non-release, e.g.
  `const bool.fromEnvironment('MYAPP_AUTOMATION_BUILD') && !kReleaseMode`
  set with `--dart-define=MYAPP_AUTOMATION_BUILD=true`.
- **Code chains** (Flutter, `tugboat` 0.12.17+, first published as 0.12.20;
  skip this when the app's resolved `tugboat` is older). Add
  `--dart-define=TUGBOAT_CODE_ROOT="$PWD/lib/"` (an absolute path to the app's
  `lib/`, run from the app root; Windows runners can't supply one) so taps and
  scene inventory carry `codeChain`: where in the app's code each control was
  created. It needs widget creation tracking, which `flutter build apk` keeps
  in profile. `flutter build ios` and `flutter build ipa` drop it, so iOS
  binaries built that way record no code chains; tell the user rather than
  work around it. Without the define, exploration mode logs one line saying
  so.
- **Signing.** A key the app's auth providers accept. A fresh CI debug key
  breaks Google Sign-In and other SHA-1-pinned logins; reuse the
  release/upload keystore when sign-in matters.
- **Backend and analytics.** Which environment exploration traffic hits, and
  how to keep it out of real-user metrics.

Done when each platform has a concrete build command the user has agreed to.

### 4. Get the key and app ids

Ask the user (an org admin) to create a build upload key on Apps (Customise › Apps) and add
it to the CI's secret store as `TUGBOAT_BUILD_UPLOAD_KEY`, and to read you each
app's `app_…` id from the same page. You can't read the secret back.

Done when the secret exists and you have one app id per platform.

### 5. Guard the slot

Upload only from the default branch, gated inside the job (not only by the
trigger), because a feature branch at the same version would overwrite the
default branch's build. Check the event too, not only the branch: some PR
triggers (GitHub's `pull_request_target`) report the base branch, which lets a
fork PR pass a branch-only gate with the secret in scope. Name anything else
that registers the same app at the same version (another workflow, a manual
upload) and make sure it can't. If CI
cancels superseded runs, a rapid run of merges cancels earlier uploads; the
last one wins, which is usually what you want.

Done when the job exits early on any other branch and the user has confirmed
nothing else writes the slot.

### 6. Wire it

Copy `scripts/tugboat-upload.sh` into the repo (e.g. `ci/tugboat-upload.sh`) so
CI never depends on this machine. Add the agreed build command, then a step
that runs the script with `--file <binary> --app-id <app_…>` and the key from
the secret store, on a runner with `curl` 7.76+ and `jq` 1.5+, plus `aapt2`
(Android SDK build-tools) or `unzip` + `python3` (iOS) when the script reads
values from the binary. Per-CI snippets for the secret, the branch gate, and the
step: [`references/ci.md`](references/ci.md). Keep the built binary as a CI
artifact too, so a failed upload can be retried without rebuilding.

Done when the pipeline config has the exploration build, the gated upload
step, and the kept artifact, and the CI's own linter (if any) passes.

### 7. Dry-run

Build the binary with the agreed command, locally or in a branch run, and run
the script with `--dry-run --app-id <app_…>` on it. Then install that binary and
run step 2's exploration-mode check on it, where step 2 wired one.

Done when the printed package, `versionName` and `buildNumber` match what the
user expects, and the installed binary passes the exploration-mode check.

### 8. Prove it

Merge, let the default-branch pipeline run, and read the upload step's log.

Done when it prints
`s3Key=exploration-apps/<platform>/<app_…>/<version>/<build>/...`
(`apps-<hex>` in place of the app id when one binary serves several) for the
version and build you just shipped. On failure the script prints the server's
code:

| Status | Code | Meaning |
|---|---|---|
| 401 | | Key missing, unknown, deleted, or not a build upload key |
| 403 | `app_not_in_org` | An id outside the key's org; usually a package name sent as the id |
| 400 | `app_not_registered` | An app of the other platform |
| 400 | `exploration_app_invalid` | Malformed body: no ids, more than 50, a value over 128 characters |
| 400 | `exploration_app_upload_missing` | `complete-upload` before the PUT landed |
| 400 | `exploration_app_upload_size` | The stored object's size differs from `bytes` |
| 413 | `body_too_large` | A request body over 64 KB |

## Report

Tell the user, per platform: the build command, the CI file and step you
added, the app ids used, what gates the slot, and the step-7 and step-8
evidence (or which step you stopped at and why). List what they still have to
do themselves, such as creating the key or merging.
