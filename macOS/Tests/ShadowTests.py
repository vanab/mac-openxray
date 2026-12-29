"""Verify the packed 7x7 PCF kernel against 49 uncompressed comparisons."""
from collections import defaultdict
from pathlib import Path
import re
import sys


def contributions(samples):
    # Split each hardware bilinear comparison into its four texel weights.
    result = defaultdict(float)
    for x, y, fx, fy, weight in samples:
        for i, a in enumerate((1 - fx, fx)):
            for j, b in enumerate((1 - fy, fy)):
                result[x + i, y + j] += a * b * weight / 49
    return result


def axis(f):
    return ((1 / (2 - f), 2 - f), (.5, 2), (.5, 2), (f / (1 + f), 1 + f))


def verify(shader):
    code = shader.read_text()
    start = code.index('float dx10_0_hw_hq_7x7(')
    body = code[start:code.index('return s/49.0;', start)]
    offsets = [(int(x), int(y)) for x, y in re.findall(
        r'int2\(\s*(-?\d+)\s*,\s*(-?\d+)\s*\)', body)]
    if len(offsets) != 16 or body.count('textureOffset(') != 16:
        raise ValueError(f'{shader} needs 16 bilinear comparisons')
    fractions = (0., .0625, .25, .48, .5, .75, .99)
    for u in fractions:
        for v in fractions:
            reference = contributions((x, y, u, v, 1)
                                      for y in range(-3, 4) for x in range(-3, 4))
            pairs = [(fx, fy, wx * wy) for fy, wy in axis(v) for fx, wx in axis(u)]
            packed = contributions((*xy, *pair) for xy, pair in zip(offsets, pairs))
            error = max(abs(packed[k] - reference[k]) for k in packed.keys() | reference.keys())
            if error > 1e-12:
                raise ValueError(f'{shader} has a PCF weight error of {error:g} at {(u, v)}')
    print('7x7 PCF verified at 49 subpixel positions')


if __name__ == '__main__':
    verify(Path(sys.argv[1]))
