#!/usr/bin/env bash
# Register an APK or IPA with Tugboat so exploration installs the newest build.
# Flow: POST presign-upload -> PUT the file to the presigned URL -> POST complete-upload,
# on Tugboat's build upload API with an org build upload key (tbu_...) as the bearer.
#
# Usage:
#   TUGBOAT_BUILD_UPLOAD_KEY=tbu_... tugboat-upload.sh --file PATH --app-id app_... \
#     [--app-id app_...] [--platform android|ios] [--version-name X.Y.Z] \
#     [--build-number N] [--api-base URL] [--dry-run]
#
# --app-id is Tugboat's app id (console -> Connections), not the package name;
# repeat it to register one binary for several apps. Platform, version and build
# are read from the binary when omitted (APK: aapt2/aapt from the Android SDK
# build-tools; IPA: unzip + python3), so they always match what gets installed.
#
# Needs: bash, curl 7.76+, jq 1.5+, sha256sum or shasum. Prints the registered apps
# as JSON; the last line is `s3Key=<key>` (also appended to $GITHUB_OUTPUT).
set -euo pipefail

die() { echo "tugboat-upload: $*" >&2; exit 1; }

file="" platform="" version_name="" build_number="" dry_run=0
app_ids=()
api_base="${TUGBOAT_API_BASE:-https://api.gettugboat.com}"
# A flag's value must exist and must not be another flag.
need() { [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || die "$1 needs a value"; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --file) need "$@"; file="$2"; shift 2 ;;
    --app-id) need "$@"; app_ids+=("$2"); shift 2 ;;
    --platform) need "$@"; platform="$2"; shift 2 ;;
    --version-name) need "$@"; version_name="$2"; shift 2 ;;
    --build-number) need "$@"; build_number="$2"; shift 2 ;;
    --api-base) need "$@"; api_base="$2"; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[[ -n "$file" ]] || die "--file is required"
[[ -f "$file" ]] || die "no such file: $file"
[[ ${#app_ids[@]} -gt 0 ]] || die "--app-id is required: Tugboat's app id (app_...), from the console's Connections page"
[[ ${#app_ids[@]} -le 50 ]] || die "at most 50 --app-id values per upload"
command -v curl >/dev/null || die "curl is required"
command -v jq >/dev/null || die "jq is required"

file_lc=$(tr '[:upper:]' '[:lower:]' <<<"$file")
[[ "$file_lc" != *.aab ]] \
  || die "an .aab can't be installed on a device; build an APK (bundletool build-apks --mode=universal turns an .aab into one)"
if [[ -z "$platform" ]]; then
  case "$file_lc" in
    *.apk) platform=android ;;
    *.ipa) platform=ios ;;
    *) die "can't tell the platform from '$file'; pass --platform android|ios" ;;
  esac
fi
case "$platform" in
  android) content_type=application/vnd.android.package-archive ;;
  ios) content_type=application/octet-stream ;;
  *) die "--platform must be android or ios" ;;
esac

# --- Read version / build (and the package, for the dry-run) from the binary ---
find_aapt() {
  local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}" tool hit
  for tool in aapt2 aapt; do
    command -v "$tool" >/dev/null && { command -v "$tool"; return; }
    if [[ -n "$sdk" && -d "$sdk/build-tools" ]]; then
      hit=$(ls -d "$sdk"/build-tools/*/ 2>/dev/null | sort -V | tail -1)
      [[ -n "$hit" && -x "$hit$tool" ]] && { echo "$hit$tool"; return; }
    fi
  done
  return 1
}

package=""
# Both values given: the dry-run reads the package only if it can, as the upload would go ahead.
have_overrides=0
[[ -n "$version_name" && -n "$build_number" ]] && have_overrides=1
if [[ "$have_overrides" == 0 || "$dry_run" == 1 ]]; then
  if [[ "$platform" == android ]]; then
    if aapt=$(find_aapt); then
      if badging=$("$aapt" dump badging "$file" 2>/dev/null) \
          && line=$(grep -m1 "^package:" <<<"$badging"); then
        read_attr() { sed -n "s/.* $1='\([^']*\)'.*/\1/p" <<<"$line"; }
        package=$(read_attr name)
        : "${version_name:=$(read_attr versionName)}"
        : "${build_number:=$(read_attr versionCode)}"
      elif [[ "$have_overrides" == 0 ]]; then
        die "$aapt couldn't read a package line from $file; is it an APK?"
      fi
    elif [[ "$have_overrides" == 0 ]]; then
      die "pass --version-name and --build-number, or put aapt2 on PATH / set ANDROID_HOME so they can be read from the APK"
    fi
  else
    # Prints package, version and build, one per line; on failure, the reason instead.
    read_ipa() {
      command -v unzip >/dev/null && command -v python3 >/dev/null \
        || { echo "pass --version-name and --build-number, or install unzip + python3 so they can be read from the IPA"; return 1; }
      local listing plist_path
      # Capture the listing first: grep -m1 on a pipe would SIGPIPE unzip under pipefail.
      listing=$(unzip -Z1 "$file" 2>/dev/null) || { echo "$file isn't a readable zip; is it an IPA?"; return 1; }
      plist_path=$(grep -m1 -E '^Payload/[^/]+\.app/Info\.plist$' <<<"$listing") \
        || { echo "$file has no Payload/*.app/Info.plist; is it an IPA?"; return 1; }
      # One value per line, so an empty value can't shift the others.
      unzip -p "$file" "$plist_path" | python3 -c '
import plistlib, sys
p = plistlib.loads(sys.stdin.buffer.read())
for k in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"):
    print(str(p.get(k, "")).strip())' 2>/dev/null \
        || { echo "couldn't parse $plist_path in $file"; return 1; }
    }
    if meta=$(read_ipa); then
      # `|| true`: $(...) strips trailing newlines, so an empty last value hits EOF.
      { read -r package || true; read -r p_ver || true; read -r p_build || true; } <<<"$meta"
      : "${version_name:=$p_ver}" "${build_number:=$p_build}"
    elif [[ "$have_overrides" == 0 ]]; then
      die "$meta"
    fi
  fi
fi
[[ -n "$version_name" && -n "$build_number" ]] \
  || die "couldn't determine version / build (got '$version_name' '$build_number')"

if command -v sha256sum >/dev/null; then sha=$(sha256sum "$file" | cut -d' ' -f1)
else sha=$(shasum -a 256 "$file" | cut -d' ' -f1); fi

# App ids go through stdin, never as jq arguments, so no id can read as a jq option.
app_ids_json=$(printf '%s\n' "${app_ids[@]}" | jq -R . | jq -sc .)
body=$(jq -n \
  --arg platform "$platform" --arg versionName "$version_name" --arg buildNumber "$build_number" \
  --arg sha256 "$sha" --argjson bytes "$(wc -c < "$file" | tr -d ' ')" \
  --argjson appIds "$app_ids_json" \
  '{$platform, $appIds, $versionName, $buildNumber, $sha256, $bytes}')

if [[ "$dry_run" == 1 ]]; then
  echo "dry run: would register in $api_base (binary's package: ${package:-unknown}):"
  echo "$body"; exit 0
fi

[[ -n "${TUGBOAT_BUILD_UPLOAD_KEY:-}" ]] || die "TUGBOAT_BUILD_UPLOAD_KEY is empty"
while [[ "$api_base" == */ ]]; do api_base="${api_base%/}"; done
api="$api_base/v1/builds"

# POST JSON to the build upload API; on failure print the server's detail/code, never the key.
# The auth header is read from a file descriptor (-H @file) so the key stays out of argv / ps.
api_post() {
  local response
  if ! response=$(curl -sS --fail-with-body -X POST "$api/$1" \
      -H @<(printf 'Authorization: Bearer %s\n' "$TUGBOAT_BUILD_UPLOAD_KEY") \
      -H "Content-Type: application/json" -d "$body"); then
    die "$1 failed: $response"
  fi
  printf '%s' "$response"
}

presign=$(api_post presign-upload)
upload_url=$(jq -er .uploadUrl <<<"$presign") || die "presign-upload returned no uploadUrl: $presign"
curl -sS --globoff --fail-with-body -X PUT "$upload_url" -H "Content-Type: $content_type" \
  --upload-file "$file" >/dev/null || die "PUT to the presigned URL failed"
complete=$(api_post complete-upload)
jq -e '.apps | length > 0' <<<"$complete" >/dev/null || die "complete-upload registered no apps: $complete"

jq '[.apps[] | {id, appId, platform, versionName, buildNumber, s3Key, bytes}]' <<<"$complete"
s3_key=$(jq -r '.apps[0].s3Key' <<<"$complete")
echo "s3Key=$s3_key"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then echo "s3-key=$s3_key" >> "$GITHUB_OUTPUT"; fi
