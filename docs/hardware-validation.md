# Hardware validation

## 4BARCODE 4B-2054N, USB, 203 dpi

- macOS: 27.0
- Host architecture: Apple silicon (ARM64)
- Raster geometry: 812 × 1218 dots (4 × 6 inches)
- TSPL2 payload: 124,426 bytes
- Transport: Apple's `USBGenericPrintingClass` backend
- Result: the printer accepted the entire payload with no USB transport error.
- Visual output: passed. Text was readable, correctly oriented, correctly
  scaled, and contained within the loaded media.

The first label used a 4 × 6 inch fixture while 58 × 38 mm media was loaded,
so its visible but incorrect layout was expected. A generic 58 × 38 mm media
entry was added for the second test. The 464 × 304-dot output printed
correctly on the physical label.

No vendor filter, vendor USB backend, Rosetta translation, or modified system
printing component was used for this test.

## 4BARCODE 4B-2054N, Wi-Fi, 203 dpi

- macOS: 27.2.1
- Host architecture: Apple silicon (ARM64)
- Transport: CUPS `socket` backend, raw TCP port 9100
- Media: 58 × 38 mm labels, `PageSize=58x38mm`
- Result: the job completed with no CUPS errors, and the label printed
  correctly.
