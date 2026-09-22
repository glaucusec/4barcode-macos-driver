# Compatibility notes

This is a clean-room implementation based on public CUPS and TSPL2
documentation plus black-box observation of the output from a legitimately
installed 4B-2054N driver. No vendor source code or binary content is included.

Observed protocol sequence:

1. `SIZE` and `GAP`/`BLINE` configure the page.
2. `REFERENCE`, `DIRECTION`, `SPEED`, and `DENSITY` configure the job.
3. `CLS` clears the image buffer.
4. `BITMAP` transfers one packed monochrome page.
5. `PRINT` prints the requested copies.

TSPL2 bitmap polarity is `0 = printed dot`, `1 = white`. The filter uses a
conventional internal dark-pixel mask and complements each output byte. A
16×8 deterministic fixture is checked byte-for-byte against black-box output
from the working vendor filter.

The initial target is the USB 4BARCODE 4B-2054N at 203 dpi. Other TSPL2 label
printers may work but are not claimed as supported until tested.
