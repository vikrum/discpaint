#!/usr/bin/env bash
# Build the read-only drive diagnostics into ./bin. probe links the SCSI layer vendored from HoloDisc (vendor/, Apache-2.0).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="$HERE/vendor"
mkdir -p "$HERE/bin"
clang -O1 -Wall -I"$S" "$HERE/probe.c" "$S/holodisc_scsi.c" -framework IOKit -framework CoreFoundation -o "$HERE/bin/probe"
clang -O1 -Wall -Wno-deprecated-declarations "$HERE/usbpower.c" -framework IOKit -framework CoreFoundation -o "$HERE/bin/usbpower"
echo "built: $(ls "$HERE/bin" | tr '\n' ' ')"
