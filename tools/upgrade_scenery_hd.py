#!/usr/bin/env python3
"""
Round 2 Scenery Upgrade:
1. Fetch zoom-16 ultra-HD Esri World Imagery for the central 4.6 km x 4.6 km
   Hong Kong International Airport island (2048x2048 = 2.2 m/pixel!).
2. Fix SRTM DEM on the newly reclaimed West 3rd Runway & airport island using
   real satellite land/water segmentation so ZERO water puddles ever poke through!
3. Clean up urban_mask.png with morphological filtering so 3D Hong Kong towers
   only cluster in real dense urban districts (Tung Chung, Tuen Mun, Tsing Yi).
"""

import math
import os
import sys
import numpy as np
from PIL import Image, ImageFilter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_real_scenery as frs

OUT_DIR = frs.OUT_DIR
TERRAIN_SIZE_M = frs.TERRAIN_SIZE_M
AIRPORT_Y = frs.AIRPORT_Y
HD_SPAN_M = 4800.0  # central 4.8 km x 4.8 km around VHHH


def sample_subgrid(mosaic_arr, ix0, iy0, z, res, cx_m, cy_m, span_m):
    half = span_m * 0.5
    lin = np.linspace(-half, half, res, dtype=np.float64)
    gx, gz = np.meshgrid(lin, lin)
    hdg = math.radians(frs.RUNWAY_HEADING_DEG)
    ch, sh = math.cos(hdg), math.sin(hdg)
    east_m = sh * (-gz) + ch * gx
    north_m = ch * (-gz) - sh * gx

    merc_scale = 1.0 / math.cos(math.radians(frs.CENTER_LAT))
    mx = cx_m + east_m * merc_scale
    my = cy_m + north_m * merc_scale

    n = 2 ** z
    world_size = 2.0 * math.pi * frs.EARTH_R
    tx = (mx + world_size / 2.0) / world_size * n
    ty = (world_size / 2.0 - my) / world_size * n
    px = np.clip((tx - ix0) * 256.0, 0.0, mosaic_arr.shape[1] - 1.001)
    py = np.clip((ty - iy0) * 256.0, 0.0, mosaic_arr.shape[0] - 1.001)

    x0 = np.floor(px).astype(np.int32)
    y0 = np.floor(py).astype(np.int32)
    x1 = np.minimum(x0 + 1, mosaic_arr.shape[1] - 1)
    y1 = np.minimum(y0 + 1, mosaic_arr.shape[0] - 1)
    fx = (px - x0)[..., None] if mosaic_arr.ndim == 3 else (px - x0)
    fy = (py - y0)[..., None] if mosaic_arr.ndim == 3 else (py - y0)

    out = (
        (mosaic_arr[y0, x0] * (1.0 - fx) + mosaic_arr[y0, x1] * fx) * (1.0 - fy)
        + (mosaic_arr[y1, x0] * (1.0 - fx) + mosaic_arr[y1, x1] * fx) * fy
    )
    return out


def main():
    cx_m, cy_m = frs.latlon_to_merc(frs.CENTER_LAT, frs.CENTER_LON)
    half = TERRAIN_SIZE_M * 0.5

    # 1. Download zoom-16 ultra-HD satellite imagery for central 4.8 km x 4.8 km airport island
    print("Fetching z=16 ultra-HD satellite imagery for Hong Kong International Airport (VHHH)...")
    hd_mosaic, hix0, hiy0, hz = frs.download_mosaic("sat", 16, cx_m, cy_m, HD_SPAN_M * 0.5)
    hd_arr = np.asarray(hd_mosaic, dtype=np.float32)
    hd_2k = sample_subgrid(hd_arr, hix0, hiy0, hz, 2048, cx_m, cy_m, HD_SPAN_M)
    hd_path = os.path.join(OUT_DIR, "airport_hd.jpg")
    Image.fromarray(np.clip(hd_2k, 0, 255).astype(np.uint8), mode="RGB").save(hd_path, quality=92, optimize=True)
    print(f"Saved {hd_path} ({os.path.getsize(hd_path)} bytes)")

    # 2. Rebuild DEM using cached z=12 tiles + satellite land reclamation fix (no water puddles on 3rd runway!)
    dem_mosaic, dix0, diy0, dz = frs.download_mosaic("dem", 12, cx_m, cy_m, half)
    dem_rgb = np.asarray(dem_mosaic, dtype=np.float64)
    dem_elev = (dem_rgb[:, :, 0] * 256.0 + dem_rgb[:, :, 1] + dem_rgb[:, :, 2] / 256.0) - 32768.0
    h_hi, gx_hi, gz_hi = frs.sample_rotated_grid(dem_elev, dix0, diy0, dz, 2049, cx_m, cy_m)

    # Load 4K satellite at 2049x2049 to detect reclaimed land (bright/concrete/green non-ocean pixels)
    sat_2k = np.asarray(
        Image.open(os.path.join(OUT_DIR, "satellite.jpg")).resize((2049, 2049), Image.BILINEAR),
        dtype=np.float32,
    ) / 255.0
    sr, sg, sb = sat_2k[:, :, 0], sat_2k[:, :, 1], sat_2k[:, :, 2]
    # Ocean pixels in Esri imagery have distinct dark blue-teal signature: b >= r*0.92 and r < 0.28 and g < 0.36
    # Reclaimed airport island & piers have concrete/sand/runways: r > 0.25 or (r > b * 0.96 and g > 0.22)
    in_airport_zone = (gx_hi > -3400.0) & (gx_hi < 1400.0) & (gz_hi > -2800.0) & (gz_hi < 2800.0)
    is_reclaimed_land = in_airport_zone & (
        ((sr > 0.24) & (sg > 0.24))
        | ((sr > sb * 1.04) & (sg > 0.19))
    )
    # Dilate + close reclaimed airport land mask smoothly so no tiny holes remain inside runways/aprons
    rec_img = Image.fromarray((is_reclaimed_land.astype(np.uint8) * 255), mode="L")
    rec_img = rec_img.filter(ImageFilter.MaxFilter(15)).filter(ImageFilter.MinFilter(9))
    rec_img = rec_img.filter(ImageFilter.GaussianBlur(radius=6.0))
    rec_mask = np.asarray(rec_img, dtype=np.float32) / 255.0

    # Base shaped terrain
    h = np.where(h_hi <= 0.35, -3.0, h_hi + 1.0)
    # Lift all reclaimed airport island land cleanly to AIRPORT_Y (12.0 m) so the whole 3-runway island sits solidly above sea!
    h = np.maximum(h, -3.0 + (AIRPORT_Y + 3.0) * frs.smoothstep(0.18, 0.65, rec_mask))

    # Guarantee exact flat runway & apron pad at AIRPORT_Y = 12.0m
    dx_pad = np.maximum(0.0, np.maximum(-320.0 - gx_hi, gx_hi - 560.0))
    dz_pad = np.maximum(0.0, np.abs(gz_hi) - 1420.0)
    d_pad = np.sqrt(dx_pad * dx_pad + dz_pad * dz_pad)
    pad_blend = frs.smoothstep(0.0, 480.0, d_pad)

    # Smooth ocean fade near map boundary
    edge_d = half - np.maximum(np.abs(gx_hi), np.abs(gz_hi))
    edge_fade = frs.smoothstep(0.0, 2000.0, edge_d)
    h_shaped = h * edge_fade + (-3.0) * (1.0 - edge_fade)
    h_final = (AIRPORT_Y * (1.0 - pad_blend) + h_shaped * pad_blend).astype(np.float32)

    # Save 513x513 exact DEM binary
    h_513 = h_final[::4, ::4].copy()
    h_513.tofile(os.path.join(OUT_DIR, "dem_height.bin"))
    print(f"Updated dem_height.bin: min={h_513.min():.2f}m, max={h_513.max():.2f}m, center={h_513[256, 256]:.2f}m")

    # Re-bake 2048x2048 crisp world-space normal map
    cell_hi = TERRAIN_SIZE_M / 2048.0
    h_crop = h_final[:2048, :2048]
    dh_dx = np.gradient(h_crop, cell_hi, axis=1)
    dh_dz = np.gradient(h_crop, cell_hi, axis=0)
    nx, ny, nz = -dh_dx, np.ones_like(dh_dx), -dh_dz
    inv_l = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    nmap = np.stack([(nx * inv_l) * 0.5 + 0.5, (ny * inv_l) * 0.5 + 0.5, (nz * inv_l) * 0.5 + 0.5], axis=-1)
    Image.fromarray(np.clip(nmap * 255.0, 0, 255).astype(np.uint8), mode="RGB").save(
        os.path.join(OUT_DIR, "dem_normal.png"), optimize=True
    )

    # Re-bake 1024x1024 coastal water mask (1.0 = deep water, 0.0 = land)
    h_1k = h_final[::2, ::2][:1024, :1024]
    water = frs.smoothstep(1.2, -0.4, h_1k)
    w_img = Image.fromarray(np.clip(water * 255.0, 0, 255).astype(np.uint8), mode="L")
    # Wider coastal blur (radius=4) gives a gorgeous natural turquoise shallow-water shelf around islands!
    w_img = w_img.filter(ImageFilter.GaussianBlur(radius=3.5))
    w_img.save(os.path.join(OUT_DIR, "water_mask.png"), optimize=True)

    # 3. Clean clustered urban_mask.png & forest_mask.png (eliminate lonely scattered buildings!)
    sat_513 = np.asarray(
        Image.open(os.path.join(OUT_DIR, "satellite.jpg")).resize((513, 513), Image.BILINEAR),
        dtype=np.float32,
    ) / 255.0
    r, g, b = sat_513[:, :, 0], sat_513[:, :, 1], sat_513[:, :, 2]
    lum = 0.299 * r + 0.587 * g + 0.114 * b
    chroma = np.maximum(np.maximum(r, g), b) - np.minimum(np.minimum(r, g), b)
    cell513 = TERRAIN_SIZE_M / 512.0
    slope = np.sqrt(np.gradient(h_513, cell513, axis=1) ** 2 + np.gradient(h_513, cell513, axis=0) ** 2)

    lin = np.linspace(-half, half, 513)
    XX, ZZ = np.meshgrid(lin, lin)
    # Exclude entire Chek Lap Kok 3-runway airport island & HZMB port from tall city towers
    airport_excl = (XX > -3500.0) & (XX < 1550.0) & (np.abs(ZZ) < 2850.0)

    forest = (h_513 > 20.0) & (h_513 < 650.0) & (g > r * 1.03) & (g > b * 1.12) & (lum < 0.42) & (~airport_excl)
    raw_urban = (h_513 > 4.0) & (h_513 < 68.0) & (slope < 0.12) & (lum > 0.30) & (chroma < 0.13) & (~forest) & (~airport_excl)

    # Morphological opening (erode then dilate) removes ALL isolated stray pixels so only real dense city blocks remain!
    u_img = Image.fromarray((raw_urban.astype(np.uint8) * 255), mode="L")
    u_img = u_img.filter(ImageFilter.MinFilter(5)).filter(ImageFilter.MaxFilter(5))
    # Re-enforce height & airport safety after dilation
    u_clean = (np.asarray(u_img) > 128) & (h_513 > 4.0) & (slope < 0.14) & (~airport_excl)

    Image.fromarray((u_clean.astype(np.uint8) * 255), mode="L").save(os.path.join(OUT_DIR, "urban_mask.png"))
    Image.fromarray((forest.astype(np.uint8) * 255), mode="L").save(os.path.join(OUT_DIR, "forest_mask.png"))
    print(f"Clean clustered urban pixels: {u_clean.sum()}, forest pixels: {forest.sum()}")
    print("DONE! Round 2 ultra-HD scenery assets baked.")


if __name__ == "__main__":
    main()
