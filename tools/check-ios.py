"""Offline checks for the iOS host, extension and Flutter channel contract."""
import json
from pathlib import Path
import plistlib
import re
import struct
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1] / "app"
IOS = ROOT / "ios"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def plist(name):
    return plistlib.loads((IOS / name).read_bytes())


def check():
    pbx = (IOS / "Runner.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
    refs = set(re.findall(r"\b[A-F0-9]{24}\b", pbx))
    defined = set(re.findall(r"^\s*([A-F0-9]{24})(?: /\*.*?\*/)? = \{", pbx, re.M))
    require(refs == defined, f"Unresolved project references: {refs-defined}")
    for folder in ("Runner", "Runner.xcodeproj", "Runner.xcworkspace", "RunnerTests", "ExpiryWidgets"):
        for f in (IOS / folder).rglob("*"):
            if not f.is_file() or "xcuserdata" in f.parts:
                continue
            if f.suffix in (".storyboard", ".xcscheme", ".xcworkspacedata"):
                ET.parse(f)
            if f.suffix in (".plist", ".entitlements", ".xcsettings", ".xcprivacy"):
                plistlib.loads(f.read_bytes())
            if f.suffix in (".pbxproj", ".swift", ".xcscheme", ".storyboard"):
                require("{{" not in f.read_text(encoding="utf-8"), f"Template marker in {f.name}")
            if f.suffix == ".swift":
                require("path = " + f.name + ";" in pbx, f"Missing reference: {f.name}")
    sources = {f.name for folder in ("Runner", "ExpiryWidgets", "RunnerTests")
               for f in (IOS / folder).glob("*.swift")}
    require(sources == set(re.findall(r'path = "?([\w.-]+\.swift)"?;', pbx)),
            "Swift project and source file lists differ")
    app = plist("Runner/Info.plist")
    require(app.get("NSCameraUsageDescription") and app.get("NSPhotoLibraryUsageDescription"), "Media permissions")
    require("NSAppTransportSecurity" not in app and "UIBackgroundModes" not in app, "Unexpected capabilities")
    require("expiry-local" in app["CFBundleURLTypes"][0]["CFBundleURLSchemes"], "Widget links")
    require(plist("Flutter/AppFrameworkInfo.plist")["MinimumOSVersion"] == "15.0", "Minimum OS")
    require(plist("ExpiryWidgets/Info.plist")["NSExtension"]["NSExtensionPointIdentifier"]
            == "com.apple.widgetkit-extension", "WidgetKit extension")
    ids = set(re.findall(r"PRODUCT_BUNDLE_IDENTIFIER = ([\w.-]+);", pbx))
    require(any(identifier + ".widgets" in ids for identifier in ids), "Widget bundle prefix")
    require("Embed App Extensions" in pbx and "dstSubfolderSpec = 13;" in pbx
            and "path = ExpiryWidgets.appex;" in pbx, "Widget embedding")
    swift = (IOS / "Runner/StockTimeline.swift").read_text(encoding="utf-8")
    groups = [plist(f"{target}/{target}.entitlements")["com.apple.security.application-groups"]
              for target in ("Runner", "ExpiryWidgets")]
    require(groups[0] == groups[1] and len(groups[0]) == 1 and
            f'static let group = "{groups[0][0]}"' in swift, "App Groups mismatch")
    bridge = (IOS / "Runner/DeviceBridge.swift").read_text(encoding="utf-8")
    dart = "\n".join(f.read_text(encoding="utf-8") for f in (ROOT / "lib").glob("*.dart"))
    methods = set(re.findall(r"invoke(?:Map|List)?Method(?:<[^>]+>)?\(\s*'(\w+)'", dart))
    methods = (methods - {"periodicNow", "widgets"}) | {"camera", "pick"}
    cases = set(re.findall(r'"(\w+)"', " ".join(re.findall(r"case ([^:]+):", bridge))))
    require(methods <= cases, f"Missing iOS calls: {methods-cases}")
    for name in ("expiry/device", "expiry/widget", "openWidget"):
        require(name in dart and name in bridge, f"Missing channel: {name}")
    icons = set()
    for folder in ("AppIcon.appiconset", "Ocean.appiconset", "LaunchImage.imageset"):
        path = IOS / "Runner/Assets.xcassets" / folder
        for entry in json.loads((path / "Contents.json").read_text(encoding="utf-8"))["images"]:
            image = path / entry["filename"]
            icons.add(image)
            header = image.read_bytes()[:26]
            size = int(float(entry.get("size", "96").split("x")[0]) * int(entry["scale"][0]))
            require(header.startswith(b"\x89PNG\r\n\x1a\n") and
                    struct.unpack(">II", header[16:24]) == (size, size) and header[25] == 2,
                    f"Wrong dimensions or non-RGB icon: {image.name}")
    require("ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = Ocean;" in pbx, "Alternate icon")
    print(f"PASS iOS static checks: {len(refs)} project IDs, {len(methods)} channel methods, "
          f"{len(icons)} RGB images, plists, XML, App Groups and widget embedding")


if __name__ == "__main__":
    check()
