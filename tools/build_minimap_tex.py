#!/usr/bin/env python3
"""
Generate a crisp GTA-V-style tactical satellite minimap texture (1024x1024)
covering the exact 72km x 72km Greater Bay Area world box (TERRAIN_SIZE=72000,
TERRAIN_OFFSET=(-14000, -12000)) with real satellite imagery + crisp coastlines
+ subtle amber dashed HK-SZ border line!
"""
import math
import os
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

ROOT = "/Users/hurry/Desktop/飞行模拟/模拟飞行游戏"
CENTER_LAT = 22.3016
CENTER_LON = 113.9195
RUNWAY_HEADING_DEG = 73.5
TERRAIN_SIZE = 72000.0
OX, OZ = -14000.0, -12000.0
EARTH_R = 6378137.0
MERC_SCALE = 1.0 / math.cos(math.radians(CENTER_LAT))
HDG = math.radians(RUNWAY_HEADING_DEG)
CH, SH = math.cos(HDG), math.sin(HDG)


def latlon_to_merc(lat, lon):
    x = math.radians(lon) * EARTH_R
    y = math.log(math.tan(math.pi / 4.0 + math.radians(lat) / 2.0)) * EARTH_R
    return x, y


CX_M, CY_M = latlon_to_merc(CENTER_LAT, CENTER_LON)


def latlon_to_godot(lat, lon):
    mx, my = latlon_to_merc(lat, lon)
    east_m = (mx - CX_M) / MERC_SCALE
    north_m = (my - CY_M) / MERC_SCALE
    gx = CH * east_m - SH * north_m
    gz = -(SH * east_m + CH * north_m)
    return gx, gz


def godot_to_px(gx, gz, sz=1024):
    u = (gx - OX + TERRAIN_SIZE * 0.5) / TERRAIN_SIZE
    v = (gz - OZ + TERRAIN_SIZE * 0.5) / TERRAIN_SIZE
    return u * sz, v * sz


BORDER_GPS = [
    (22.410, 113.800),
    (22.455, 113.880),
    (22.482, 113.946),
    (22.502, 114.000),
    (22.517, 114.060),
    (22.531, 114.113),
    (22.548, 114.160),
    (22.547, 114.222),
    (22.525, 114.290),
    (22.480, 114.380),
]
BORDER_GODOT = [latlon_to_godot(la, lo) for (la, lo) in BORDER_GPS]

# Load pure RGB satellite (avoid premultiplied-alpha zeroing on land pixels where water_mask alpha=0!)
sat = Image.open(os.path.join(ROOT, "assets/terrain/satellite.jpg")).convert("RGB")
sz = 1024
sat_s = sat.resize((sz, sz), Image.LANCZOS)
rgb = np.asarray(sat_s, dtype=np.float32) / 255.0
dem = np.fromfile(os.path.join(ROOT, "assets/terrain/dem_height.bin"), dtype=np.float32).reshape(1025, 1025)
dem_s = np.asarray(Image.fromarray(dem).resize((sz, sz), Image.BILINEAR), dtype=np.float32)

# Exact land vs water strictly from real 16-bit DEM elevation (100% foolproof!)
is_water = np.clip((0.35 - dem_s) / 1.2, 0.0, 1.0)
land_bin = dem_s >= 0.35

# Also lift real satellite brightness nicely for crisp dark-HUD tactical readability
land_rgb = np.power(np.clip(rgb, 1e-4, 1.0), 0.85)
land_lum = land_rgb[:, :, 0] * 0.299 + land_rgb[:, :, 1] * 0.587 + land_rgb[:, :, 2] * 0.114
# Blend natural color + subtle tactical clarity (greens stay lush olive, cities crisp light-gray!)
land = land_rgb * 0.86 + land_lum[:, :, None] * 0.14
# Subtle hillshade from DEM gradient so Lantau, Tai Mo Shan, Victoria Peak & Wutong Mt have 3D relief!
gy, gx = np.gradient(dem_s)
shade = np.clip(1.0 + (-gx * 0.012 - gy * 0.010), 0.72, 1.26)
land = np.clip(land * shade[:, :, None] * np.array([1.02, 1.06, 1.04], dtype=np.float32), 0.0, 1.0)

# Deep GTA-tactical coastal ocean with shallow shelf glow near shorelines
dist_land = ndimage.distance_transform_edt(~land_bin).astype(np.float32)
shelf = np.exp(-dist_land / 14.0)
ocean_deep = np.array([0.045, 0.115, 0.195], dtype=np.float32)
ocean_shal = np.array([0.095, 0.225, 0.325], dtype=np.float32)
ocean = ocean_deep[None, None, :] * (1.0 - shelf[:, :, None]) + ocean_shal[None, None, :] * shelf[:, :, None]

comp = land * (1.0 - is_water[:, :, None]) + ocean * is_water[:, :, None]

# Crisp glowing shoreline outline (GTA V / aviation MFD signature!)
coast_edge = (ndimage.binary_dilation(land_bin, iterations=1) & (~ndimage.binary_erosion(land_bin, iterations=1))).astype(np.float32)
coast_col = np.array([0.42, 0.78, 0.92], dtype=np.float32)
comp = comp * (1.0 - coast_edge[:, :, None] * 0.62) + coast_col[None, None, :] * (coast_edge[:, :, None] * 0.62)

out = Image.fromarray(np.clip(comp * 255.0 + 0.5, 0, 255).astype(np.uint8), mode="RGB")
dr = ImageDraw.Draw(out)

# Draw crisp subtle amber dashed HK-SZ border line right on the map
pts = [godot_to_px(gx2, gz2, sz) for (gx2, gz2) in BORDER_GODOT]
for i in range(len(pts) - 1):
    x0, y0 = pts[i]
    x1, y1 = pts[i + 1]
    d = math.hypot(x1 - x0, y1 - y0)
    steps = max(1, int(d / 10.0))
    for s in range(0, steps, 2):
        t0 = s / steps
        t1 = min(1.0, (s + 1.15) / steps)
        p0 = (x0 + (x1 - x0) * t0, y0 + (y1 - y0) * t0)
        p1 = (x0 + (x1 - x0) * t1, y0 + (y1 - y0) * t1)
        dr.line([p0, p1], fill=(255, 204, 88), width=2)

out_path = os.path.join(ROOT, "assets/terrain/minimap_gba.png")
out.save(out_path, optimize=True)
print("Saved crisp GTA tactical minimap:", out_path, os.path.getsize(out_path), "bytes")
