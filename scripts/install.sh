#!/usr/bin/env bash
# Installs the scanner with the official installer of the release host. The installer verifies the Ed25519 signature
# of the release manifest with the publisher key it carries, then the archive checksum, and runs `sourcemark doctor`.
# A version restored from the actions cache is kept by the installer (nothing is downloaded) and checked with doctor.
set -euo pipefail

: "${SM_VERSION:?}" "${SM_BASE_URL:?}" "${SM_INSTALL_DIR:?}" "${SM_BIN_DIR:?}"
base_url=${SM_BASE_URL%/}
installer=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/sourcemark-install.XXXXXX")
trap 'rm -f "$installer"' EXIT

if [ -d "$SM_INSTALL_DIR" ] && [ ! -x "$SM_INSTALL_DIR/sourcemark" ]; then
  echo "Cached folder $SM_INSTALL_DIR holds no scanner; reinstalling."
  rm -rf "$SM_INSTALL_DIR"
fi

if [ -n "${SM_INSTALLER:-}" ]; then
  case "$SM_INSTALLER" in /*) source_installer=$SM_INSTALLER ;; *) source_installer=${GITHUB_WORKSPACE:-$PWD}/$SM_INSTALLER ;; esac
  [ -f "$source_installer" ] || { echo "::error title=Sourcemark::installer '$SM_INSTALLER' does not exist (did the job run actions/checkout?)."; exit 1; }
  cp "$source_installer" "$installer"
  echo "Using the committed installer $SM_INSTALLER."
else
  curl -fsSL --proto '=https' --retry 3 --retry-delay 2 --max-time 60 "$base_url/install.sh" -o "$installer" \
    || { echo "::error title=Sourcemark::Could not download the installer from $base_url/install.sh"; exit 1; }
fi

mkdir -p "$SM_BIN_DIR"
if ! sh "$installer" --version "$SM_VERSION" --base-url "$base_url" --dir "$SM_INSTALL_DIR" --bin-dir "$SM_BIN_DIR"; then
  echo "::error title=Sourcemark::Installing scanner $SM_VERSION failed (see the log above: download, signature, checksum or 'sourcemark doctor')."
  exit 1
fi
echo "$SM_BIN_DIR" >>"$GITHUB_PATH"
"$SM_BIN_DIR/sourcemark" --version
