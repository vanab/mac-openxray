"""Check the manual String Catalog and the exact strings compiled into the launcher."""
import json
from pathlib import Path
import plistlib
import re
import sys

root = Path(__file__).resolve().parents[1]
catalog = json.loads((root / "Resources/Localizable.xcstrings").read_text())
languages = {"en", "ru", "uk", "de", "pl"}
assert catalog["sourceLanguage"] == "en"
keys = catalog["strings"]
assert not any(k.startswith("test.") or k == "actions.report" for k in keys)
for code in languages:
    usage = keys["cli.usage"]["localizations"][code]["stringUnit"]["value"]
    assert "--benchmark" not in usage and "--show-flight" in usage, code
sources = "\n".join(p.read_text() for folder in ("Core", "Launcher")
                    for p in (root / folder).glob("*.swift"))
# Enum values back the on-disk preferences. Test every generated key as well.
dynamic = {
    "game": "soc cs cop", "map": "soc cs cop", "screen": "internalDisplay primary window",
    "preset": "maximum uncapped custom", "distance": "original extended far",
}
used = {f"{base}.{value}" for base, values in dynamic.items() for value in values.split()}
key_pattern = "|".join(sorted({k.split(".")[0] for k in keys}))
used.update(re.findall(r'"((?:' + key_pattern + r')\.[a-zA-Z0-9]+)"', sources))
used.difference_update({"folder.fill", "flight.txt", "flight.csv", "flight.log"})
assert not used - keys.keys(), f"Unknown messages: {used - keys.keys()}"
assert not keys.keys() - used, f"Unused messages: {keys.keys() - used}"
for key, entry in keys.items():
    translations = entry["localizations"]
    assert translations.keys() == languages, key
    variables = None
    for language, localized in translations.items():
        unit = localized["stringUnit"]
        value = unit["value"]
        assert unit["state"] == "translated" and value.strip(), (key, language)
        found = sorted(re.findall(r"%([1-9])\$@", value))
        assert len(found) == value.count("%"), (key, language)
        assert found == [str(i+1) for i in range(len(found))], (key, language, found)
        if variables is not None:
            assert variables == found, (key, language)
        variables = found
        if language in ("en", "de", "pl"):
            assert not re.search("[А-Яа-яІЇієїґЁё]", value), (key, language)
if len(sys.argv) > 1:
    compiled = Path(sys.argv[1])
    assert {p.stem for p in compiled.glob("*.lproj")} == languages
    for language in languages:
        strings = plistlib.loads((compiled / f"{language}.lproj/Localizable.strings").read_bytes())
        assert strings == {k: v["localizations"][language]["stringUnit"]["value"] for k, v in keys.items()}, language
print(f"Launcher catalog verified · {len(keys)} messages × {len(languages)} languages")
