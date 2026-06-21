#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GHOSTTY_SHA="${GHOSTTY_SHA:-05c3e2908f95892b180c3e5d770abe7a88b42c42}"
EXPECTED_SHA256="${EXPECTED_SHA256:-c3ccc2da6efd4050490c97e759874b0e86cd972176b2772cc8d58e00e9378a78}"
BUILD_FLAVOR="${GHOSTTYKIT_BUILD_FLAVOR:-crashsubdir-cmux-crash-v1}"
TAG="${GHOSTTYKIT_RELEASE_TAG:-xcframework-${GHOSTTY_SHA}-${BUILD_FLAVOR}}"
ARCHIVE_NAME="${GHOSTTYKIT_ARCHIVE_NAME:-GhosttyKit.xcframework.tar.gz}"
URL="${GHOSTTYKIT_URL:-https://github.com/manaflow-ai/ghostty/releases/download/${TAG}/${ARCHIVE_NAME}}"
OUTPUT_DIR="${GHOSTTYKIT_OUTPUT_DIR:-${ROOT_DIR}/Vendor/GhosttyKit.xcframework}"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agentic-ghosttykit.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

ARCHIVE_PATH="${TMP_DIR}/${ARCHIVE_NAME}"
EXTRACT_DIR="${TMP_DIR}/extract"
mkdir -p "$EXTRACT_DIR" "$(dirname "$OUTPUT_DIR")"

curl --fail --show-error --location \
  --connect-timeout 10 \
  --max-time 300 \
  --retry 5 \
  --retry-all-errors \
  -o "$ARCHIVE_PATH" \
  "$URL"

ACTUAL_SHA256="$(shasum -a 256 "$ARCHIVE_PATH" | awk '{print $1}')"
if [ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]; then
  echo "GhosttyKit checksum mismatch" >&2
  echo "Expected: $EXPECTED_SHA256" >&2
  echo "Actual:   $ACTUAL_SHA256" >&2
  exit 1
fi

tar --no-same-owner -xzf "$ARCHIVE_PATH" -C "$EXTRACT_DIR"
rm -rf "$OUTPUT_DIR"
mv "$EXTRACT_DIR/GhosttyKit.xcframework" "$OUTPUT_DIR"
echo "Installed $OUTPUT_DIR"
