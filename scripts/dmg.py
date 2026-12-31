# How the disk image looks. Read by dmgbuild.
import os
app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
background = os.path.join(defines["scripts"], "dmg-background.png")
window_rect = ((240, 180), (660, 440))
icon_size = 128
text_size = 13
icon_locations = {"Pontil.app": (180, 190), "Applications": (480, 190)}
hide_extensions = ["Pontil.app"]
format = "UDZO"
