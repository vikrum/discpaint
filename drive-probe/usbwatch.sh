#!/bin/zsh
# Watch USB attach/detach for N seconds: ioreg device-list diffs + kernel USB log lines.
OUT=${1:-/dev/stdout}; SECS=${2:-300}
/usr/bin/log stream --style compact --predicate 'process == "kernel" AND (eventMessage CONTAINS[c] "usb" OR eventMessage CONTAINS[c] "port" OR eventMessage CONTAINS[c] "MassStorage")' >> $OUT.kernel 2>&1 &
LP=$!
prev=""
end=$((SECONDS+SECS))
while (( SECONDS < end )); do
  cur=$(ioreg -p IOUSB -w0 | grep -oE '\+-o [^<]+<class IOUSBHostDevice' | sed 's/<class IOUSBHostDevice//' | sort)
  if [[ "$cur" != "$prev" ]]; then
    echo "=== $(date +%T)" >> $OUT
    diff <(echo "$prev") <(echo "$cur") | grep '^[<>]' >> $OUT
    prev="$cur"
  fi
  sleep 0.5
done
kill $LP 2>/dev/null
echo "=== done $(date +%T)" >> $OUT
