#!/bin/zsh
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run with sudo: sudo ./scripts/uninstall.sh" >&2
  exit 1
fi

rm -f /usr/libexec/cups/filter/rasterto4barcode-tspl
rm -f /Library/Printers/PPDs/Contents/Resources/4B-2054N-open.ppd
rm -rf /Library/Printers/4BarcodeOpen
launchctl kickstart -k system/org.cups.cupsd
echo "Removed the community driver. Existing printer queues were left untouched."
