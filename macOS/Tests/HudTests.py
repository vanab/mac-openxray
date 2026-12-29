"""Run OpenXRay's HUD update code against a partial item feed, without a game process."""
from pathlib import Path
import subprocess
import sys
import tempfile


def between(text, first, after):
    start = text.index(first)
    return text[start:text.index(after, start)]


src = Path(sys.argv[1]) / "src"
window = src / "xrGame/ui/UIHudStatesWnd"
header = window.with_suffix(".h").read_text()
code = window.with_suffix(".cpp").read_text()
brief = (src / "xrServerEntities/inventory_space.h").read_text()
prefix = "void CUIHudStatesWnd::"
with tempfile.TemporaryDirectory(prefix="oxr-hud-") as folder:
    tmp = Path(folder)
    (tmp / "brief.inl").write_text(between(brief, "struct II_BriefInfo", "\n};") + "\n};\n")
    (tmp / "state.inl").write_text(between(header, "bool m_b_force_update", "CZoneList hud_zones_list"))
    (tmp / "updates.inl").write_text("\n".join(
        between(code, prefix + first + "(", prefix + last + "(")
        for first, last in [("reset_ui", "InitFromXml"), ("on_connected", "Load_section"),
                            ("Update", "UpdateHealth"), ("UpdateActiveItemInfo", "SetAmmoIcon")]))
    test = tmp / "hud-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++20", "-O2", "-Wall", "-Wextra",
                    "-I", str(tmp), str(Path(__file__).with_suffix(".cpp")), "-o", str(test)], check=True)
    sys.exit(subprocess.run([str(test)]).returncode)
