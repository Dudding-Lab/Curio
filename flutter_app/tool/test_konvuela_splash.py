"""Contract tests for the three generated splash implementations."""
import json
from pathlib import Path
import tempfile
import unittest
import xml.etree.ElementTree as ET

from konvuela_splash import apply_splash, LIGHT, DARK

BRANDING = Path(__file__).resolve().parents[2] / "branding"
NS = "{http://schemas.android.com/apk/res/android}"


class SplashContract(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.project = Path(temp.name)

    def put(self, path, content):
        path = self.project / path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
        return path

    def original(self, mode):
        return (BRANDING / "splash" / f"konvuela-splash-symbol-{mode}.png").read_bytes()

    def test_android_legacy_and_api31_keep_native_themes(self):
        styles = """<resources>
        <style name="LaunchTheme" parent="@android:style/Theme.Light.NoTitleBar">
            <item name="android:windowBackground">@drawable/launch_background</item>
            <item name="android:windowActionModeOverlay">true</item>
        </style>
        <style name="NormalTheme" parent="@android:style/Theme.Light.NoTitleBar">
            <item name="android:windowBackground">?android:colorBackground</item>
        </style></resources>"""
        res = "android/app/src/main/res"
        for suffix in ("", "-night"):
            self.put(f"{res}/values{suffix}/styles.xml", styles)
        apply_splash(self.project, BRANDING, "android")
        for mode, suffix, color in (("light", "", LIGHT), ("dark", "-night", DARK)):
            folder = self.project / res
            self.assertEqual(
                (folder / f"drawable{suffix}-xhdpi/konvuela_splash_symbol.png").read_bytes(),
                self.original(mode))
            colors = ET.parse(folder / f"values{suffix}/konvuela_splash_colors.xml")
            self.assertEqual(colors.find("color").text, color)
            for qualifier in ("", "-v21"):
                layer = ET.parse(folder / f"drawable{suffix}{qualifier}/launch_background.xml")
                self.assertEqual(layer.find(".//bitmap").get(NS + "gravity"), "center")
            modern = ET.parse(folder / f"values{suffix}-v31/styles.xml")
            launch = modern.find("style[@name='LaunchTheme']")
            self.assertEqual(launch.find("item[@name='android:windowSplashScreenAnimatedIcon']").text,
                             "@mipmap/ic_launcher")
            self.assertEqual(launch.find("item[@name='android:windowActionModeOverlay']").text, "true")

    def test_ios_appearance_assets_and_storyboard(self):
        self.put("ios/Runner/Assets.xcassets/LaunchImage.imageset/Contents.json", "{}")
        path = self.put("ios/Runner/Base.lproj/LaunchScreen.storyboard", """<document>
        <scenes><scene><objects><viewController><view>
        <subviews><imageView image="LaunchImage" contentMode="center"/></subviews>
        <color key="backgroundColor" white="1" alpha="1"/>
        </view></viewController></objects></scene></scenes>
        <resources><image name="LaunchImage" width="168" height="185"/></resources>
        </document>""")
        apply_splash(self.project, BRANDING, "ios")
        catalog = self.project / "ios/Runner/Assets.xcassets"
        images = catalog / "LaunchImage.imageset"
        for mode in ("light", "dark"):
            self.assertEqual((images / f"konvuela-{mode}.png").read_bytes(), self.original(mode))
        data = json.loads((images / "Contents.json").read_text())
        self.assertEqual(data["images"][1]["appearances"][0]["value"], "dark")
        colors = json.loads((catalog / "KonvuelaSplashBackground.colorset/Contents.json").read_text())
        self.assertEqual(len(colors["colors"]), 2)
        root = ET.parse(path)
        self.assertEqual(root.find(".//color[@key='backgroundColor']").get("name"),
                         "KonvuelaSplashBackground")
        self.assertEqual(root.find(".//imageView").get("contentMode"), "scaleAspectFit")

    def test_web_loading_layer_precedes_bootstrap_and_preserves_assets(self):
        path = self.put("web/index.html", '<html><head></head><body><script src="flutter_bootstrap.js" async></script></body></html>')
        apply_splash(self.project, BRANDING, "web")
        html = path.read_text()
        self.assertLess(html.index("flutter-first-frame"), html.index("flutter_bootstrap.js"))
        self.assertIn("prefers-color-scheme: dark", html)
        self.assertIn(LIGHT, html)
        self.assertIn(DARK, html)
        for mode in ("light", "dark"):
            self.assertEqual((self.project / f"web/splash/{mode}.png").read_bytes(), self.original(mode))
        with self.assertRaises(RuntimeError):
            apply_splash(self.project, BRANDING, "web")

    def test_missing_brand_source_fails_before_runner_edit(self):
        path = self.put("web/index.html", "<html><head></head><body></body></html>")
        before = path.read_bytes()
        with self.assertRaises(RuntimeError):
            apply_splash(self.project, self.project / "missing", "web")
        self.assertEqual(path.read_bytes(), before)


if __name__ == "__main__":
    unittest.main()
