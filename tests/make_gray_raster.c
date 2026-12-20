/* Writes a one-page 8-bit greyscale CUPS raster from raw luminance bytes.
   Usage: make_gray_raster OUT.ras WIDTH HEIGHT < luma
   The input is WIDTH x HEIGHT bytes, 0 black and 255 white, row by row. */
#include <cups/raster.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc != 4) return 2;
  unsigned width = (unsigned)atoi(argv[2]), height = (unsigned)atoi(argv[3]);
  if (width == 0 || height == 0 || width > 4096 || height > 4096) return 2;
  int fd = open(argv[1], O_CREAT | O_TRUNC | O_WRONLY, 0644);
  if (fd < 0) return 3;
  cups_raster_t *r = cupsRasterOpen(fd, CUPS_RASTER_WRITE);
  if (!r) return 4;
  cups_page_header2_t h;
  memset(&h, 0, sizeof(h));
  h.HWResolution[0] = h.HWResolution[1] = 203;
  h.cupsWidth = width;
  h.cupsHeight = height;
  h.cupsBitsPerColor = h.cupsBitsPerPixel = 8;
  h.cupsBytesPerLine = width;
  h.cupsColorOrder = CUPS_ORDER_CHUNKED;
  h.cupsColorSpace = CUPS_CSPACE_W;
  h.cupsNumColors = 1;
  h.NumCopies = 1;
  if (!cupsRasterWriteHeader2(r, &h)) return 5;
  unsigned char *row = malloc(width);
  if (!row) return 6;
  for (unsigned y = 0; y < height; ++y) {
    if (fread(row, 1, width, stdin) != width) return 7;
    if (cupsRasterWritePixels(r, row, width) != width) return 8;
  }
  free(row);
  cupsRasterClose(r);
  close(fd);
  return 0;
}
