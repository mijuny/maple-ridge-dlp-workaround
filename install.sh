#!/bin/bash
# Install the udev rule and helper. Then mask DLP on matching devices
# that are already present.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
command -v setpci >/dev/null || { echo "setpci not found (install pciutils)" >&2; exit 1; }
cd "$(dirname "$0")"
install -m 755 maple-ridge-mask-dlp /usr/local/sbin/maple-ridge-mask-dlp
install -m 644 91-maple-ridge-mask-dlp.rules /etc/udev/rules.d/91-maple-ridge-mask-dlp.rules
udevadm control --reload
udevadm trigger --settle --action=add --subsystem-match=pci \
  --attr-match=vendor=0x8086 --attr-match=device=0x1136
./tools/check.sh
