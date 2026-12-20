#include <cups/raster.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define DRIVER_VERSION "0.1.1"

typedef enum {
  DITHER_THRESHOLD,
  DITHER_ORDERED,
  DITHER_FLOYD,
  DITHER_CLUSTERED
} dither_mode_t;

typedef struct {
  int speed;
  int density;
  int gap_mm;
  int copies;
  bool transfer;
  bool mirror;
  bool negative;
  bool rotate_180;
  const char *paper_type;
  const char *post_action;
  dither_mode_t dither;
} settings_t;

static void debugf(const char *message) {
  fprintf(stderr, "DEBUG: 4barcode-native: %s\n", message);
}

static void errorf(const char *message) {
  fprintf(stderr, "ERROR: 4barcode-native: %s\n", message);
}

static int clamp_int(int value, int low, int high) {
  return value < low ? low : (value > high ? high : value);
}

static bool option_value(const char *options, const char *key, char *out,
                         size_t out_size) {
  if (!options || !key || !out || out_size == 0) return false;
  size_t key_len = strlen(key);
  const char *p = options;
  while (*p) {
    while (isspace((unsigned char)*p)) ++p;
    const char *token = p;
    while (*p && !isspace((unsigned char)*p)) ++p;
    const char *eq = memchr(token, '=', (size_t)(p - token));
    if (eq && (size_t)(eq - token) == key_len &&
        strncmp(token, key, key_len) == 0) {
      size_t len = (size_t)(p - eq - 1);
      if (len >= out_size) len = out_size - 1;
      memcpy(out, eq + 1, len);
      out[len] = '\0';
      return true;
    }
  }
  return false;
}

static int option_int(const char *options, const char *key, int fallback) {
  char value[64];
  if (!option_value(options, key, value, sizeof(value))) return fallback;
  char *end = NULL;
  long parsed = strtol(value, &end, 10);
  return end == value ? fallback : (int)parsed;
}

static bool option_bool(const char *options, const char *key, bool fallback) {
  char value[64];
  if (!option_value(options, key, value, sizeof(value))) return fallback;
  return strcasecmp(value, "true") == 0 || strcasecmp(value, "yes") == 0 ||
         strcmp(value, "1") == 0 || strcasecmp(value, "on") == 0;
}

static void parse_settings(const char *options, int argv_copies,
                           settings_t *settings) {
  *settings = (settings_t){.speed = 4,
                           .density = 8,
                           .gap_mm = 3,
                           .copies = clamp_int(argv_copies, 1, 999),
                           .transfer = false,
                           .mirror = false,
                           .negative = false,
                           .rotate_180 = false,
                           .paper_type = "LabelGaps",
                           .post_action = "TearOff",
                           .dither = DITHER_THRESHOLD};
  settings->speed = clamp_int(option_int(options, "PrintSpeed", 4), 1, 12);
  settings->density = clamp_int(option_int(options, "Darkness", 8), 0, 15);
  settings->gap_mm = clamp_int(option_int(options, "GapsHeight", 3), 0, 25);
  settings->mirror = option_bool(options, "MirrorImage", false);
  settings->negative = option_bool(options, "NegativeImage", false);

  static char media_method[32], paper_type[32], post_action[32], origin[32];
  static char halftone[32];
  if (option_value(options, "MediaMethod", media_method,
                   sizeof(media_method)))
    settings->transfer = strcasecmp(media_method, "Transfer") == 0;
  if (option_value(options, "PaperType", paper_type, sizeof(paper_type)))
    settings->paper_type = paper_type;
  if (option_value(options, "PostAction", post_action, sizeof(post_action)))
    settings->post_action = post_action;
  if (option_value(options, "Origin", origin, sizeof(origin)))
    settings->rotate_180 = strcasecmp(origin, "Rotation180") == 0;
  if (option_value(options, "HalftoneType", halftone, sizeof(halftone))) {
    if (strcasecmp(halftone, "FloydSteinberg") == 0)
      settings->dither = DITHER_FLOYD;
    else if (strcasecmp(halftone, "Ordered") == 0)
      settings->dither = DITHER_ORDERED;
    else if (strcasecmp(halftone, "Clustered") == 0)
      settings->dither = DITHER_CLUSTERED;
  }
}

static bool supported_color_space(cups_cspace_t space) {
  return space == CUPS_CSPACE_K || space == CUPS_CSPACE_W ||
         space == CUPS_CSPACE_SW || space == CUPS_CSPACE_WHITE ||
         space == CUPS_CSPACE_RGB || space == CUPS_CSPACE_SRGB ||
         space == CUPS_CSPACE_ADOBERGB || space == CUPS_CSPACE_RGBA ||
         space == CUPS_CSPACE_CMYK;
}

static bool valid_pixel_layout(const cups_page_header2_t *header) {
  if (header->cupsColorOrder != CUPS_ORDER_CHUNKED) return false;
  if (!supported_color_space(header->cupsColorSpace)) return false;

  uint64_t minimum_line = 0;
  if (header->cupsBitsPerColor == 1 && header->cupsBitsPerPixel == 1) {
    minimum_line = ((uint64_t)header->cupsWidth + 7u) / 8u;
  } else if (header->cupsBitsPerColor == 8 &&
             header->cupsBitsPerPixel >= 8 &&
             header->cupsBitsPerPixel <= 32 &&
             header->cupsBitsPerPixel % 8 == 0) {
    minimum_line = (uint64_t)header->cupsWidth *
                   (header->cupsBitsPerPixel / 8u);
  } else {
    return false;
  }
  return header->cupsBytesPerLine >= minimum_line &&
         header->cupsBytesPerLine <= 64u * 1024u * 1024u;
}

static uint8_t luminance_from_pixel(const uint8_t *pixel,
                                    const cups_page_header2_t *header) {
  unsigned bpc = header->cupsBitsPerColor;
  unsigned bpp = header->cupsBitsPerPixel;
  cups_cspace_t space = header->cupsColorSpace;
  if (bpc != 8) return 255;

  if (space == CUPS_CSPACE_K && bpp >= 8) return (uint8_t)(255 - pixel[0]);
  if ((space == CUPS_CSPACE_W || space == CUPS_CSPACE_SW ||
       space == CUPS_CSPACE_WHITE) && bpp >= 8)
    return pixel[0];
  if ((space == CUPS_CSPACE_RGB || space == CUPS_CSPACE_SRGB ||
       space == CUPS_CSPACE_ADOBERGB) && bpp >= 24) {
    return (uint8_t)((77u * pixel[0] + 150u * pixel[1] + 29u * pixel[2]) >> 8);
  }
  if (space == CUPS_CSPACE_RGBA && bpp >= 32) {
    uint8_t rgb =
        (uint8_t)((77u * pixel[0] + 150u * pixel[1] + 29u * pixel[2]) >> 8);
    uint8_t alpha = pixel[3];
    return (uint8_t)((rgb * alpha + 255u * (255u - alpha)) / 255u);
  }
  if (space == CUPS_CSPACE_CMYK && bpp >= 32) {
    unsigned c = pixel[0], m = pixel[1], y = pixel[2], k = pixel[3];
    unsigned r = 255u - (c + k > 255u ? 255u : c + k);
    unsigned g = 255u - (m + k > 255u ? 255u : m + k);
    unsigned b = 255u - (y + k > 255u ? 255u : y + k);
    return (uint8_t)((77u * r + 150u * g + 29u * b) >> 8);
  }
  return pixel[0];
}

static int unpack_luminance(const uint8_t *row, uint8_t *luma,
                            const cups_page_header2_t *header) {
  unsigned width = header->cupsWidth;
  unsigned bpp = header->cupsBitsPerPixel;
  if (header->cupsBitsPerColor == 1 && bpp == 1) {
    for (unsigned x = 0; x < width; ++x) {
      bool set = (row[x / 8] & (uint8_t)(0x80u >> (x % 8))) != 0;
      if (header->cupsColorSpace == CUPS_CSPACE_K)
        luma[x] = set ? 0 : 255;
      else
        luma[x] = set ? 255 : 0;
    }
    return 0;
  }
  if (header->cupsBitsPerColor != 8 || bpp % 8 != 0) return -1;
  unsigned bytes_per_pixel = bpp / 8;
  for (unsigned x = 0; x < width; ++x)
    luma[x] = luminance_from_pixel(row + x * bytes_per_pixel, header);
  return 0;
}

static void threshold_page(uint8_t *luma, uint8_t *bits, unsigned width,
                           unsigned height, dither_mode_t mode,
                           bool negative) {
  static const uint8_t bayer4[4][4] = {
      {15, 135, 45, 165}, {195, 75, 225, 105},
      {60, 180, 30, 150}, {240, 120, 210, 90}};
  /* Clustered dots grow from the centre of each 4x4 cell. A thermal head
     cannot reliably darken a dot that has no printed neighbour above, below,
     left or right, so the dispersed patterns above print almost white near
     50% grey (a checkerboard). Clustered dots always touch. Thresholds are
     248 - 16 * rank, where rank 0 is the first dot to print. */
  static const uint8_t cluster4[4][4] = {
      {56, 168, 152, 40}, {184, 248, 232, 136},
      {72, 200, 216, 120}, {8, 88, 104, 24}};
  int *errors = NULL, *next_errors = NULL;
  if (mode == DITHER_FLOYD) {
    errors = calloc(width + 2, sizeof(int));
    next_errors = calloc(width + 2, sizeof(int));
    if (!errors || !next_errors) mode = DITHER_THRESHOLD;
  }
  for (unsigned y = 0; y < height; ++y) {
    if (mode == DITHER_FLOYD) memset(next_errors, 0, (width + 2) * sizeof(int));
    for (unsigned x = 0; x < width; ++x) {
      int value = luma[(size_t)y * width + x];
      int threshold = 128;
      if (mode == DITHER_ORDERED) threshold = bayer4[y % 4][x % 4];
      if (mode == DITHER_CLUSTERED) threshold = cluster4[y % 4][x % 4];
      if (mode == DITHER_FLOYD) value = clamp_int(value + errors[x + 1] / 16, 0, 255);
      bool black = value < threshold;
      if (negative) black = !black;
      bits[(size_t)y * ((width + 7) / 8) + x / 8] |=
          black ? (uint8_t)(0x80u >> (x % 8)) : 0;
      if (mode == DITHER_FLOYD) {
        int quantized = black ? 0 : 255;
        int error = value - quantized;
        errors[x + 2] += error * 7;
        next_errors[x] += error * 3;
        next_errors[x + 1] += error * 5;
        next_errors[x + 2] += error;
      }
    }
    if (mode == DITHER_FLOYD) {
      int *swap = errors;
      errors = next_errors;
      next_errors = swap;
    }
  }
  free(errors);
  free(next_errors);
}

static void transform_bitmap(const uint8_t *source, uint8_t *dest,
                             unsigned width, unsigned height, bool mirror,
                             bool rotate_180) {
  size_t stride = (width + 7) / 8;
  for (unsigned y = 0; y < height; ++y) {
    for (unsigned x = 0; x < width; ++x) {
      if (!(source[(size_t)y * stride + x / 8] & (uint8_t)(0x80u >> (x % 8))))
        continue;
      unsigned out_x = mirror ? width - 1 - x : x;
      unsigned out_y = y;
      if (rotate_180) {
        out_x = width - 1 - out_x;
        out_y = height - 1 - y;
      }
      dest[(size_t)out_y * stride + out_x / 8] |=
          (uint8_t)(0x80u >> (out_x % 8));
    }
  }
}

static void write_media_commands(FILE *out, const settings_t *settings) {
  if (strcasecmp(settings->paper_type, "Continue") == 0)
    fprintf(out, "GAP 0 mm, 0 mm\r\n");
  else if (strcasecmp(settings->paper_type, "LabelMark") == 0)
    fprintf(out, "BLINE %d mm, 0 mm\r\n", settings->gap_mm);
  else
    fprintf(out, "GAP %d mm, 0 mm\r\n", settings->gap_mm);

  fprintf(out, "SET RIBBON %s\r\n", settings->transfer ? "ON" : "OFF");
  if (strcasecmp(settings->post_action, "PeelOff") == 0) {
    fprintf(out, "SET TEAR OFF\r\nSET PEEL ON\r\nSET CUTTER OFF\r\n");
  } else if (strcasecmp(settings->post_action, "Cut") == 0 ||
             strcasecmp(settings->post_action, "PartialCut") == 0) {
    fprintf(out, "SET TEAR OFF\r\nSET PEEL OFF\r\nSET CUTTER ON\r\n");
  } else if (strcasecmp(settings->post_action, "None") == 0) {
    fprintf(out, "SET TEAR OFF\r\nSET PEEL OFF\r\nSET CUTTER OFF\r\n");
  } else {
    fprintf(out, "SET TEAR ON\r\nSET PEEL OFF\r\nSET CUTTER OFF\r\n");
  }
}

static int process_page(cups_raster_t *raster,
                        const cups_page_header2_t *header,
                        const settings_t *settings, FILE *out) {
  unsigned width = header->cupsWidth, height = header->cupsHeight;
  if (!width || !height || !header->cupsBytesPerLine) {
    errorf("invalid zero-sized raster page");
    return 1;
  }
  if ((uint64_t)width * height > 200000000ull) {
    errorf("raster page is unreasonably large");
    return 1;
  }
  if (!valid_pixel_layout(header)) {
    errorf("unsupported or malformed raster pixel layout");
    return 1;
  }

  uint8_t *row = malloc(header->cupsBytesPerLine);
  uint8_t *luma = malloc((size_t)width * height);
  size_t stride = (width + 7) / 8;
  uint8_t *bitmap = calloc(stride, height);
  uint8_t *transformed = calloc(stride, height);
  if (!row || !luma || !bitmap || !transformed) {
    errorf("out of memory");
    free(row); free(luma); free(bitmap); free(transformed);
    return 1;
  }

  for (unsigned y = 0; y < height; ++y) {
    if (cupsRasterReadPixels(raster, row, header->cupsBytesPerLine) !=
        header->cupsBytesPerLine) {
      errorf("truncated raster page");
      free(row); free(luma); free(bitmap); free(transformed);
      return 1;
    }
    if (unpack_luminance(row, luma + (size_t)y * width, header) != 0) {
      errorf("unsupported raster pixel format");
      free(row); free(luma); free(bitmap); free(transformed);
      return 1;
    }
  }

  threshold_page(luma, bitmap, width, height, settings->dither,
                 settings->negative);
  transform_bitmap(bitmap, transformed, width, height, settings->mirror,
                   settings->rotate_180);

  unsigned xdpi = header->HWResolution[0] ? header->HWResolution[0] : 203;
  unsigned ydpi = header->HWResolution[1] ? header->HWResolution[1] : xdpi;
  double width_mm = width * 25.4 / xdpi;
  double height_mm = height * 25.4 / ydpi;

  fprintf(out, "SIZE %.1f mm, %.1f mm\r\n", width_mm, height_mm);
  write_media_commands(out, settings);
  fprintf(out, "REFERENCE 0,0\r\nDIRECTION 0,0\r\n");
  fprintf(out, "SPEED %d\r\nDENSITY %d\r\nCLS\r\n", settings->speed,
          settings->density);
  fprintf(out, "BITMAP 0,0,%zu,%u,0,", stride, height);
  /* TSPL2 uses 0 for a printed dot and 1 for white, the inverse of our
     internal dark-pixel mask. Inverting the full stride also keeps unused
     padding bits white. */
  for (size_t i = 0; i < stride * height; ++i) transformed[i] ^= 0xffu;
  if (fwrite(transformed, stride, height, out) != height) {
    errorf("failed writing TSPL bitmap");
    free(row); free(luma); free(bitmap); free(transformed);
    return 1;
  }
  /* The raster header is authoritative for this page. macOS may expand a
     multi-copy job into repeated raster pages while leaving argv[4] at the
     original job copy count. Reusing argv[4] for every expanded page turns a
     five-copy request into 25 labels. */
  int page_copies = header->NumCopies > 0
                        ? clamp_int((int)header->NumCopies, 1, 999)
                        : settings->copies;
  fprintf(out, "\r\nPRINT 1,%d\r\n", page_copies);

  free(row); free(luma); free(bitmap); free(transformed);
  return ferror(out) ? 1 : 0;
}

static void usage(const char *program) {
  fprintf(stderr,
          "Usage: %s job-id user title copies options [raster-file]\n"
          "       %s --version\n",
          program, program);
}

int main(int argc, char **argv) {
  if (argc == 2 && strcmp(argv[1], "--version") == 0) {
    puts("rasterto4barcode-tspl " DRIVER_VERSION);
    return 0;
  }
  if (argc != 6 && argc != 7) {
    usage(argv[0]);
    return 1;
  }

  int fd = STDIN_FILENO;
  if (argc == 7) {
    fd = open(argv[6], O_RDONLY);
    if (fd < 0) {
      fprintf(stderr, "ERROR: unable to open %s: %s\n", argv[6],
              strerror(errno));
      return 1;
    }
  }

  int requested_copies = atoi(argv[4]);
  settings_t settings;
  parse_settings(argv[5], requested_copies, &settings);
  cups_raster_t *raster = cupsRasterOpen(fd, CUPS_RASTER_READ);
  if (!raster) {
    errorf("unable to open CUPS raster stream");
    if (fd != STDIN_FILENO) close(fd);
    return 1;
  }

  cups_page_header2_t header;
  unsigned pages = 0;
  int result = 0;
  while (cupsRasterReadHeader2(raster, &header)) {
    ++pages;
    int page_copies = header.NumCopies > 0
                          ? clamp_int((int)header.NumCopies, 1, 999)
                          : settings.copies;
    fprintf(stderr, "PAGE: %u %d\n", pages, page_copies);
    if (process_page(raster, &header, &settings, stdout) != 0) {
      result = 1;
      break;
    }
  }
  if (pages == 0) {
    errorf("input contained no raster pages");
    result = 1;
  } else {
    debugf("job converted to TSPL2");
  }
  cupsRasterClose(raster);
  if (fd != STDIN_FILENO) close(fd);
  return result;
}
