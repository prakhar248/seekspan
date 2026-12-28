"""Inspect the two local development builds and stage only approved files."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]
WIN = ROOT / "build/windows/x64/runner/Release"
APK = ROOT / "build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
DOCS = {"docs/PRIVACY.txt", "THIRD_PARTY_NOTICES.md", "THIRD_PARTY_LICENSES.txt"}
ASSETS = DOCS | {
    "docs/brand/seekspan-mark.png", "assets/ocr/eng.traineddata",
    "AssetManifest.bin", "FontManifest.json", "NativeAssetsManifest.json",
    "NOTICES.Z", "fonts/MaterialIcons-Regular.otf",
    "packages/cupertino_icons/assets/CupertinoIcons.ttf",
    "packages/material_ui/shaders/ink_sparkle.frag",
    "shaders/ink_sparkle.frag", "shaders/stretch_effect.frag",
}
WINDOWS = {
    "seekspan.exe", "seekspan_ocr.dll", "flutter_windows.dll", "sqlite3.dll", "dartjni.dll",
    "data/app.so", "data/icudtl.dat",
} | {"data/flutter_assets/" + path for path in ASSETS}
ANDROID = {"lib/arm64-v8a/lib" + name + ".so" for name in (
    "app", "flutter", "dartjni", "sqlite3", "image_processing_util_jni",
    "surface_util_jni", "seekspan_ocr",
)} | {"assets/flutter_assets/" + path for path in ASSETS} | {
    "assets/dexopt/baseline.prof", "assets/dexopt/baseline.profm",
}
APK_ENTRY = re.compile(
    r"(?:lib|assets)/[^\\]+|res/[\w./-]+\.(?:png|xml)|"
    r"META-INF/(?:[\w.-]+\.version|services/\w+|version-control-info\.textproto|"
    r"com/android/build/gradle/app-metadata\.properties)|"
    r"kotlin/[\w/]+\.kotlin_builtins|AndroidManifest\.xml|classes\d*\.dex|"
    r"resources\.arsc|DebugProbesKt\.bin|kotlin-tooling-metadata\.json"
)


def check(condition, message):
    if not condition:
        raise ValueError(message)


def match_set(actual, expected, label):
    check(actual == expected, f"Unexpected {label} inventory: {actual ^ expected}")


def check_payload(data):
    # Defense in depth alongside the file allowlists. Never echo a match.
    check(not re.search(rb"-----BEGIN (?:ENCRYPTED |RSA |EC |OPENSSH )?PRIVATE KEY-----\s", data)
          and b"SQLite format 3\x00" != data[:16]
          and b"com.seekspan.prep152check" not in data
          and b"com.seekspan.closure3d46" not in data
          and b"SeekspanOcr PASS" not in data
          and b"com.seekspan.offline8741" not in data
          and b"com.seekspan.ocrfixture8741" not in data,
          "Possible key, fixture or database in package")


def verify_android(bt, version, code):
    def run(name, *args):
        return subprocess.check_output([str(bt / name), *args], text=True,
                                       encoding="utf-8", errors="replace")

    def xml(path):
        return run("aapt.exe", "dump", "xmltree", APK, path)

    badging = run("aapt.exe", "dump", "badging", APK)
    for token in (f"name='com.seekspan.seekspan' versionCode='{code}' versionName='{version}'",
                  "compileSdkVersion='36'", "sdkVersion:'24'", "targetSdkVersion:'36'",
                  "application-label:'Seekspan'", "native-code: 'arm64-v8a'",
                  "uses-feature-not-required: name='android.hardware.camera'",
                  "launchable-activity: name='com.seekspan.seekspan.MainActivity'"):
        check(token in badging, f"APK metadata mismatch: {token}")
    check("application-debuggable" not in badging, "Debug APK")
    match_set(set(re.findall(r"uses-permission[^:]*: name='([^']+)'", badging)), {
        "android.permission.INTERNET", "android.permission.CAMERA",
        "android.permission.CHANGE_WIFI_MULTICAST_STATE",
        "com.seekspan.seekspan.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION",
    }, "permission")
    manifest = xml("AndroidManifest.xml")
    resources = run("aapt2.exe", "dump", "resources", APK)
    expected = {("sharedpref", "saf_owners.xml"), ("sharedpref", "saf_owners.xml.bak")}
    expected.update(("file", "seekspan.db" + ext) for ext in ("", "-wal", "-shm", "-journal"))
    for attribute, name, sections in (
        ("fullBackupContent", "backup_rules", ["full-backup-content"]),
        ("dataExtractionRules", "data_extraction_rules", ["cloud-backup", "device-transfer"]),
    ):
        rid = re.search(rf"android:{attribute}\(.*?\)=@(0x\w+)", manifest)[1]
        path = re.search(rf"resource {rid} xml/{name}\s+\(\) \(file\) (\S+)", resources)[1]
        rules = xml(path)
        for section in sections:
            block = re.search(rf"E: {section} .*?(?=E: (?:cloud-backup|device-transfer)|\Z)",
                              rules, re.S)[0]
            exclusions = re.findall(r'E: exclude [^\n]+\s+A: domain="([^"]+)"[^\n]+\s+A: path="([^"]+)"', block)
            match_set(set(exclusions), expected, section)
    signature = run("apksigner.bat", "verify", "--verbose", "--print-certs", APK)
    check("Number of signers: 1" in signature and "CN=Android Debug" in signature and
          "Verified using v2 scheme (APK Signature Scheme v2): true" in signature,
          "Expected one v2 development signer")
    print(re.search(r"Signer #1 certificate SHA-256 digest: \w+", signature)[0])
    with zipfile.ZipFile(APK) as apk:
        names = apk.namelist()
        check(len(set(names)) == len(names), "Duplicate APK entry")
        match_set({p for p in names if p.startswith(("assets/", "lib/"))}, ANDROID, "APK runtime")
        for name in names:
            check(APK_ENTRY.fullmatch(name)
                  and ".." not in name.split("/")
                  and not re.search(r"(?i)(?:fixture|\.db(?:-.+)?$|\.pdb$|\.jks$|\.key$|\.pem$|\.p12$|\.keystore$)", name),
                  f"Review unexpected APK entry {name}")
            check_payload(apk.read(name))
        return verify_assets(lambda path: apk.read("assets/flutter_assets/" + path))


def verify_assets(read):
    for doc in DOCS:
        check(read(doc) == (ROOT / doc).read_bytes(), f"Stale document {doc}")
    notices = gzip.decompress(read("NOTICES.Z"))
    check(b"Flutter" in notices and b"sqlite3" in notices, "Missing Flutter notices")
    check(hashlib.sha256(read("assets/ocr/eng.traineddata")).hexdigest() ==
          "7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2",
          "Unexpected OCR model")
    return notices


def windows_files():
    files = set()
    for path in WIN.rglob("*"):
        check(not path.is_symlink() and not path.is_junction(), "Unexpected Windows link")
        if path.is_file():
            files.add(path.relative_to(WIN).as_posix())
    # Flutter's extra root build manifest can contain an absolute host path.
    match_set(files - {"native_assets.json"}, WINDOWS, "Windows runtime")
    assets = WIN / "data/flutter_assets"
    manifest = json.loads((assets / "NativeAssetsManifest.json").read_bytes())
    check(manifest["native-assets"]["windows_x64"]["package:sqlite3/src/ffi/libsqlite3.g.dart"]
          == ["absolute", "sqlite3.dll"], "Non-portable SQLite binding")
    return verify_assets(lambda path: (assets / path).read_bytes())


def package(output, tools):
    version, code = re.search(r"^version: ([^+\s]+)\+(\d+)$",
                              (ROOT / "pubspec.yaml").read_text(encoding="utf-8"), re.M).groups()
    build = f"{version}+{code}"
    check(re.fullmatch(r"[0-9A-Za-z.-]+\+\d+", build), "Unexpected version")
    win_version = subprocess.check_output([
        "pwsh", "-NoProfile", "-Command",
        "$app = Get-Item -LiteralPath 'build/windows/x64/runner/Release/seekspan.exe'; "
        "if ((Get-AuthenticodeSignature $app.FullName).Status -ne 'NotSigned' -or "
        "$app.VersionInfo.CompanyName -cne 'com.seekspan' -or "
        "$app.VersionInfo.ProductName -cne 'seekspan') { exit 1 }; "
        "$app.VersionInfo.ProductVersion"
    ], cwd=ROOT, text=True).strip()
    check(win_version == build, "Windows version mismatch")
    notices = windows_files()
    check(notices == verify_android(tools, version, code), "Platform notices differ")
    # Copy only the reviewed files. Never include the whole build directory.
    members = {name: (WIN / name).read_bytes() for name in WINDOWS}
    members.update({doc: (ROOT / doc).read_bytes() for doc in DOCS})
    members["READ_ME_FIRST.txt"] = (ROOT / "docs/WINDOWS.txt").read_bytes()
    members["FLUTTER_NOTICES.txt"] = notices
    for data in members.values():
        check_payload(data)
    output.mkdir(parents=True, exist_ok=False)
    stem = f"Seekspan-{build}-internal"
    archive = output / f"{stem}-windows-x64.zip"
    android = output / f"{stem}-android-arm64.apk"
    with zipfile.ZipFile(archive, "x") as z:
        for name, data in sorted(members.items()):
            z.writestr(zipfile.ZipInfo(name), data, compress_type=zipfile.ZIP_DEFLATED,
                       compresslevel=9)
    with zipfile.ZipFile(archive) as z:
        match_set(set(z.namelist()), set(members), "ZIP")
        check(all(z.read(k) == v for k, v in members.items()), "Windows verification failed")
    android.write_bytes(APK.read_bytes())
    check(android.read_bytes() == APK.read_bytes(), "APK copy failed")
    lines = [f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n"
             for p in (archive, android)]
    (output / "SHA256SUMS.txt").write_bytes("".join(lines).encode())
    print("".join(lines), end="")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new output directory")
    parser.add_argument("--tools", type=Path, default=Path(os.environ.get(
        "ANDROID_HOME", str(Path.home() / "AppData/Local/Android/sdk"))) / "build-tools/36.0.0")
    args = parser.parse_args()
    package(args.output, args.tools)
