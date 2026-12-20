#!/usr/bin/env bash
# Run Pulse headless in a container and mirror it, live and clickable, into a
# browser. This is the way to use it on Linux, where Lynxtron has no windows.
#
#   scripts/headless/live.sh <lynxtron-runtime-dir>
#
# <lynxtron-runtime-dir> is the same unpacked Linux "devtool" runtime run.sh
# takes. Environment: PULSE_DEMO=1 for the made-up machine, LIVE_PORT (8787),
# PULSE_SCALE (1; 2 is sharper and about twice the CPU, since without a GPU
# every pixel is drawn in software), MISO_BUNDLE. Stop it with Ctrl-C or
# `docker stop pulse-live`.
#
# The container shares the host's process and network namespaces, so Pulse
# shows (and, when you confirm, can end) this machine's real processes.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
runtime=$(readlink -f "${1:?usage: live.sh <lynxtron-runtime-dir>}")
bundle=$(readlink -f "${MISO_BUNDLE:-$root/result/main.lynx.bundle}")
image=pulse-headless:24.04
token=$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')

docker image inspect "$image" >/dev/null 2>&1 || docker build -q -t "$image" "$here"

exec docker run --rm --init --name pulse-live --network host --pid host \
  --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$runtime:/rt:ro" -v "$root/desktop:/app/desktop:ro" -v "$here:/app/scripts/headless:ro" \
  -v "$bundle:/app/main.lynx.bundle:ro" \
  -e MISO_BUNDLE=/app/main.lynx.bundle -e "PULSE_DEMO=${PULSE_DEMO:-0}" \
  -e "LIVE_PORT=${LIVE_PORT:-8787}" -e "LIVE_TOKEN=$token" -e "PULSE_SCALE=${PULSE_SCALE:-1}" \
  "$image" /rt/lynxtron /app/scripts/headless/live.js
