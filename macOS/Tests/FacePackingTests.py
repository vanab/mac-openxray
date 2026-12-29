"""Round-trip the packed G-buffer channels through the half-float render target."""
from pathlib import Path
import re
import struct
import sys

gl = Path(sys.argv[1])
common = (gl / "common_functions.h").read_text()
write = (gl / "deffer_base_bump.ps").read_text()
read = (gl / "mac_face_resolve.h").read_text()
factor = float(re.search(r"O\.position\.w \*= \(1\.0 / ([0-9.]+)\)", write)[1])
assert "abs(value) >= (1.0 / 2048.0) && abs(value) < 0.125" in read
assert "packed_hemi |= USABLE_BIT_14" in common
assert "packed_hemi |= USABLE_BIT_15" in common


def fp16(number):
    return struct.unpack("<e", struct.pack("<e", number))[0]


for material in range(32):
    for hemi in range(256):
        bits = 0x40000000 + (hemi << 13) + (material << 21)
        if not bits & 0x02000000:
            bits |= 0x04000000
        if material & 16:
            bits |= 0x80000000
        light = struct.unpack("<f", struct.pack("<I", bits))[0]
        assert 32 <= abs(fp16(light)) < 8192
        tagged = fp16(light / factor)
        assert 1 / 2048 <= abs(tagged) < .125
        restored = struct.unpack("<I", struct.pack("<f", tagged))[0]
        assert (restored >> 13) & 255 == hemi
        assert ((restored >> 21) & 15) + (restored >> 31) * 16 == material
print("All 8192 material and hemisphere combinations survived skin tagging")
