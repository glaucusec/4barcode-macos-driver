#!/usr/bin/env python3
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
FILTER = ROOT / "build" / "rasterto4barcode-tspl"
GENERATOR = ROOT / "build" / "make_test_raster"
GRAY_GENERATOR = ROOT / "build" / "make_gray_raster"
UTILITY_TESTS = ROOT / "build" / "utility-tests"


class FilterTests(unittest.TestCase):
    def run_filter(self, options="", raster_copies=1, argv_copies=1):
        with tempfile.TemporaryDirectory() as directory:
            raster = pathlib.Path(directory) / "page.ras"
            subprocess.run([GENERATOR, raster, str(raster_copies)], check=True)
            return subprocess.run(
                [FILTER, "1", "test", "fixture", str(argv_copies), options,
                 raster],
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )

    def test_utility_halftone_matches_filter(self):
        # The utility's quality samples copy the filter's halftone code. They
        # must give the same dots as the filter for the same image.
        width, height = 61, 37
        luma = bytearray()
        seed = 12345
        for y in range(height):
            for x in range(width):
                seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
                gradient = (x * 255) // (width - 1)
                luma.append((gradient + (seed >> 16) % 61 - 30) % 256
                            if y % 5 else gradient)
        stride = (width + 7) // 8
        cases = [("None", ""), ("Ordered", ""), ("FloydSteinberg", ""),
                 ("FloydSteinberg", "negative")]
        with tempfile.TemporaryDirectory() as directory:
            raster = pathlib.Path(directory) / "gray.ras"
            subprocess.run([GRAY_GENERATOR, raster, str(width), str(height)],
                           input=bytes(luma), check=True)
            for mode, negative in cases:
                with self.subTest(mode=mode, negative=negative):
                    options = f"HalftoneType={mode}"
                    if negative:
                        options += " NegativeImage=True"
                    tspl = subprocess.run(
                        [FILTER, "1", "test", "fixture", "1", options, raster],
                        check=True, stdout=subprocess.PIPE,
                        stderr=subprocess.PIPE).stdout
                    header = f"BITMAP 0,0,{stride},{height},0,".encode()
                    start = tspl.index(header) + len(header)
                    filter_bits = bytes(
                        b ^ 0xFF for b in tspl[start:start + stride * height])
                    args = [UTILITY_TESTS, "halftone", mode, str(width),
                            str(height)] + ([negative] if negative else [])
                    utility_bits = subprocess.run(
                        args, input=bytes(luma), check=True,
                        stdout=subprocess.PIPE).stdout
                    self.assertEqual(len(utility_bits), stride * height)
                    self.assertEqual(utility_bits, filter_bits)

    def test_native_architecture(self):
        result = subprocess.run(["file", FILTER], check=True, text=True,
                                stdout=subprocess.PIPE)
        self.assertIn("arm64", result.stdout)
        self.assertNotIn("x86_64", result.stdout)

    def test_emits_tspl2_and_expected_bitmap_dimensions(self):
        result = self.run_filter(
            "MediaMethod=Direct PaperType=LabelGaps GapsHeight=3 "
            "PrintSpeed=4 Darkness=8"
        )
        output = result.stdout
        self.assertIn(b"SIZE 2.0 mm, 1.0 mm\r\n", output)
        self.assertIn(b"GAP 3 mm, 0 mm\r\n", output)
        self.assertIn(b"SET RIBBON OFF\r\n", output)
        self.assertIn(b"SPEED 4\r\nDENSITY 8\r\n", output)
        marker = b"BITMAP 0,0,2,8,0,"
        start = output.index(marker) + len(marker)
        bitmap = output[start:start + 16]
        self.assertEqual(len(bitmap), 16)
        # Clean-room oracle capture from the vendor filter. TSPL2 encodes a
        # printed dot as 0 and white as 1.
        self.assertEqual(
            bitmap,
            bytes.fromhex("77 77 ae ee dd dd ab bb 77 77 ea ee dd dd ba bb"),
        )
        self.assertTrue(output.endswith(b"\r\nPRINT 1,1\r\n"))

    def test_black_mark_and_transfer_options(self):
        result = self.run_filter(
            "MediaMethod=Transfer PaperType=LabelMark GapsHeight=4 "
            "PostAction=Cut PrintSpeed=6 Darkness=12"
        )
        self.assertIn(b"BLINE 4 mm, 0 mm\r\n", result.stdout)
        self.assertIn(b"SET RIBBON ON\r\n", result.stdout)
        self.assertIn(b"SET CUTTER ON\r\n", result.stdout)

    def test_version(self):
        result = subprocess.run([FILTER, "--version"], check=True, text=True,
                                stdout=subprocess.PIPE)
        self.assertRegex(result.stdout, r"^rasterto4barcode-tspl 0\.1\.1")

    def test_raster_copy_count_overrides_job_copy_count(self):
        result = self.run_filter(raster_copies=1, argv_copies=5)
        self.assertTrue(result.stdout.endswith(b"\r\nPRINT 1,1\r\n"))

    def test_raster_copy_count_is_safely_bounded(self):
        result = self.run_filter(raster_copies=999999, argv_copies=1)
        self.assertTrue(result.stdout.endswith(b"\r\nPRINT 1,999\r\n"))

    def test_job_copy_count_is_fallback_for_missing_raster_count(self):
        result = self.run_filter(raster_copies=0, argv_copies=7)
        self.assertTrue(result.stdout.endswith(b"\r\nPRINT 1,7\r\n"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
