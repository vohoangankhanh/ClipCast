#!/bin/zsh
set -euo pipefail

REPO="${CLIPCAST_REPO:-vohoangankhanh/ClipCast}"
APP_DEST="/Applications/ClipCast.app"
NO_OPEN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-open) NO_OPEN=1; shift ;;
    --dest) APP_DEST="$2"; shift 2 ;;
    *) shift ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "ClipCast only supports macOS." >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

BASE_URL="https://github.com/${REPO}/releases/latest/download"
echo "Fetching latest release checksums from ${REPO}..."
curl -fsSL -o "$TMP_DIR/SHA256SUMS.txt" "${BASE_URL}/SHA256SUMS.txt"

ZIP_LINE="$(grep 'universal\.zip$' "$TMP_DIR/SHA256SUMS.txt" | head -n 1)"
if [[ -z "$ZIP_LINE" ]]; then
  echo "Could not find universal zip entry in SHA256SUMS.txt" >&2
  exit 1
fi

EXPECTED_SHA="$(echo "$ZIP_LINE" | awk '{print $1}')"
ZIP_NAME="$(echo "$ZIP_LINE" | awk '{print $2}')"

echo "Downloading ${ZIP_NAME}..."
curl -fsSL -o "$TMP_DIR/$ZIP_NAME" "${BASE_URL}/${ZIP_NAME}"

ACTUAL_SHA="$(shasum -a 256 "$TMP_DIR/$ZIP_NAME" | awk '{print $1}')"
if [[ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]]; then
  echo "SHA256 mismatch! Expected ${EXPECTED_SHA}, got ${ACTUAL_SHA}" >&2
  exit 1
fi
echo "SHA256 verified (${ACTUAL_SHA})."

mkdir -p "$TMP_DIR/extracted"
ditto -xk "$TMP_DIR/$ZIP_NAME" "$TMP_DIR/extracted"

if [[ ! -d "$TMP_DIR/extracted/ClipCast.app" ]]; then
  echo "ClipCast.app missing in downloaded archive." >&2
  exit 1
fi

if [[ "$APP_DEST" == "/Applications/ClipCast.app" ]]; then
  pkill -x ClipCast >/dev/null 2>&1 || true
fi
mkdir -p "$(dirname "$APP_DEST")"
rm -rf "$APP_DEST"
ditto "$TMP_DIR/extracted/ClipCast.app" "$APP_DEST"
xattr -dr com.apple.quarantine "$APP_DEST" >/dev/null 2>&1 || true
codesign --verify --deep --strict "$APP_DEST"

echo "Installed ClipCast to ${APP_DEST}"
if [[ "$NO_OPEN" -eq 0 ]]; then
  open -a "$APP_DEST"
  echo "Launched ClipCast. Grant Accessibility permission in System Settings -> Privacy & Security -> Accessibility for auto-paste and Cmd+Space -> Cmd+4."
fi
