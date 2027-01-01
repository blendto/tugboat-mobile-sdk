# Wiring per CI

Each snippet: the secret, a default-branch gate inside the job, and the upload step. Swap `main`, the binary path, `app_YOURAPPID` (Tugboat's app id from Customise › Apps) and the script path for the project's. All assume the script is vendored at `ci/tugboat-upload.sh`.

## GitHub Actions

Secret: Settings → Secrets and variables → Actions → `TUGBOAT_BUILD_UPLOAD_KEY` (`gh secret set TUGBOAT_BUILD_UPLOAD_KEY`).

```yaml
- name: Upload to Tugboat
  if: github.event_name == 'push' && github.ref == 'refs/heads/main' # your default branch
  env:
    TUGBOAT_BUILD_UPLOAD_KEY: ${{ secrets.TUGBOAT_BUILD_UPLOAD_KEY }}
  run: bash ci/tugboat-upload.sh --file build/app/outputs/flutter-apk/app-profile.apk --app-id app_YOURAPPID
```

Keep both conditions. Under `pull_request_target`, `github.ref` is the base branch, so a ref check alone lets a fork PR run the upload with the secret in scope and overwrite the default branch's build. Never run this step on `pull_request_target`, and don't check out PR code in a job that has the secret.

`ubuntu-latest` has `curl`, `jq`, `unzip`, `python3`, and the Android SDK (`ANDROID_HOME`). The script writes `s3-key` to `$GITHUB_OUTPUT` (give the step an `id` to read it). With `concurrency: cancel-in-progress`, a newer push cancels an in-flight upload.

## GitLab CI

Secret: Settings → CI/CD → Variables, masked + protected (protected variables reach only protected branches, which doubles as the gate).

```yaml
tugboat_upload:
  stage: deploy
  needs: [build_apk]
  rules:
    - if: $CI_COMMIT_BRANCH == $CI_DEFAULT_BRANCH
  script:
    - bash ci/tugboat-upload.sh --file app-profile.apk --app-id app_YOURAPPID
```

## Codemagic

Secret: Environment variables → group (e.g. `tugboat`), marked Secure; add `groups: [tugboat]` to the workflow's `environment`.

```yaml
triggering:
  events: [push]
  branch_patterns:
    - pattern: main
scripts:
  - name: Upload to Tugboat
    script: |
      [ "$CM_BRANCH" = main ] || { echo "not main; skipping"; exit 0; }
      bash ci/tugboat-upload.sh --file build/app/outputs/flutter-apk/app-profile.apk --app-id app_YOURAPPID
```

macOS instances have `jq`; `aapt2` is under `$ANDROID_HOME/build-tools` when the Android SDK is set up.

## Bitrise

Secret: Workflow Editor → Secrets → `TUGBOAT_BUILD_UPLOAD_KEY` (leave "Expose for Pull Requests" off).

```yaml
- script@1:
    title: Upload to Tugboat
    run_if: '{{getenv "BITRISE_GIT_BRANCH" | eq "main"}}'
    inputs:
      - content: bash ci/tugboat-upload.sh --file "$BITRISE_APK_PATH" --app-id app_YOURAPPID
```

## CircleCI

Secret: a Context (e.g. `tugboat`) with an expression restriction `pipeline.git.branch == "main"`, or a project environment variable.

```yaml
workflows:
  build:
    jobs:
      - build_apk
      - tugboat_upload:
          requires: [build_apk]
          context: tugboat
          filters: { branches: { only: main } }
```

The `tugboat_upload` job attaches the workspace holding the APK and runs `[ "$CIRCLE_BRANCH" = main ] || exit 0; bash ci/tugboat-upload.sh --file <apk> --app-id <app_…>` (the filter decides scheduling; the in-job check guards the slot). `cimg/android` has the SDK; install `jq` if the image lacks it.

## Buildkite

Secret: the agent's secrets hook or a secrets plugin exporting `TUGBOAT_BUILD_UPLOAD_KEY`.

```yaml
- label: Upload to Tugboat
  if: build.branch == pipeline.default_branch && build.pull_request.id == null
  depends_on: build-apk
  command: |
    buildkite-agent artifact download "build/app/outputs/**/*.apk" .
    # Downloads keep the path they were uploaded with.
    bash ci/tugboat-upload.sh --file build/app/outputs/apk/profile/app-profile.apk --app-id app_YOURAPPID
```

## Older images

The script uses `curl --fail-with-body` (curl 7.76+: Ubuntu 22.04+, Debian 12+) and `unzip -Z1` (Info-ZIP, not BusyBox), and `jq` 1.5+. On older or Alpine images, install current `curl` and `unzip` first.

## Anything else (Jenkins, Azure Pipelines, Xcode Cloud, a shell)

The contract is the same everywhere: export `TUGBOAT_BUILD_UPLOAD_KEY` from the CI's secret store, check that the run is a push (not a pull or merge request build) and that the branch variable equals the default branch, run `bash ci/tugboat-upload.sh --file <binary> --app-id <app_…>`, and fail the job on a non-zero exit. Masking: the script never prints the key, but keep `set -x` off around it.
