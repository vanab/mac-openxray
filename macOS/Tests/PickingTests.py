"""Compile the engine's scalar ray tests with release optimizations on the host."""
from pathlib import Path
import subprocess
import sys
import tempfile


def section(code, begin, end):
    start = code.index(begin)
    return code[start:code.index(end, start)]


src = Path(sys.argv[1]) / "src"
box = (src / "xrCore/_fbox.h").read_text()
spatial = (src / "xrCDB/ISpatial_q_ray.cpp").read_text()
with tempfile.TemporaryDirectory(prefix="oxr-pick-") as directory:
    tmp = Path(directory)
    start = "    u32& IntRref" if "u32& IntRref" in box else "    enum ERP_Result"
    (tmp / "box.inl").write_text(section(box, start, "    void getpoint("))
    (tmp / "spatial.inl").write_text(section(spatial, "struct alignas(16) vec_t", "// turn those verbose"))
    test = tmp / "picking"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-fstrict-aliasing", "-Wall", "-Wextra",
                    "-I", str(tmp), str(Path(__file__).with_suffix(".cpp")), "-o", str(test)], check=True)
    sys.exit(subprocess.run([str(test)]).returncode)
