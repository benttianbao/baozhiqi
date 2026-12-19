"""Run on Windows and Mac. These fixtures do not start a simulator."""
from pathlib import Path
import plistlib
import re
from runpy import run_path
from tempfile import TemporaryDirectory
import unittest

static = run_path(str(Path(__file__).with_name("check-ios.py")))
runner = run_path(str(Path(__file__).with_name("verify-ios-simulator.py")))


class CheckTools(unittest.TestCase):
    def test_matching_bundles_and_version_drift(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            extension = root / "PlugIns/ExpiryWidgets.appex"
            extension.mkdir(parents=True)
            name, build = static["release"]()
            data = {"CFBundleIdentifier": "local.test", "CFBundleVersion": build,
                    "CFBundleShortVersionString": name}
            (root / "Info.plist").write_bytes(plistlib.dumps(data))
            data["CFBundleIdentifier"] += ".widgets"
            file = extension / "Info.plist"
            file.write_bytes(plistlib.dumps(data))
            static["check_product"](root)
            for key in data:
                file.write_bytes(plistlib.dumps({**data, key: "invalid"}))
                with self.assertRaises(ValueError):
                    static["check_product"](root)

    def test_simulator_choice(self):
        phone = "com.apple.CoreSimulator.SimDeviceType.iPhone-13"
        model = {"deviceTypeIdentifier": phone, "udid": "available"}
        source = {"iOS-14-5": [model], "iOS-15-0": [model],
                  "iOS-18-0": [{**model, "isAvailable": False}]}
        self.assertEqual(runner["template"](source, None), (phone, "iOS-15-0"))
        with self.assertRaises(RuntimeError):
            runner["template"](source, "unknown")

    def test_complete_report_with_unique_case_ids(self):
        reports = ["PASS bridge version"]
        for stage, name in (("S2", "phase"), ("S3", "third")):
            source = (runner["APP"] / "test" / (name + "_cases.dart")).read_text(encoding="utf-8")
            body = source.split("const " + name + "Ids = [")[1].split("];")[0]
            for case in body.strip().strip(",").split(","):
                self.assertTrue(re.fullmatch(r"[\w']+", case.strip()))
                reports.append("PASS " + stage + "-" + case.strip().strip("'"))
        verify = runner["verify_report"]
        self.assertFalse(verify(reports, "version"))
        self.assertTrue(verify(reports + ["COMPLETE"], "version"))
        for bad in (reports[:-1], reports + reports[-1:], reports + ["FAIL bridge"]):
            with self.assertRaises(RuntimeError):
                verify(bad + ["COMPLETE"], "version")
        with self.assertRaises(RuntimeError):
            verify(reports + ["COMPLETE"], "old")


if __name__ == "__main__":
    unittest.main()
