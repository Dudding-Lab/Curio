"""Install approved splash assets into freshly generated Flutter runners."""
from __future__ import annotations

import json
from pathlib import Path
import shutil
import xml.etree.ElementTree as ET

LIGHT = "#F6F9F8"
DARK = "#123C40"
MODES = ("light", "dark")
ANDROID = "http://schemas.android.com/apk/res/android"


def source_symbol(branding: Path, mode: str) -> Path:
    path = branding / "splash" / f"konvuela-splash-symbol-{mode}.png"
    if not path.is_file() or path.read_bytes()[:8] != b"\x89PNG\r\n\x1a\n":
        raise RuntimeError(f"Missing original Konvuela splash PNG: {path}")
    return path


def write_xml(path: Path, root: ET.Element) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    ET.indent(root, space="    ")
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


def android_splash(project: Path, branding: Path) -> None:
    # Only generated runners are supported. Keep the Flutter launch/normal
    # theme names and their other settings (including edge-to-edge options).
    res = project / "android/app/src/main/res"
    ET.register_namespace("android", ANDROID)
    ns = "{" + ANDROID + "}"
    for mode, suffix, color in (("light", "", LIGHT), ("dark", "-night", DARK)):
        bitmap = res / f"drawable{suffix}-xhdpi/konvuela_splash_symbol.png"
        bitmap.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source_symbol(branding, mode), bitmap)
        colors = ET.Element("resources")
        ET.SubElement(colors, "color", name="konvuela_splash_background").text = color
        write_xml(res / f"values{suffix}/konvuela_splash_colors.xml", colors)
        layer = ET.Element("layer-list")
        ET.SubElement(layer, "item", {ns + "drawable": "@color/konvuela_splash_background"})
        item = ET.SubElement(layer, "item")
        ET.SubElement(item, "bitmap", {
            ns + "gravity": "center", ns + "src": "@drawable/konvuela_splash_symbol",
        })
        # Existing v21 launch_background overrides the base resource, so
        # replace the generated variants as well.
        write_xml(res / f"drawable{suffix}/launch_background.xml", layer)
        write_xml(res / f"drawable{suffix}-v21/launch_background.xml", layer)
        base = res / f"values{suffix}/styles.xml"
        if not base.is_file():
            raise RuntimeError(f"Missing generated launch theme: {base}")
        root = ET.parse(base).getroot()
        launch = root.find("style[@name='LaunchTheme']")
        normal = root.find("style[@name='NormalTheme']")
        if launch is None or normal is None:
            raise RuntimeError(f"Unexpected generated styles: {base}")
        def put(style, key, value):
            node = style.find(f"item[@name='{key}']")
            if node is None:
                node = ET.SubElement(style, "item", name=key)
            node.text = value
        put(launch, "android:windowBackground", "@drawable/launch_background")
        put(normal, "android:windowBackground", "@color/konvuela_splash_background")
        write_xml(base, root)
        # Android 12+ owns the system splash and applies its icon mask.
        # Use the approved adaptive launcher artwork, not a full-screen bitmap.
        v31 = res / f"values{suffix}-v31/styles.xml"
        modern = ET.parse(v31).getroot() if v31.exists() else ET.parse(base).getroot()
        launch = modern.find("style[@name='LaunchTheme']")
        normal = modern.find("style[@name='NormalTheme']")
        if launch is None or normal is None:
            raise RuntimeError(f"Unexpected API 31 styles: {v31}")
        put(launch, "android:windowBackground", "@color/konvuela_splash_background")
        put(launch, "android:windowSplashScreenBackground", "@color/konvuela_splash_background")
        put(launch, "android:windowSplashScreenAnimatedIcon", "@mipmap/ic_launcher")
        put(normal, "android:windowBackground", "@color/konvuela_splash_background")
        write_xml(v31, modern)


def rgb_components(color: str) -> dict[str, str]:
    return {key: f"{int(color[i:i+2], 16) / 255:.9f}"
            for key, i in (("red", 1), ("green", 3), ("blue", 5))}


def ios_splash(project: Path, branding: Path) -> None:
    runner = project / "ios/Runner"
    catalog = runner / "Assets.xcassets"
    images = catalog / "LaunchImage.imageset"
    if not images.is_dir():
        raise RuntimeError("Expected generated LaunchImage image set")
    storyboard = runner / "Base.lproj/LaunchScreen.storyboard"
    root = ET.parse(storyboard).getroot()
    view = root.find(".//viewController/view")
    resources = root.find("resources")
    if view is None or resources is None:
        raise RuntimeError("Unexpected iOS launch storyboard")
    image = view.find(".//imageView[@image='LaunchImage']")
    background = view.find("color[@key='backgroundColor']")
    definition = resources.find("image[@name='LaunchImage']")
    if image is None or background is None or definition is None:
        raise RuntimeError("Missing generated iOS launch elements")
    # The approved 320px PNG is presented at 160pt (2x), without recoloring.
    shutil.rmtree(images)
    images.mkdir()
    entries = []
    for mode in MODES:
        filename = f"konvuela-{mode}.png"
        shutil.copyfile(source_symbol(branding, mode), images / filename)
        entry = {"idiom": "universal", "filename": filename, "scale": "2x"}
        if mode == "dark":
            entry["appearances"] = [{"appearance": "luminosity", "value": "dark"}]
        entries.append(entry)
    info = {"author": "xcode", "version": 1}
    (images / "Contents.json").write_text(json.dumps({"images": entries, "info": info}, indent=2))
    colors = catalog / "KonvuelaSplashBackground.colorset"
    colors.mkdir(exist_ok=False)
    entries = []
    for mode, color in (("light", LIGHT), ("dark", DARK)):
        entry = {"idiom": "universal", "color": {"color-space": "srgb",
                 "components": {"alpha": "1.000", **rgb_components(color)}}}
        if mode == "dark":
            entry["appearances"] = [{"appearance": "luminosity", "value": "dark"}]
        entries.append(entry)
    (colors / "Contents.json").write_text(json.dumps({"colors": entries, "info": info}, indent=2))
    image.set("contentMode", "scaleAspectFit")
    definition.set("width", "160")
    definition.set("height", "160")
    background.attrib.clear()
    background.attrib.update({"key": "backgroundColor", "name": "KonvuelaSplashBackground"})
    named = ET.SubElement(resources, "namedColor", name="KonvuelaSplashBackground")
    ET.SubElement(named, "color", {"alpha": "1", "colorSpace": "custom",
                  "customColorSpace": "sRGB", **rgb_components(LIGHT)})
    write_xml(storyboard, root)


def web_splash(project: Path, branding: Path) -> None:
    web = project / "web"
    index = web / "index.html"
    html = index.read_text()
    if html.count("</head>") != 1 or html.count("<body>") != 1 or "konvuela-splash" in html:
        raise RuntimeError("Unexpected or already branded web template")
    target = web / "splash"
    target.mkdir(exist_ok=False)
    for mode in MODES:
        shutil.copyfile(source_symbol(branding, mode), target / f"{mode}.png")
    css = """<style>
      #konvuela-splash { position: fixed; inset: 0; z-index: 9999;
        display: grid; place-items: center; background: #F6F9F8; }
      #konvuela-splash img { display: block; width: min(160px, 50vw);
        height: auto; }
      @media (prefers-color-scheme: dark) {
        #konvuela-splash { background: #123C40; }
      }
    </style>"""
    markup = """<div id="konvuela-splash" role="status" aria-label="Konvuela wird geladen">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="splash/dark.png">
        <img src="splash/light.png" width="160" height="160" alt="">
      </picture>
    </div>
    <script>
      window.addEventListener('flutter-first-frame', function () {
        requestAnimationFrame(function () {
          requestAnimationFrame(function () {
            document.getElementById('konvuela-splash')?.remove();
          });
        });
      }, { once: true });
    </script>"""
    html = html.replace("</head>", css + "\n</head>")
    html = html.replace("<body>", "<body>\n" + markup, 1)
    index.write_text(html)


def apply_splash(project: Path, branding: Path, platform: str) -> None:
    for mode in MODES:
        source_symbol(branding, mode)
    {"android": android_splash, "ios": ios_splash, "web": web_splash}[platform](
        project, branding)
