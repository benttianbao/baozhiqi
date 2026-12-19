"""Run shared database cases in a new disposable iOS simulator only."""
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import uuid

APP = Path(__file__).resolve().parents[1] / "app"


def sim(*args, **kwargs):
    return subprocess.run(["xcrun", "simctl", *args], check=True, text=True,
                          stdout=subprocess.PIPE, **kwargs).stdout.strip()


def template(devices, preferred):
    choices = []
    for runtime, rows in devices.items():
        version = re.search(r"iOS-(\d+)-(\d+)", runtime)
        if not version or int(version[1]) < 15:
            continue
        for row in rows:
            if preferred and row["udid"] != preferred:
                continue
            model = row.get("deviceTypeIdentifier", "")
            if ".iPhone-" in model and row.get("isAvailable", True):
                choices.append((int(version[1]), int(version[2]), model, runtime))
    if not choices:
        raise RuntimeError("No compatible iPhone simulator template")
    return max(choices)[2:]


def verify_report(lines, version):
    if any(line.startswith("FAIL ") for line in lines):
        raise RuntimeError(lines[-1])
    if not lines or lines[-1] != "COMPLETE":
        return False
    expected = {"PASS bridge " + version}
    for prefix, file, name in [("S2", "phase_cases", "phaseIds"), ("S3", "third_cases", "thirdIds")]:
        dart = (APP / "test" / (file + ".dart")).read_text(encoding="utf-8")
        values = re.search(r"const " + name + r" = \[(.*?)\];", dart, re.S)[1]
        ids = re.findall(r"'(\w+)'", values) if prefix == "S3" else re.findall(r"\d+", values)
        if not ids:
            raise RuntimeError("Missing case IDs for " + prefix)
        expected.update("PASS " + prefix + "-" + case for case in ids)
    if set(lines[:-1]) != expected or len(lines) != len(expected) + 1:
        raise RuntimeError("Simulator report mismatch: " + str(sorted(expected - set(lines))))
    return True


def run():
    if sys.platform != "darwin":
        sys.exit("Run this check on macOS")
    model, runtime = template(json.loads(sim("list", "devices", "available", "-j"))["devices"],
                              os.getenv("SIMULATOR_UDID"))
    with tempfile.TemporaryDirectory(prefix="expiry-simulator-") as temp:
        # Keep the test entry point and generated Xcode configuration out of the main checkout.
        work = Path(temp) / "app"
        for name in ("lib", "test", "ios"):
            shutil.copytree(APP / name, work / name, ignore=shutil.ignore_patterns(
                "Pods", ".symlinks", "xcuserdata", "ephemeral", "Generated.xcconfig",
                "flutter_export_environment.sh", "GeneratedPluginRegistrant.*", "Flutter.podspec"))
        for name in ("pubspec.yaml", "pubspec.lock"):
            shutil.copy2(APP / name, work / name)
        subprocess.run(["flutter", "pub", "get", "--offline"], cwd=work, check=True)
        subprocess.run(["flutter", "build", "ios", "--simulator", "--debug", "--no-pub",
                        "--target=test/ios_device.dart"], cwd=work, check=True)
        product = work / "build/ios/iphonesimulator/Runner.app"
        bundle = plistlib.loads((product / "Info.plist").read_bytes())["CFBundleIdentifier"]
        version = re.search(r"(?m)^version:\s*([\d.]+)\+", (work / "pubspec.yaml").read_text(encoding="utf-8"))[1]
        created = sim("create", "Expiry QA " + uuid.uuid4().hex[:8], model, runtime)
        # Never boot, install on, shut down or remove the template simulator.
        if not re.fullmatch(r"[A-Fa-f0-9-]{36}", created):
            raise RuntimeError("Could not identify newly created simulator")
        try:
            sim("bootstatus", created, "-b", timeout=240)
            sim("install", created, str(product), timeout=120)
            sim("launch", created, bundle, env={**os.environ, "SIMCTL_CHILD_EXPIRY_SIM_CHECK": "1"})
            data = Path(sim("get_app_container", created, bundle, "data"))
            report = data / "Library/Application Support/Inventory/sim-check.log"
            output = APP / "build/ios-check/sim-check.log"
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_text("RUNNING\n", encoding="utf-8")
            for _ in range(300):
                if report.is_file():
                    body = report.read_text(encoding="utf-8")
                    output.write_text(body, encoding="utf-8")
                    lines = body.splitlines()
                    if body.endswith("\n") and verify_report(lines, version):
                        print("PASS iOS device bridge and", len(lines)-2, "SQLite cases")
                        return
                time.sleep(1)
            raise RuntimeError("Simulator timed out, see build/ios-check/sim-check.log")
        finally:
            try:
                sim("shutdown", created)
            finally:
                sim("delete", created)


if __name__ == "__main__":
    run()
