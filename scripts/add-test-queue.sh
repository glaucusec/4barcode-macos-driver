#!/bin/zsh
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run with sudo: sudo ./scripts/add-test-queue.sh" >&2
  exit 1
fi

queue_name="4BARCODE_4B_2054N_Open"
ppd_path="/Library/Printers/PPDs/Contents/Resources/4B-2054N-open.ppd"
filter_path="/usr/libexec/cups/filter/rasterto4barcode-tspl"

[[ -f "$ppd_path" ]] || { echo "Install the driver first: sudo ./scripts/install.sh" >&2; exit 1; }
[[ -x "$filter_path" ]] || { echo "Native filter is not installed at $filter_path" >&2; exit 1; }

device_uri="$(lpinfo -v | awk '$1 == "direct" && $2 ~ /^usb:\/\/4BARCODE\/4B-2054N/ { print $2; exit }')"
if [[ -z "$device_uri" ]]; then
  echo "4B-2054N was not found over USB. Check its power and cable." >&2
  exit 1
fi

lpadmin -p "$queue_name" -E -v "$device_uri" -P "$ppd_path"
cupsenable "$queue_name"
cupsaccept "$queue_name"

echo "Created side-by-side queue: $queue_name"
echo "The existing printer queue was not changed."
echo "Print one test label to '$queue_name' before using it for production."
