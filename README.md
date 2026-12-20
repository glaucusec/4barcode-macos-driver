# 4BARCODE 4B-2054N native macOS driver

An unofficial, open-source, Apple-silicon-native CUPS raster filter for the 4BARCODE
4B-2054N thermal label printer. It converts CUPS raster pages into TSPL2 and
uses Apple's own USB printing backend.

This community project is not affiliated with, sponsored by, or endorsed by
4BARCODE, OFFNOVA, or TSC Auto ID Technology.

> **Status:** alpha, hardware validated. Native-generated 58 × 38 mm output
> printed correctly on a physical 4B-2054N through Apple's USB backend. Keep
> an existing working queue available while evaluating alpha releases.

## Why this exists

The vendor's macOS package labels its print filters as ARM64 even though they
are Intel x86_64 executables. It also replaces Apple's USB backend. This driver
is a small, auditable replacement that runs natively on Apple silicon and does
not modify Apple's backend.

## Requirements

- Apple-silicon Mac
- macOS 27 (earlier recent versions may work)
- Xcode Command Line Tools
- 4BARCODE 4B-2054N connected over USB

## Build and test

```sh
make clean test check-arch
```

The resulting filter is `build/rasterto4barcode-tspl`.

## Build an installer package

Create an unsigned development package:

```sh
./scripts/build-pkg.sh
```

The result is written to `dist/`. For public distribution without Gatekeeper
warnings, pass a Developer ID Installer identity and notarize the resulting
package:

```sh
./scripts/build-pkg.sh --sign "Developer ID Installer: Example (TEAMID)"
```

Signing requires an Apple Developer Program certificate. Notarization is a
separate release step and requires the maintainer's Apple credentials.

## Install

Review `scripts/install.sh`, then run:

```sh
make
sudo ./scripts/install.sh
```

Open **System Settings → Printers & Scanners**, add the printer, and choose
**4B-2054N Open Driver** in the **Use** field. Start with one test label.

Alternatively, create a separate test queue without changing the working
vendor queue:

```sh
sudo ./scripts/add-test-queue.sh
```

The helper discovers the attached printer's USB URI and creates
`4BARCODE_4B_2054N_Open`.

The installer adds only:

- `/Library/Printers/4BarcodeOpen/bin/rasterto4barcode-tspl`
- `/Library/Printers/4BarcodeOpen/Utilities/4BarcodeUtility.app`
- `/usr/libexec/cups/filter/rasterto4barcode-tspl` (a symlink)
- `/Library/Printers/PPDs/Contents/Resources/4B-2054N-open.ppd`

It does not replace `/usr/libexec/cups/backend/usb` and does not create cron
jobs or background services.

### 4B-2054N Utility

The print dialog shows every driver option under **Printer Features**, but
macOS has no screen for the queue's default options. The **4B-2054N Utility**
app sets them:

1. Open **System Settings → Printers & Scanners**, select the printer, and
   click **Options & Supplies → Utility → Open Printer Utility**.
2. Choose the defaults, for example page size, media tracking, gap height,
   speed and darkness.
3. Click **Save for Me** (your user only), or **Save for All Users…** (asks for
   an administrator password). **Reset My Defaults** removes your own defaults.

The app also runs printer tasks: feed one label, calibrate the media sensor,
and print a self-test page. Each task asks first, because it uses media.
Calibration follows the **Media Tracking** setting: labels with gaps calibrate
the gap sensor, and black-mark media calibrate the black-mark sensor.
Continuous media need no calibration. Calibrating the wrong sensor would leave
the printer in the wrong media mode, so the app offers only the matching one.

**Print quality samples** prints 4 labels, one at each darkness (4, 8, 12 and
15). Each label shows the Threshold, Ordered and Floyd-Steinberg halftones side
by side on the same grey test image, with a barcode and small text. Darkness
applies to a whole label, so each level needs its own label. The app makes the
halftones with a copy of the filter's code; `make test` checks that both give
the same dots for the same image.

The PPD links the app with `*APPrinterUtilityPath`. macOS opens a printer
utility only from inside `/Library/Printers`, so the installer puts it there.
Queues created before this version keep their old PPD copy: run
`sudo ./scripts/install.sh` again, or remove and re-add the printer, to get the
**Utility** tab. `install.sh` keeps the queue's default options when it loads
the new PPD. The app needs macOS 13 or later.

### Free unsigned package installation

Developer ID signing and notarization are optional distribution conveniences,
not technical requirements. A maintainer can publish the unsigned package from
`dist/` together with its SHA-256 checksum.

On each Mac:

1. Download the `.pkg` only from the [project's GitHub Releases page](https://github.com/glaucusec/4barcode-macos-driver/releases) and verify
   its published SHA-256 checksum.
2. Double-click the package. macOS will warn that the developer cannot be
   verified; close that warning.
3. Open **System Settings → Privacy & Security**, scroll to **Security**, and
   click **Open Anyway** for this package.
4. Confirm **Open**, complete Installer, and enter the Mac administrator
   password when requested.
5. Connect and power on the printer. In **Printers & Scanners**, add it and
   choose **4B-2054N Open Driver**, or clone the repository and run
   `sudo ./scripts/add-test-queue.sh`.

This approves only this specific package. Do not disable Gatekeeper or System
Integrity Protection, and do not run scripts that remove quarantine flags.

### Free build-from-source installation

Users who prefer to audit and compile the driver themselves can run:

```sh
git clone https://github.com/glaucusec/4barcode-macos-driver.git
cd 4barcode-macos-driver
make clean test check-arch
sudo ./scripts/install.sh
sudo ./scripts/add-test-queue.sh
```

Xcode Command Line Tools are free and can be installed with
`xcode-select --install` if `make` reports that the compiler is missing.

## Uninstall

```sh
sudo ./scripts/uninstall.sh
```

Printer queues are intentionally left untouched.

## Supported controls

- 203 dpi raster input
- Standard 58×38 mm, 2×4, 4×4, and 4×6 inch labels plus custom sizes
- Gap, black-mark, and continuous media
- Direct thermal and thermal transfer modes
- Speed and darkness
- Threshold, ordered, and Floyd–Steinberg monochrome conversion
- Mirror, negative, and 180-degree rotation
- Tear, peel, and cutter commands

Only the 4BARCODE 4B-2054N at 203 dpi is currently verified. Other printers
must not be advertised as supported until their TSPL2 dialect, resolution,
media controls, and USB identity have been tested.

## Contributing

Hardware reports and protocol captures are welcome. Do not submit proprietary
vendor binaries, decompiled source, firmware, or documentation that cannot be
redistributed. See `docs/compatibility-notes.md`.

## Roadmap

1. Validate 4×6 and 2×4 output on physical hardware.
2. Add signed installer packages and release automation.
3. Add more verified TSPL2 printer models.
4. Explore an IPP Printer Application as a successor to deprecated PPD/CUPS
   driver plumbing.

## License

MIT
