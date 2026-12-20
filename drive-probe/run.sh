#!/usr/bin/env bash
# Usage: ./run.sh probe | ./run.sh usbpower
# Read-only: probe sends only inquiry/sense/read-structure commands; nothing here writes or calibrates a disc.
# Builds on first use. Quit any burning app first: probe needs exclusive access to the drive.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -x "$HERE/bin/probe" ] || "$HERE/build.sh" >/dev/null
tool="${1:-}"; shift || true
case "$tool" in
  probe|usbpower) exec "$HERE/bin/$tool" "$@" ;;
  *) sed -n 2,4p "$0"; exit 2 ;;
esac
