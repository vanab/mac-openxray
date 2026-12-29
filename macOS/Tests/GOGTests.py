"""Exercise installer selection, file filtering and failed imports without running an installer."""
import hashlib
import runpy
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

module = runpy.run_path(str(Path(__file__).resolve().parents[1] / "scripts/import-gog.py"))


class GOGTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.source = self.root / "Антология [GOG]"
        self.target = self.root / "Games" / "Installed"

    def setup_files(self, game):
        title, name, _ = module["GAMES"][game]
        directory = self.source / ("S.T.A.L.K.E.R. - " + title + " v1")
        directory.mkdir(parents=True)
        exe = directory / name
        exe.write_bytes(b"offline installer")
        for i in range(1, 3 if game == "cop" else 2):
            exe.with_name(f"{exe.stem}-{i}.bin").write_bytes(b"data")
        return exe

    def test_russian_installer_and_all_parts(self):
        for game in ("soc", "cop"):
            exe = self.setup_files(game)
            for source in (exe, exe.parent, self.source):
                self.assertEqual(module["installer"](source, game), exe.resolve())
            exe.with_name(f"{exe.stem}-{2 if game == 'cop' else 1}.bin").unlink()
            with self.assertRaises(ValueError):
                module["installer"](self.source, game)

    def test_unexpected_manifest(self):
        correct = "24 MD5 " + "1" * 32 + " gamedata.db0\n"
        for text in ("", correct * 2, correct.replace("24 ", "8 "), correct.replace("111", "xy")):
            with patch("subprocess.check_output", return_value=text), self.assertRaises(ValueError):
                module["manifest"](["dummy"], "setup.exe", ["gamedata.db0"])

    def fake_import(self, game, corrupt=False):
        exe = self.setup_files(game)
        names = module["GAMES"][game][2]
        payload = b"example game archive"
        digest = hashlib.md5(payload).hexdigest()
        listing = "".join(f"{len(payload)} MD5 {digest} {n}\n" for n in names + ["bin/game.exe", "mp/extra.db"])

        def extract(args, check):
            self.assertTrue(check)
            self.assertEqual(args[0], "fake-innoextract")
            self.assertIn("ru-RU", args)
            self.assertEqual(args[-1], str(exe.resolve()))
            requested = [args[i + 1] for i, arg in enumerate(args) if arg == "-I"]
            self.assertEqual(requested, names)
            for n in requested:
                file = Path(args[args.index("-d") + 1]) / n
                file.parent.mkdir(exist_ok=True, parents=True)
                file.write_bytes(b"x" * len(payload) if corrupt and n == names[-1] else payload)

        with patch("shutil.which", return_value="fake-innoextract"), \
                patch("subprocess.check_output", return_value=listing), patch("subprocess.run", side_effect=extract), \
                patch("builtins.print"):
            module["install"](game, self.source, self.target, False)
        files = {str(p.relative_to(self.target)) for p in self.target.rglob("*") if p.is_file()}
        self.assertEqual(files, set(names))
        self.assertEqual(exe.read_bytes(), b"offline installer")

    def test_only_soc_databases(self):
        self.fake_import("soc")

    def test_only_cop_single_player(self):
        self.fake_import("cop")

    def test_bad_last_file_leaves_no_partial_install(self):
        with self.assertRaisesRegex(ValueError, "контрольная сумма"):
            self.fake_import("soc", corrupt=True)
        self.assertEqual(list(self.target.parent.iterdir()), [])

    def test_existing_destination_untouched(self):
        self.target.mkdir(parents=True)
        original = self.target / "original"
        original.write_bytes(b"preserve")
        with self.assertRaisesRegex(ValueError, "уже существует"):
            module["install"]("cop", self.source, self.target, False)
        self.assertEqual(original.read_bytes(), b"preserve")


if __name__ == "__main__":
    unittest.main()
