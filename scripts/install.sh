#!/bin/zsh
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run with sudo: sudo ./scripts/install.sh" >&2
  exit 1
fi

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
binary="$repo_dir/build/rasterto4barcode-tspl"
utility="$repo_dir/build/4BarcodeUtility.app"
ppd="$repo_dir/resources/4B-2054N-open.ppd"
install_dir="/Library/Printers/4BarcodeOpen"
filter_path="/usr/libexec/cups/filter/rasterto4barcode-tspl"
ppd_path="/Library/Printers/PPDs/Contents/Resources/4B-2054N-open.ppd"
queue_name="4BARCODE_4B_2054N_Open"

[[ -x "$binary" ]] || { echo "Build first with: make" >&2; exit 1; }
[[ "$(file "$binary")" == *arm64* ]] || { echo "Refusing to install a non-ARM64 binary" >&2; exit 1; }
[[ -d "$utility" ]] || { echo "Build the utility first with: make" >&2; exit 1; }

install -d -o root -g wheel -m 0755 "$install_dir/bin"
install -o root -g wheel -m 0755 "$binary" "$install_dir/bin/rasterto4barcode-tspl"
codesign --force --sign - "$install_dir/bin/rasterto4barcode-tspl"
ln -sfn "$install_dir/bin/rasterto4barcode-tspl" "$filter_path"
# macOS opens a printer utility only from inside /Library/Printers.
install -d -o root -g wheel -m 0755 "$install_dir/Utilities"
rm -rf "$install_dir/Utilities/4BarcodeUtility.app"
cp -R "$utility" "$install_dir/Utilities/4BarcodeUtility.app"
chown -R root:wheel "$install_dir/Utilities/4BarcodeUtility.app"
install -o root -g wheel -m 0644 "$ppd" "$ppd_path"
if lpstat -p "$queue_name" >/dev/null 2>&1; then
  # Loading a new PPD resets the queue's defaults to the PPD's own. Keep the
  # defaults that were set before (for example with the utility), for each
  # option and choice that the new PPD still has.
  queue_ppd="/etc/cups/ppd/$queue_name.ppd"
  kept=()
  if [[ -r "$queue_ppd" ]]; then
    for pair in ${(f)"$("$repo_dir/scripts/ppd-defaults.sh" "$queue_ppd")"}; do
      key="${pair%%=*}"
      value="${pair#*=}"
      if grep -q -E "^\*${key} ${value}[/:]" "$ppd"; then
        kept+=(-o "$pair")
      fi
    done
  fi
  lpadmin -p "$queue_name" -P "$ppd"
  if (( ${#kept} > 0 )); then
    lpadmin -p "$queue_name" "${kept[@]}"
  fi
fi
launchctl kickstart -k system/org.cups.cupsd

echo "Installed the native filter, PPD and 4B-2054N Utility."
echo "No Apple system backend was replaced."
echo "Existing $queue_name queue updated when present."
