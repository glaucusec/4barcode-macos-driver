# Vendor package analysis

The original package used during compatibility research is intentionally not
redistributed by this project. It is proprietary third-party software with no
known redistribution license, and its installation behavior is unsafe on the
tested macOS 27 system.

## Identification

- Original filename: `3-Mac OS Driver .pkg`
- Package identifier: `prt.4barcode.drv`
- Package version: `3.13.12`
- Size: `4,141,960` bytes
- SHA-256: `98f7db036bbb9986dab299827b348b1b12eaf86c779d30637b9f18fa58f22050`
- Original file modification time: 2026-06-05 10:01:52 local time

This checksum is provided solely to identify the exact package that was
examined. It is not an endorsement or download recommendation.

## Verified problems

- The outer package signature is invalid.
- Filter files named `*-macarm64` are actually x86_64 executables.
- The filter and support-library code signatures fail verification until
  locally repaired.
- The installer replaces Apple's `/usr/libexec/cups/backend/usb` with a vendor
  executable instead of using the system backend.
- The installer adds a root cron entry that runs `mvimg.sh` every minute.
- The cron script changes temporary bitmap permissions to mode `777` and moves
  them into `/var/log/prnlog`.
- Reinstalling the package can undo the safe USB-backend repair.

Do not install this package on production Macs. The community driver replaces
only the raster-to-TSPL2 conversion layer and deliberately keeps Apple's USB
printing backend intact.

## Clean-room boundary

No vendor binary, source code, firmware, or proprietary documentation is
included in this repository or its releases. The community implementation is
based on public CUPS and TSPL2 documentation and black-box comparison of output
from a legitimately installed copy.
