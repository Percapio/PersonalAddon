"""Draws the quest list's "new in Forever" mark (Architecture/20261210-Phase27.md section 7.2).

A white lemniscate on transparency, 32 by 32, anti-aliased by 4 x 4 supersampling, written as an
uncompressed 32-bit TGA: image type 2, descriptor 0x08 (eight alpha bits, rows bottom to top).
White, so a texture escape's colour tints it.

Our own drawing: nothing of ForeverQuestLog's is copied (D11). The output is the same bytes on every
run, with no clock and no randomness, so the harness's G1 check can compare it with the committed
texture.

Usage: python -I Tools/glyphs/make_quest_mark.py Media/NewQuestMark.tga
"""
import hashlib
import math
import pathlib
import struct
import sys

SIZE = 32
SUPERSAMPLE = 4
# The curve's half-width in pixels, its height stretched from the lemniscate's own, and the
# stroke's radius. The loops reach 14 pixels either side of the centre.
HALF_WIDTH = 13.5
HEIGHT_STRETCH = 1.3
STROKE_RADIUS = 1.3
CURVE_SAMPLES = 2400


def coverage_grid():
    """How many of each pixel's sixteen subsamples the stroke covers, as rows from the top."""
    fine = SIZE * SUPERSAMPLE
    covered = [[False] * fine for _ in range(fine)]
    centre = SIZE / 2.0
    radius = STROKE_RADIUS * SUPERSAMPLE
    reach = int(math.ceil(radius)) + 1
    for step in range(CURVE_SAMPLES):
        angle = 2.0 * math.pi * step / CURVE_SAMPLES
        sine, cosine = math.sin(angle), math.cos(angle)
        scale = 1.0 + sine * sine
        x = centre + HALF_WIDTH * cosine / scale
        y = centre + HEIGHT_STRETCH * HALF_WIDTH * sine * cosine / scale
        fine_x, fine_y = x * SUPERSAMPLE, y * SUPERSAMPLE
        column, row = int(fine_x), int(fine_y)
        for sample_row in range(max(0, row - reach), min(fine, row + reach + 1)):
            centre_y = sample_row + 0.5 - fine_y
            for sample_column in range(max(0, column - reach), min(fine, column + reach + 1)):
                centre_x = sample_column + 0.5 - fine_x
                if centre_x * centre_x + centre_y * centre_y <= radius * radius:
                    covered[sample_row][sample_column] = True
    counts = [[0] * SIZE for _ in range(SIZE)]
    for sample_row in range(fine):
        for sample_column in range(fine):
            if covered[sample_row][sample_column]:
                counts[sample_row // SUPERSAMPLE][sample_column // SUPERSAMPLE] += 1
    return counts


def build_tga():
    """The texture's bytes: an 18-byte header, then BGRA pixels, bottom row first."""
    samples = SUPERSAMPLE * SUPERSAMPLE
    counts = coverage_grid()
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, SIZE, SIZE, 32, 0x08)
    pixels = bytearray()
    for row in reversed(range(SIZE)):
        for column in range(SIZE):
            alpha = (counts[row][column] * 255 + samples // 2) // samples
            pixels += bytes((255, 255, 255, alpha))
    return header + bytes(pixels)


def make_quest_mark(target):
    """Writes the TGA at target and returns its SHA-256, in hex."""
    content = build_tga()
    pathlib.Path(target).parent.mkdir(parents=True, exist_ok=True)
    pathlib.Path(target).write_bytes(content)
    return hashlib.sha256(content).hexdigest()


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: python -I Tools/glyphs/make_quest_mark.py <target.tga>")
    print(make_quest_mark(sys.argv[1]))
