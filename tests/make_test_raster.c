#include <cups/raster.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc != 2 && argc != 3) return 2;
  int fd = open(argv[1], O_CREAT | O_TRUNC | O_WRONLY, 0644);
  if (fd < 0) return 3;
  cups_raster_t *r = cupsRasterOpen(fd, CUPS_RASTER_WRITE);
  if (!r) return 4;
  cups_page_header2_t h;
  memset(&h, 0, sizeof(h));
  h.HWResolution[0] = h.HWResolution[1] = 203;
  h.PageSize[0] = h.PageSize[1] = 72;
  h.cupsPageSize[0] = h.cupsPageSize[1] = 72.0f;
  h.cupsWidth = 16;
  h.cupsHeight = 8;
  h.cupsBitsPerColor = h.cupsBitsPerPixel = 8;
  h.cupsBytesPerLine = 16;
  h.cupsColorOrder = CUPS_ORDER_CHUNKED;
  h.cupsColorSpace = CUPS_CSPACE_K;
  h.cupsNumColors = 1;
  h.NumCopies = argc == 3 ? (unsigned)atoi(argv[2]) : 1;
  strcpy(h.cupsPageSizeName, "Custom.1x1in");
  if (!cupsRasterWriteHeader2(r, &h)) return 5;
  for (unsigned y = 0; y < h.cupsHeight; ++y) {
    unsigned char row[16];
    for (unsigned x = 0; x < h.cupsWidth; ++x)
      row[x] = ((x + y) % 4 == 0 || x == y) ? 255 : 0;
    if (cupsRasterWritePixels(r, row, sizeof(row)) != sizeof(row)) return 6;
  }
  cupsRasterClose(r);
  close(fd);
  return 0;
}
