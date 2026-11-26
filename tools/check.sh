#!/bin/bash
# Show the DLP mask and status on every Maple Ridge upstream port.
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
n=0
for d in $(lspci -Dn -d 8086:1136 | cut -d' ' -f1); do
  t=$(setpci -s "$d" CAP_EXP+2.w 2>/dev/null) || continue
  [ $(( (0x${t:-0} >> 4) & 0xf )) -eq 5 ] || continue
  n=$((n+1))
  msk=$(setpci -s "$d" ECAP_AER+8.l)
  sta=$(setpci -s "$d" ECAP_AER+4.l)
  if [ $(( 0x$msk & 0x10 )) -ne 0 ]; then m="DLP masked"; else m="DLP NOT masked"; fi
  if [ $(( 0x$sta & 0x10 )) -ne 0 ]; then s="DLP seen since boot"; else s="no DLP seen"; fi
  echo "$d UEMsk=$msk ($m) UESta=$sta ($s)"
done
[ "$n" -gt 0 ] || echo "no 8086:1136 upstream port found"
