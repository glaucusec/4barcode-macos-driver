#!/bin/zsh
set -euo pipefail

version="0.1.0"
identifier="io.github.4barcode-community.macos-driver"
signing_identity=""

if [[ $# -gt 0 ]]; then
  if [[ $# -ne 2 || "$1" != "--sign" ]]; then
    echo "Usage: $0 [--sign 'Developer ID Installer: Name (TEAMID)']" >&2
    exit 2
  fi
  signing_identity="$2"
fi

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
stage_dir="$(mktemp -d -t 4barcode-pkg-stage)"
output_dir="$repo_dir/dist"
output_pkg="$output_dir/4barcode-macos-driver-$version.pkg"
trap 'rm -rf "$stage_dir"' EXIT

make -C "$repo_dir" clean all check-arch

install -d -m 0755 "$stage_dir/Library/Printers/4BarcodeOpen/bin"
install -d -m 0755 "$stage_dir/Library/Printers/4BarcodeOpen/Utilities"
install -d -m 0755 "$stage_dir/Library/Printers/PPDs/Contents/Resources"
install -d -m 0755 "$stage_dir/usr/libexec/cups/filter"
install -m 0755 "$repo_dir/build/rasterto4barcode-tspl" \
  "$stage_dir/Library/Printers/4BarcodeOpen/bin/rasterto4barcode-tspl"
codesign --force --sign - \
  "$stage_dir/Library/Printers/4BarcodeOpen/bin/rasterto4barcode-tspl"
cp -R "$repo_dir/build/4BarcodeUtility.app" \
  "$stage_dir/Library/Printers/4BarcodeOpen/Utilities/4BarcodeUtility.app"
install -m 0644 "$repo_dir/resources/4B-2054N-open.ppd" \
  "$stage_dir/Library/Printers/PPDs/Contents/Resources/4B-2054N-open.ppd"
install -m 0755 "$repo_dir/build/rasterto4barcode-tspl" \
  "$stage_dir/usr/libexec/cups/filter/rasterto4barcode-tspl"
find "$stage_dir" \( -type f -o -type d \) -exec xattr -c {} +

mkdir -p "$output_dir"
pkg_args=(
  --root "$stage_dir"
  --identifier "$identifier"
  --version "$version"
  --ownership preserve
  --scripts "$repo_dir/packaging/scripts"
)
if [[ -n "$signing_identity" ]]; then
  pkg_args+=(--sign "$signing_identity")
fi

COPYFILE_DISABLE=1 pkgbuild "${pkg_args[@]}" "$output_pkg"
echo "Built $output_pkg"
if [[ -z "$signing_identity" ]]; then
  echo "WARNING: This development package is unsigned and not notarized."
fi
