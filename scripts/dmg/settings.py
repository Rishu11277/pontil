# How the disk image looks. Read by dmgbuild.
import os
app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
background = os.path.join(defines["here"], "background.png")
window_rect = ((240, 180), (660, 460))
icon_size = 128
text_size = 13
icon_locations = {"Pontil.app": (180, 160), "Applications": (480, 160)}
format = "ULMO"
