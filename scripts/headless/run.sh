#!/usr/bin/env bash
# Run Pulse headless in a container and save a screenshot.
#
#   scripts/headless/run.sh <lynxtron-runtime-dir> [out.png]
#
# <lynxtron-runtime-dir> is an unpacked Linux "devtool" runtime, e.g.
# lynxtron-v0.0.34-linux-x64-devtool.zip from
# https://github.com/lynx-family/lynxtron/releases (the npm package does not
# ship Linux builds). Environment: PULSE_DEMO (default 1), SHOT_SETTLE_MS,
# SHOT_COMMANDS, SHOT_TAPS, SHOT_TRACE, MISO_BUNDLE (default ./result/main.lynx.bundle).
#
# Why a container: Lynxtron on Linux is headless-only, and its prebuilt binary
# expects an FHS distro. Ubuntu 24.04 with the packages in the Dockerfile works.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
runtime=$(readlink -f "${1:?usage: run.sh <lynxtron-runtime-dir> [out.png]}")
out=$(readlink -f "${2:-$root/pulse.png}")
bundle=$(readlink -f "${MISO_BUNDLE:-$root/result/main.lynx.bundle}")
image=pulse-headless:24.04

docker image inspect "$image" >/dev/null 2>&1 || docker build -q -t "$image" "$here"
mkdir -p "$(dirname "$out")"

docker run --rm --init --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$runtime:/rt:ro" -v "$root/desktop:/app/desktop:ro" -v "$here:/app/scripts/headless:ro" \
  -v "$bundle:/app/main.lynx.bundle:ro" -v "$(dirname "$out"):/out" \
  -e MISO_BUNDLE=/app/main.lynx.bundle -e "SHOT_OUT=/out/$(basename "$out")" \
  -e "PULSE_DEMO=${PULSE_DEMO:-1}" -e "SHOT_SETTLE_MS=${SHOT_SETTLE_MS:-3000}" -e "SHOT_COMMANDS=${SHOT_COMMANDS:-}" -e "SHOT_TRACE=${SHOT_TRACE:-}" -e "SHOT_TAPS=${SHOT_TAPS:-}" \
  "$image" timeout -s KILL 90 /rt/lynxtron /app/scripts/headless
