#!/bin/zsh
# Log USB-C port plug detection (ConnectionActive/TransportsActive) and USB device attach/detach changes.
SECS=${1:-600}; end=$((SECONDS+SECS)); prev=""
while (( SECONDS < end )); do
  cur=""
  for p in 1 2 3; do
    cur+="Port-USB-C@$p $(ioreg -r -n "Port-USB-C@$p" -l -w0 | grep -E '"(ConnectionActive|TransportsActive)"' | head -2 | sed 's/.*"\(.*\)" = /\1=/' | tr '\n' ' ')"$'\n'
  done
  cur+=$(ioreg -p IOUSB -w0 | grep -oE '\+-o [^<]+<class IOUSBHostDevice' | sed 's/<class IOUSBHostDevice//;s/^ *+-o /  usb: /' | sort)
  if [[ "$cur" != "$prev" ]]; then echo "=== $(date +%T)"; diff <(echo "$prev") <(echo "$cur") | grep '^[<>]'; prev="$cur"; fi
  sleep 0.5
done
echo "=== done $(date +%T)"
