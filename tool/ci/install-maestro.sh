#!/usr/bin/env bash
# BLE-697: installs a PINNED Maestro CLI for CI (never run this on a developer machine by accident:
# it needs CI=true or --force). Downloads the release zip, checks its SHA-256, unpacks it into
# $MAESTRO_HOME (default $HOME/.maestro-cli) and adds its bin/ to $GITHUB_PATH when set.
# To upgrade: change VERSION and SHA256 together (checksums_sha256.txt of the release, or the
# asset digest from `gh api repos/mobile-dev-inc/maestro/releases/tags/cli-<version>`).
# Maestro needs Java 17 or newer on PATH (the workflow sets it up).
set -euo pipefail

VERSION="2.13.0"
SHA256="ccc536679ed35e3a84b7e9e5c364f2371204c291fb331fec8c00e3e496dda5ff"

if [ "${1:-}" = "--print-version" ]; then echo "$VERSION"; exit 0; fi
if [ "${CI:-}" != "true" ] && [ "${1:-}" != "--force" ]; then
  echo "refusing to install outside CI; pass --force to do it anyway" >&2
  exit 2
fi

home="${MAESTRO_HOME:-$HOME/.maestro-cli}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
url="https://github.com/mobile-dev-inc/maestro/releases/download/cli-$VERSION/maestro.zip"
curl --fail --silent --show-error --location --retry 3 --output "$tmp/maestro.zip" "$url"
actual="$(shasum -a 256 "$tmp/maestro.zip" | awk '{print $1}')"
if [ "$actual" != "$SHA256" ]; then
  echo "error: maestro.zip checksum $actual does not match the pinned $SHA256" >&2
  exit 1
fi
rm -rf "$home"
mkdir -p "$home"
unzip -q "$tmp/maestro.zip" -d "$tmp/unzipped"
# The zip holds one top-level `maestro/` folder with bin/ and lib/.
mv "$tmp"/unzipped/maestro/* "$home"/
[ -x "$home/bin/maestro" ] || { echo "error: $home/bin/maestro missing after unpack" >&2; exit 1; }
[ -z "${GITHUB_PATH:-}" ] || echo "$home/bin" >> "$GITHUB_PATH"
export PATH="$home/bin:$PATH"
maestro --version
