#!/bin/bash
# Remove the rule and helper, and clear the mask on the running system.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
rm -f /etc/udev/rules.d/91-maple-ridge-mask-dlp.rules /usr/local/sbin/maple-ridge-mask-dlp
udevadm control --reload
for d in $(lspci -Dn -d 8086:1136 | cut -d' ' -f1); do
  t=$(setpci -s "$d" CAP_EXP+2.w 2>/dev/null) || continue
  [ $(( (0x${t:-0} >> 4) & 0xf )) -eq 5 ] || continue
  setpci -s "$d" ECAP_AER+8.l=00000000:00000010 && echo "$d: DLP unmasked"
done
echo "Removed."
