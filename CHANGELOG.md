# Changelog

All notable changes to this project are documented here.

## Unreleased

### Added

- **4B-2054N Utility** app, opened from **Printers & Scanners → Options &
  Supplies → Utility**. It sets the queue's default options for the current
  user or for all users, and runs printer tasks (feed, media sensor
  calibration that follows the Media Tracking setting, self-test, and quality
  samples that compare darkness and halftone).
- The PPD links the utility with `*APPrinterUtilityPath`.
- `install.sh` keeps the queue's default options when it loads a new PPD.
  Before, a reinstall reset them to the PPD's own defaults.
- `scripts/ppd-defaults.sh` prints a PPD's option defaults.
- `make utility` builds the app with `swiftc`, so Xcode is not required.
  `make test` also runs the utility's parser and safety checks.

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
