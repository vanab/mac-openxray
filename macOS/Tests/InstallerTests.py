"""Inspect a pkgutil --expand-full result without installing in the user's home."""
from pathlib import Path
import plistlib
import subprocess
import sys
import xml.etree.ElementTree as ET

expanded, source = map(Path, sys.argv[1:])
info = plistlib.loads((source / "Contents/Info.plist").read_bytes())
version = info["CFBundleShortVersionString"] + "." + info["CFBundleVersion"]
identifier = "io.github.vanab.mac-openxray"
distribution = ET.parse(expanded / "Distribution")
domains = distribution.find("domains")
assert domains.get("enable_anywhere") == domains.get("enable_localSystem") == "false"
assert domains.get("enable_currentUserHome") == "true"
assert distribution.find("options").get("hostArchitectures") == "arm64"
assert distribution.find("options").get("require-scripts") == "false"
assert distribution.find(".//os-version").get("min") == info["LSMinimumSystemVersion"]
assert {a.get("id") for a in distribution.findall(".//must-close/app")} == {
    "local.openxray.launcher", "local.openxray.engine"}
assert {p.get("id") for p in distribution.findall(".//pkg-ref")} == {identifier}
assert [p.name for p in expanded.glob("*.pkg")] == ["OpenXRay.pkg"]
component = expanded / "OpenXRay.pkg"
package = ET.parse(component / "PackageInfo").getroot()
assert package.find("scripts") is None and not (component / "Scripts").exists()
assert package.get("identifier") == identifier
assert package.get("version") == version
assert package.get("install-location") == "/Applications"
assert package.get("relocatable") == "false"
assert package.find("./strict-identifier/bundle").get("id") == info["CFBundleIdentifier"]
assert package.find("./bundle-version/bundle").get("id") == info["CFBundleIdentifier"]
assert not package.findall(".//relocate/bundle")
payload = component / "Payload"
assert [p.name for p in payload.iterdir()] == ["OpenXRay.app"]
app = payload / "OpenXRay.app"
assert not any(p.is_symlink() for p in app.rglob("*"))
subprocess.run(["diff", "-qr", str(app), str(source)], check=True)
subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
helpers = app / "Contents/Helpers"
for tool, option in [("innoextract", "--version"), ("unar", "-v")]:
    subprocess.run([str(helpers / tool), option], check=True, stdout=subprocess.DEVNULL)
launcher = app / "Contents/MacOS/OpenXRay"
usage = subprocess.check_output([str(launcher), "--help"], text=True)
assert "OpenXRay" in usage and "--diagnose" in usage and "cli.usage" not in usage
assert "--benchmark" not in usage and "--show-flight" in usage
for retired in ("--benchmark", "--benchmark-sun"):
    result = subprocess.run([str(launcher), retired, "cs", "missing.sav", "unused.csv"],
                            capture_output=True, text=True, timeout=10)
    assert result.returncode == 64 and result.stdout == usage, retired
languages = {p.stem for p in (app / "Contents/Resources").glob("*.lproj")}
assert languages == {p.stem for p in (expanded / "Resources").glob("*.lproj")}
for lang in languages:
    for element in ("welcome", "conclusion"):
        name = distribution.find(element).get("file")
        page = (expanded / "Resources" / f"{lang}.lproj" / name).read_text()
        assert f'lang="{lang}"' in page and "OpenXRay" in page and "~/Applications" in page
        assert "<script" not in page.lower() and "http:" not in page and "https:" not in page
print("Installer verified", version, sorted(languages))
