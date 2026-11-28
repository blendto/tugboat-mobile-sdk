#!/usr/bin/env bash
# Exit 0 only if the native SDKs @tugboat-ai/react-native pins are published:
# tugboat-android and tugboat-okhttp (and the com.gettugboat.sdk artifacts they
# depend on) on Maven Central. An npm release without them cannot be installed,
# and npm never lets a version number be reused. iOS needs no registry: the npm
# package compiles the Swift host, engine and capture runtime from ios/vendor/.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root/sdks/react-native"

android_version="$(sed -nE 's/^def tugboatAndroidVersion = "([^"]+)".*/\1/p' android/build.gradle | head -1)"
okhttp_version="$(sed -nE 's/^def tugboatOkhttpVersion = "([^"]+)".*/\1/p' android/build.gradle | head -1)"
if [[ -z "$android_version" ]]; then
  echo "::error::Could not read tugboatAndroidVersion from android/build.gradle."
  exit 1
fi
if [[ -z "$okhttp_version" ]]; then
  echo "::error::Could not read tugboatOkhttpVersion from android/build.gradle."
  exit 1
fi
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

missing=0
# Checks com.gettugboat.sdk:<artifact>:<version> on Maven Central, then every
# com.gettugboat.sdk artifact its POM depends on (tugboat-android needs
# capture-runtime), so the gate cannot pass on a half-published SDK.
queue=("tugboat-android:${android_version}" "tugboat-okhttp:${okhttp_version}")
seen=" "
while ((${#queue[@]})); do
  coordinate="${queue[0]}"
  queue=("${queue[@]:1}")
  [[ "$seen" == *" ${coordinate} "* ]] && continue
  seen+="${coordinate} "
  artifact="${coordinate%%:*}"
  version="${coordinate#*:}"
  pom="https://repo1.maven.org/maven2/com/gettugboat/sdk/${artifact}/${version}/${artifact}-${version}.pom"
  code="$(curl -sS -o "$tmp" -w '%{http_code}' "$pom" || true)"
  if [[ "$code" != "200" ]]; then
    echo "::error::Maven Central does not have com.gettugboat.sdk:${artifact}:${version} (HTTP ${code})."
    missing=1
    continue
  fi
  echo "Maven Central has com.gettugboat.sdk:${artifact}:${version}."
  deps="$(python3 - "$tmp" <<'PY'
import sys
import xml.etree.ElementTree as ET

ns = {"m": "http://maven.apache.org/POM/4.0.0"}
root = ET.parse(sys.argv[1]).getroot()
for dep in root.findall("m:dependencies/m:dependency", ns):
    group = dep.findtext("m:groupId", default="", namespaces=ns).strip()
    artifact = dep.findtext("m:artifactId", default="", namespaces=ns).strip()
    version = dep.findtext("m:version", default="", namespaces=ns).strip()
    if group == "com.gettugboat.sdk" and artifact and version:
        print(f"{artifact}:{version}")
PY
)"
  for dep in $deps; do
    queue+=("$dep")
  done
done

exit "$missing"
