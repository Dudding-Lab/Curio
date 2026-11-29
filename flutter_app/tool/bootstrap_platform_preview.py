#!/usr/bin/env python3
"""Generate one disposable Flutter runner, preserving Konvuela's Dart sources.

This is a reproducible *preview* scaffold, NOT a signed production runner.
Requires a verified Flutter SDK and Python 3 (standard library only).
Use from a clean checkout; generated native folders are deliberately not
committed. Never supply real Supabase credentials to preview build jobs.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

from konvuela_splash import apply_splash

PROJECT = Path(__file__).resolve().parents[1]
BRANDING = PROJECT.parent / 'branding'
SUPPORTED = {
    "android": "android/app/src/main/AndroidManifest.xml",
    "ios": "ios/Runner/Info.plist",
    "web": "web/index.html",
}
# Preserve all existing Flutter source, tests and visual assets, including
# future approved brand-kit files. Platform generation must not redesign them.
PROTECTED_FILES = ("pubspec.yaml", "pubspec.lock", "analysis_options.yaml", "l10n.yaml")
PROTECTED_TREES = ("lib", "test", "integration_test", "assets", "fonts", "tool")
ORGANIZATION = "app.konvuela"
FLUTTER_PROJECT_NAME = "curio"  # Legacy Dart package name, not app branding.
DISPLAY_NAME = "Konvuela"


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def protected_snapshot(project: Path) -> dict[str, str]:
    paths = [project / name for name in PROTECTED_FILES
             if (project / name).is_file()]
    for name in PROTECTED_TREES:
        folder = project / name
        if folder.is_dir():
            paths.extend(
                path for path in folder.rglob("*")
                if path.is_file()
                and "__pycache__" not in path.parts
                and path.suffix != ".pyc"
            )
    return {path.relative_to(project).as_posix(): digest(path)
            for path in sorted(paths)}


def verify_protected_snapshot(project: Path, before: dict[str, str]) -> None:
    for filename, expected in before.items():
        path = project / filename
        if not path.is_file() or digest(path) != expected:
            raise RuntimeError(f"flutter create unexpectedly changed {filename}")


def replace_once(content: str, pattern: str, new, path: Path) -> str:
    result, count = re.subn(pattern, new, content, count=1)
    if count != 1:
        raise RuntimeError(f"Unexpected Flutter template at {path.name}: {pattern}")
    return result


# All app-private backup domains, including device-protected storage.
ANDROID_BACKUP_DOMAINS = (
    "root", "file", "database", "sharedpref", "external",
    "device_root", "device_file", "device_database", "device_sharedpref",
)
ANDROID_NS = "{http://schemas.android.com/apk/res/android}"
ANDROID_BACKUP_ATTRIBUTES = {
    "allowBackup": "false",
    "fullBackupContent": "@xml/konvuela_backup_rules",
    "dataExtractionRules": "@xml/konvuela_data_extraction_rules",
}


def harden_android_backup(path: Path) -> None:
    # Fail rather than overwrite a conflicting template policy.
    content = path.read_text()
    application = ET.fromstring(content).find("application")
    if application is None:
        raise RuntimeError("Missing Android application element")
    for attribute in ANDROID_BACKUP_ATTRIBUTES:
        if ANDROID_NS + attribute in application.attrib:
            raise RuntimeError(f"Existing Android backup attribute: {attribute}")

    attributes = "".join(
        f'\n        android:{name}="{value}"'
        for name, value in ANDROID_BACKUP_ATTRIBUTES.items()
    )
    content = replace_once(
        content, r"<application(?=\s|>)",
        lambda match: match.group(0) + attributes, path,
    )

    def exclusions(parent: ET.Element) -> None:
        for domain in ANDROID_BACKUP_DOMAINS:
            ET.SubElement(parent, "exclude", {"domain": domain, "path": "."})

    legacy = ET.Element("full-backup-content")
    exclusions(legacy)
    modern = ET.Element("data-extraction-rules")
    exclusions(ET.SubElement(modern, "cloud-backup"))
    exclusions(ET.SubElement(modern, "device-transfer"))

    resource_dir = path.parent / "res/xml"
    resource_dir.mkdir(parents=True, exist_ok=True)
    documents = {
        resource_dir / "konvuela_backup_rules.xml": legacy,
        resource_dir / "konvuela_data_extraction_rules.xml": modern,
    }
    if any(resource.exists() for resource in documents):
        raise RuntimeError("Refusing to overwrite existing Android backup rules")
    for resource, root in documents.items():
        ET.indent(root, space="    ")
        with resource.open("xb") as output:
            ET.ElementTree(root).write(
                output, encoding="utf-8", xml_declaration=True,
            )
    path.write_text(content)


def brand_android() -> None:
    path = PROJECT / SUPPORTED["android"]
    content = path.read_text()
    content = replace_once(
        content, r'android:label="[^"]+"',
        'android:label="Konvuela"', path,
    )
    # Release builds must explicitly request networking for Supabase.
    # The debug runner has its own Internet permission, which is not enough.
    if 'android.permission.INTERNET' not in content:
        content = replace_once(
            content, r"(<manifest\b[^>]*>)",
            r'\1\n    <uses-permission android:name="android.permission.INTERNET"/>',
            path,
        )
    path.write_text(content)
    if content.count('android.permission.INTERNET') != 1:
        raise RuntimeError("Expected exactly one main-manifest Internet permission")
    harden_android_backup(path)


def brand_web() -> None:
    manifest_path = PROJECT / "web/manifest.json"
    manifest = json.loads(manifest_path.read_text())
    manifest["name"] = DISPLAY_NAME
    manifest["short_name"] = DISPLAY_NAME
    manifest["description"] = "Sammlungen und Objekte gemeinsam organisieren"
    manifest_path.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n"
    )
    index = PROJECT / SUPPORTED["web"]
    text = index.read_text()
    text = replace_once(text, r"<title>[^<]*</title>", "<title>Konvuela</title>", index)
    text = re.sub(
        r'(<meta name="apple-mobile-web-app-title" content=")[^"]*(")',
        r'\1Konvuela\2', text,
    )
    index.write_text(text)


def brand_ios() -> None:
    path = PROJECT / SUPPORTED["ios"]
    with path.open("rb") as source:
        info = plistlib.load(source)
    info["CFBundleDisplayName"] = DISPLAY_NAME
    info["CFBundleName"] = DISPLAY_NAME
    # iOS privacy strings required for the app's image_picker pathways.
    info["NSCameraUsageDescription"] = (
        "Konvuela verwendet die Kamera, um Objekte deiner Sammlung zu fotografieren."
    )
    info["NSPhotoLibraryUsageDescription"] = (
        "Konvuela verwendet ausgewählte Fotos, um deine Objekte zu dokumentieren."
    )
    with path.open("wb") as output:
        plistlib.dump(info, output, sort_keys=False)


def apply_approved_icons(platform: str) -> None:
    """Only called for a freshly generated disposable native runner."""
    icon_dir = BRANDING / "icons"
    if platform == "android":
        source = icon_dir / "android/res"
        target = PROJECT / "android/app/src/main/res"
        if not source.is_dir():
            raise RuntimeError("Missing approved Android icon resources")
        shutil.copytree(source, target, dirs_exist_ok=True)
    elif platform == "ios":
        source = icon_dir / "ios/AppIcon.appiconset"
        target = PROJECT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
        if not (source / "Contents.json").is_file() or not target.is_dir():
            raise RuntimeError("Missing approved or generated iOS icon set")
        shutil.rmtree(target)
        shutil.copytree(source, target)
    elif platform == "web":
        source = icon_dir / "web"
        web = PROJECT / "web"
        target = web / "icons"
        target.mkdir(exist_ok=True)
        for filename in ("icon-192.png", "icon-512.png", "icon-maskable-512.png"):
            shutil.copyfile(source / filename, target / filename)
        for filename in ("favicon.svg", "favicon.ico", "apple-touch-icon.png"):
            shutil.copyfile(source / filename, web / filename)
        shutil.copyfile(source / "favicon-32.png", web / "favicon.png")
        manifest_path = web / "manifest.json"
        manifest = json.loads(manifest_path.read_text())
        approved = json.loads((source / "manifest-icons.example.json").read_text())
        manifest.update({key: approved[key] for key in
                         ("theme_color", "background_color", "icons")})
        # Relative paths work on subpath-hosted Flutter Web installations.
        for entry in manifest["icons"]:
            entry["src"] = entry["src"].lstrip("/")
        manifest_path.write_text(json.dumps(manifest, indent=2) + "\n")
        index = web / "index.html"
        html = index.read_text()
        html = replace_once(
            html, r'<link rel="icon"[^>]*>',
            '<link rel="icon" type="image/svg+xml" href="favicon.svg">\n'
            '  <link rel="alternate icon" href="favicon.ico">', index,
        )
        html = re.sub(
            r'(<link rel="apple-touch-icon" href=")[^"]*(")',
            r'\1apple-touch-icon.png\2', html,
        )
        index.write_text(html)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("platform", choices=sorted(SUPPORTED))
    args = parser.parse_args()

    os.chdir(PROJECT)
    if not (PROJECT / "pubspec.yaml").exists():
        raise RuntimeError("Expected existing Konvuela Flutter app")
    pubspec = (PROJECT / "pubspec.yaml").read_text()
    if not re.search(r"(?m)^name:\s+curio\s*$", pubspec):
        raise RuntimeError("Legacy Dart project name changed; update bootstrap intentionally")
    platform_folder = PROJECT / args.platform
    if platform_folder.exists():
        raise RuntimeError(
            f"{args.platform}/ already exists: refusing to overwrite hand-edited native files"
        )

    before = protected_snapshot(PROJECT)
    subprocess.run(
        [
            "flutter", "create", f"--platforms={args.platform}",
            f"--org={ORGANIZATION}", f"--project-name={FLUTTER_PROJECT_NAME}",
            "--no-pub", ".",
        ],
        check=True,
        cwd=PROJECT,
    )
    verify_protected_snapshot(PROJECT, before)
    if not (PROJECT / SUPPORTED[args.platform]).exists():
        raise RuntimeError(f"Missing generated {args.platform} platform runner")

    {
        "android": brand_android,
        "ios": brand_ios,
        "web": brand_web,
    }[args.platform]()
    apply_approved_icons(args.platform)
    apply_splash(PROJECT, BRANDING, args.platform)
    verify_protected_snapshot(PROJECT, before)
    print(
        f"Konvuela {args.platform} preview scaffold generated; "
        "existing Flutter application sources unchanged. NOT RELEASE SIGNED."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
