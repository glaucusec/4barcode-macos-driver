# Changelog

All notable changes to this project are documented here.

## Unreleased

### Added

- `add-test-queue.sh --ip HOST[:PORT]` creates the test queue for a Wi-Fi or
  Ethernet printer through a raw `socket://` URI (port 9100 by default).
- `add-test-queue.sh --dry-run` prints the queue commands without running them.
- `scripts/find-network-printers.sh` finds TSPL printers on the local network:
  port 9100 scan, Bonjour-advertised printers skipped, `~!T` identity query.
  Text, `--tsv` and `--json` output.
- `add-test-queue.sh --scan` lists the TSPL printers found, then devices that
  did not reply (marked unverified), and creates the queue for the one you
  choose.

## 0.1.0 - 2026-09-22

First public alpha release.

### Added

- Native ARM64 CUPS raster-to-TSPL2 filter with no Rosetta dependency.
- Verified support for the USB 4BARCODE 4B-2054N at 203 dpi.
- Correctly printed and hardware-validated 58 × 38 mm output.
- Standard 58 × 38 mm, 2 × 4, 4 × 4, and 4 × 6 inch media definitions,
  plus arbitrary custom paper sizes.
- Direct thermal and thermal-transfer commands; gap, black-mark, and continuous
  media; density, speed, mirror, negative, rotation, tear, peel, and cut options.
- Threshold, ordered, and Floyd-Steinberg monochrome conversion.
- Safe install, uninstall, side-by-side queue, and unsigned package scripts.
- Deterministic clean-room compatibility tests, PPD validation, sanitizer
  builds, GitHub Actions CI, MIT license, and security policy.

### Distribution note

The release package is intentionally unsigned and not notarized. Users should
verify its SHA-256 checksum and approve only that package through macOS
**System Settings → Privacy & Security → Open Anyway**. Gatekeeper and System
Integrity Protection must remain enabled.
