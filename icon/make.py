#!/usr/bin/env python3
"""Régénère les images de l'icône (App/Assets.xcassets) depuis icon.html. Demande Google Chrome et la police Timeless."""
import os, subprocess, tempfile, shutil
HERE = os.path.dirname(os.path.abspath(__file__))
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
with tempfile.TemporaryDirectory() as tmp:
    png = os.path.join(tmp, "icon.png")
    subprocess.run([CHROME, "--headless", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                    f"--user-data-dir={tmp}/profil", "--default-background-color=00000000", "--window-size=1024,1024",
                    "--virtual-time-budget=3000", f"--screenshot={png}", f"file://{HERE}/icon.html"],
                   check=True, timeout=90, capture_output=True)
    dest = os.path.join(HERE, "..", "App", "Assets.xcassets", "AppIcon.appiconset")
    for s in (16, 32, 64, 128, 256, 512, 1024):
        subprocess.run(["sips", "-z", str(s), str(s), png, "--out", f"{dest}/icon-{s}.png"],
                       check=True, capture_output=True)
    if os.environ.get("APERCU_PNG"):
        shutil.copy(png, os.environ["APERCU_PNG"])
print("OK App/Assets.xcassets/AppIcon.appiconset")
