#!/usr/bin/env bash
#
# Cloud Agent install script for google-maps-scraper.
#
# Prepares a checked-out working copy so the CLI, Web UI and REST API can run:
#   1. system libraries required by the headless Chromium that Playwright drives
#   2. Go module cache + a built binary
#   3. the pinned playwright-go driver (assembled from the official npm package,
#      because the driver bundle for this version is no longer served by the
#      legacy Playwright CDN the Go loader targets) + the Chromium browser
#
# The script is idempotent: it can be re-run safely against a warm cache.
set -euo pipefail

# Keep this in sync with the playwright-community/playwright-go pin in go.mod
# (playwright-go vX.YY0Z.W ships the "X.YY.Z" Playwright driver).
PW_VERSION="1.57.0"

echo "==> [1/5] Installing system libraries for headless Chromium"
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends \
  ca-certificates \
  libnss3 libnspr4 \
  libatk1.0-0 libatk-bridge2.0-0 libatspi2.0-0 \
  libcups2 libdrm2 libdbus-1-3 libxkbcommon0 \
  libx11-6 libxcomposite1 libxdamage1 libxext6 libxfixes3 libxrandr2 \
  libgbm1 libpango-1.0-0 libcairo2 libasound2t64 \
  fonts-liberation

echo "==> [2/5] Downloading Go modules"
go mod download

echo "==> [3/5] Building the google-maps-scraper binary"
CGO_ENABLED=0 go build -o bin/google-maps-scraper .

echo "==> [4/5] Assembling the pinned Playwright driver (${PW_VERSION})"
# Resolve a stable node binary. Prefer the nvm-managed node (lives under $HOME,
# so the path survives into environment builds) and fall back to whatever is on
# PATH.
NODE_BIN="$(ls -d "$HOME"/.nvm/versions/node/*/bin/node 2>/dev/null | sort -V | tail -1 || true)"
if [ -z "${NODE_BIN}" ] || [ ! -x "${NODE_BIN}" ]; then
  NODE_BIN="$(readlink -f "$(command -v node)" 2>/dev/null || command -v node)"
fi
if [ -z "${NODE_BIN}" ] || [ ! -x "${NODE_BIN}" ]; then
  echo "ERROR: could not locate a node executable required by the Playwright driver" >&2
  exit 1
fi
echo "    using node: ${NODE_BIN}"

# playwright-go expects a driver directory containing package/cli.js and a node
# executable (see PlaywrightDriver in run.go). The default location for the
# pinned version is ~/.cache/ms-playwright-go/<version>, so nothing extra needs
# to be set at runtime.
DRV="${HOME}/.cache/ms-playwright-go/${PW_VERSION}"
mkdir -p "${DRV}"
(
  cd "${DRV}"
  [ -f package.json ] || echo '{"name":"pw-driver","private":true}' > package.json
  npm install --no-audit --no-fund --silent \
    "playwright@${PW_VERSION}" "playwright-core@${PW_VERSION}"
)
ln -sfn node_modules/playwright "${DRV}/package"
ln -sfn "${NODE_BIN}" "${DRV}/node"

# Sanity check: the Go loader validates the driver by running `cli.js --version`
# and matching the pinned version string.
"${DRV}/node" "${DRV}/package/cli.js" --version

echo "==> [5/5] Installing the Chromium browser"
# The node driver downloads browsers from the current Playwright CDN into the
# default browser cache (~/.cache/ms-playwright); this is a no-op when warm.
"${DRV}/node" "${DRV}/package/cli.js" install chromium

echo "==> Install complete."
