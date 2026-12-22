#!/usr/bin/env python3
"""
Fetch real-world satellite orthophoto (Esri World Imagery) and real 16-bit DEM
elevation (AWS Mapzen Terrarium) for Hong Kong International Airport (VHHH)
and the surrounding 26 km x 26 km Greater Bay Area (Lantau mountains, ocean,
Victoria Harbour, Hong Kong Island & Kowloon skyline).

Rotates the map around VHHH Runway 07R/25L center so the real runway aligns
with Godot's -Z runway axis (x=0, z=-900..+900), flattens the exact runway/apron
pad to AIRPORT_Y = 12.0 m with a smooth coastal transition, and outputs:
  - assets/terrain/dem_height.bin    (513x513 float32 raw heights in meters)
  - assets/terrain/dem_normal.png    (2048x2048 RGB8 world-space normal map)
  - assets/terrain/satellite.jpg     (4096x4096 RGB8 real satellite orthophoto)
  - assets/terrain/water_mask.png    (1024x1024 L8 ocean/water mask)
"""

import io
import math
import os
import struct
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
import numpy as np
from PIL import Image, ImageFilter

PROJECT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "terrain")
CACHE_DIR = os.path.join(PROJECT_DIR, "tools", ".tile_cache")
os.makedirs(OUT_DIR, exist_ok=True)
os.makedirs(CACHE_DIR, exist_ok=True)

# Hong Kong International Airport (VHHH) South Runway 07R/25L center
# Real runway 07R/25L heading is ~073.5 deg (true).
CENTER_LAT = 22.3016
CENTER_LON = 113.9195
RUNWAY_HEADING_DEG = 73.5  # rotated so 073.5 deg points along -Z (north in Godot)

TERRAIN_SIZE_M = 26000.0
AIRPORT_Y = 12.0

# Earth / Web Mercator helpers
EARTH_R = 6378137.0


def latlon_to_merc(lat: float, lon: float):
    x = math.radians(lon) * EARTH_R
    y = math.log(math.tan(math.pi / 4.0 + math.radians(lat) / 2.0)) * EARTH_R
    return x, y


def merc_to_tile_xy(mx: float, my: float, z: int):
    n = 2 ** z
    world_size = 2.0 * math.pi * EARTH_R
    tx = (mx + world_size / 2.0) / world_size * n
    ty = (world_size / 2.0 - my) / world_size * n
    return tx, ty


def fetch_tile(kind: str, z: int, x: int, y: int) -> Image.Image:
    ext = "png" if kind == "dem" else "jpg"
    cache_path = os.path.join(CACHE_DIR, f"{kind}_{z}_{x}_{y}.{ext}")
    if os.path.exists(cache_path):
        return Image.open(cache_path)

    if kind == "dem":
        url = f"https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"
    else:
        url = f"https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"

    req = urllib.request.Request(url, headers={"User-Agent": "FlightSimSceneryBuilder/1.0"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                data = resp.read()
            with open(cache_path, "wb") as f:
                f.write(data)
            return Image.open(io.BytesIO(data))
        except Exception as e:
            if attempt == 2:
                raise RuntimeError(f"Failed to fetch {url}: {e}")
    raise RuntimeError("unreachable")


def download_mosaic(kind: str, z: int, cx_m: float, cy_m: float, half_span_m: float):
    """Download all tiles covering [cx-half_span, cx+half_span] x [cy-half_span, cy+half_span] in Web Mercator."""
    # Account for cos(lat) distortion in Web Mercator (1 real meter = 1/cos(lat) Mercator meters)
    merc_scale = 1.0 / math.cos(math.radians(CENTER_LAT))
    # Extra diagonal margin (sqrt(2)) for rotation
    pad_merc = half_span_m * 1.48 * merc_scale

    tx0, ty1 = merc_to_tile_xy(cx_m - pad_merc, cy_m - pad_merc, z)
    tx1, ty0 = merc_to_tile_xy(cx_m + pad_merc, cy_m + pad_merc, z)

    ix0, ix1 = int(math.floor(tx0)), int(math.floor(tx1))
    iy0, iy1 = int(math.floor(ty0)), int(math.floor(ty1))

    coords = [(x, y) for y in range(iy0, iy1 + 1) for x in range(ix0, ix1 + 1)]
    print(f"[{kind}] z={z}: downloading {len(coords)} tiles ({ix1-ix0+1}x{iy1-iy0+1})...")

    tiles = {}
    with ThreadPoolExecutor(max_workers=12) as ex:
        futs = {ex.submit(fetch_tile, kind, z, x, y): (x, y) for (x, y) in coords}
        for fut in as_completed(futs):
            xy = futs[fut]
            tiles[xy] = fut.result().convert("RGB")

    w_tiles = ix1 - ix0 + 1
    h_tiles = iy1 - iy0 + 1
    mosaic = Image.new("RGB", (w_tiles * 256, h_tiles * 256))
    for (x, y), im in tiles.items():
        mosaic.paste(im, ((x - ix0) * 256, (y - iy0) * 256))

    return mosaic, ix0, iy0, z


def sample_rotated_grid(mosaic_arr: np.ndarray, ix0: int, iy0: int, z: int, res: int, cx_m: float, cy_m: float):
    """
    Sample a res x res grid in Godot world coordinates:
      px in [-TERRAIN_SIZE/2, +TERRAIN_SIZE/2] (East-like right axis)
      pz in [-TERRAIN_SIZE/2, +TERRAIN_SIZE/2] (South-like +Z axis; -Z is forward runway 07R)
    With rotation by RUNWAY_HEADING_DEG so Godot -Z aligns with true heading RUNWAY_HEADING_DEG.
    """
    half = TERRAIN_SIZE_M * 0.5
    # Pixel centers (for textures) or exact corners (for heightmap)
    lin = np.linspace(-half, half, res, dtype=np.float64)
    gx, gz = np.meshgrid(lin, lin)  # shape (res, res): row=z, col=x

    # In Godot: forward is -Z (heading = RUNWAY_HEADING_DEG), right is +X (heading + 90 deg)
    # True East = sin(hdg)*(-gz) + cos(hdg)*(gx)
    # True North = cos(hdg)*(-gz) - sin(hdg)*(gx)
    hdg = math.radians(RUNWAY_HEADING_DEG)
    ch, sh = math.cos(hdg), math.sin(hdg)
    east_m = sh * (-gz) + ch * gx
    north_m = ch * (-gz) - sh * gx

    merc_scale = 1.0 / math.cos(math.radians(CENTER_LAT))
    mx = cx_m + east_m * merc_scale
    my = cy_m + north_m * merc_scale

    n = 2 ** z
    world_size = 2.0 * math.pi * EARTH_R
    tx = (mx + world_size / 2.0) / world_size * n
    ty = (world_size / 2.0 - my) / world_size * n

    px = (tx - ix0) * 256.0
    py = (ty - iy0) * 256.0

    # Bilinear interpolation
    H, W = mosaic_arr.shape[:2]
    px = np.clip(px, 0.0, W - 1.001)
    py = np.clip(py, 0.0, H - 1.001)

    x0 = np.floor(px).astype(np.int32)
    y0 = np.floor(py).astype(np.int32)
    x1 = np.minimum(x0 + 1, W - 1)
    y1 = np.minimum(y0 + 1, H - 1)
    fx = (px - x0)[..., None] if mosaic_arr.ndim == 3 else (px - x0)
    fy = (py - y0)[..., None] if mosaic_arr.ndim == 3 else (py - y0)

    c00 = mosaic_arr[y0, x0]
    c10 = mosaic_arr[y0, x1]
    c01 = mosaic_arr[y1, x0]
    c11 = mosaic_arr[y1, x1]

    out = (c00 * (1.0 - fx) + c10 * fx) * (1.0 - fy) + (c01 * (1.0 - fx) + c11 * fx) * fy
    return out, gx, gz


def smoothstep(edge0, edge1, x):
    t = np.clip((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def main():
    cx_m, cy_m = latlon_to_merc(CENTER_LAT, CENTER_LON)
    half = TERRAIN_SIZE_M * 0.5

    # 1. Fetch DEM at z=12 (~35m native resolution, plenty for 26km mountain relief)
    dem_mosaic, dix0, diy0, dz = download_mosaic("dem", 12, cx_m, cy_m, half)
    dem_rgb = np.asarray(dem_mosaic, dtype=np.float64)
    # Terrarium decoding: (R * 256 + G + B / 256) - 32768
    dem_elev = (dem_rgb[:, :, 0] * 256.0 + dem_rgb[:, :, 1] + dem_rgb[:, :, 2] / 256.0) - 32768.0
    print(f"Raw DEM range: min={dem_elev.min():.1f}m, max={dem_elev.max():.1f}m")

    # Sample high-res DEM (2049x2049) for crisp normal map, and 513x513 for mesh+physics
    print("Resampling DEM (2049x2049 for normals, 513x513 for heightmap)...")
    h_hi, gx_hi, gz_hi = sample_rotated_grid(dem_elev, dix0, diy0, dz, 2049, cx_m, cy_m)

    def shape_heights(h_raw, gx, gz):
        # Clamp ocean floor slightly below sea level (-2.5m) so water plane sits cleanly at y=0
        h = np.where(h_raw <= 0.3, -2.5, h_raw + 0.5)
        # Raise real airport island slightly so it matches AIRPORT_Y = 12.0m smoothly
        # Airport pad: x in [-260, +520], z in [-1150, +1150] strictly flat at AIRPORT_Y
        # (Runway is at x=0, z=-900..+900; terminal/apron extends to x=+500)
        dx_pad = np.maximum(0.0, np.maximum(-260.0 - gx, gx - 540.0))
        dz_pad = np.maximum(0.0, np.abs(gz) - 1150.0)
        d_pad = np.sqrt(dx_pad * dx_pad + dz_pad * dz_pad)
        # 0 inside pad -> 1 outside 650m transition
        pad_blend = smoothstep(0.0, 650.0, d_pad)
        # Also keep sea level smooth near map edges so horizon blends seamlessly into ocean
        edge_d = half - np.maximum(np.abs(gx), np.abs(gz))
        edge_fade = smoothstep(0.0, 2200.0, edge_d)
        h_shaped = h * edge_fade + (-2.5) * (1.0 - edge_fade)
        h_final = AIRPORT_Y * (1.0 - pad_blend) + h_shaped * pad_blend
        return h_final.astype(np.float32)

    h_hi = shape_heights(h_hi, gx_hi, gz_hi)
    # Downsample exact 513x513 by striding 4 from 2049x2049 so vertices match normal map 1:1
    h_513 = h_hi[::4, ::4].copy()
    print(f"Shaped DEM 513x513: min={h_513.min():.2f}m, max={h_513.max():.2f}m, center={h_513[256, 256]:.2f}m")

    # Save raw float32 heightmap (513x513)
    h_bin_path = os.path.join(OUT_DIR, "dem_height.bin")
    h_513.tofile(h_bin_path)
    print(f"Saved {h_bin_path} ({os.path.getsize(h_bin_path)} bytes)")

    # Compute crisp 2048x2048 world-space normal map from h_hi
    print("Baking 2048x2048 DEM normal map...")
    cell_hi = TERRAIN_SIZE_M / 2048.0
    h_crop = h_hi[:2048, :2048]
    dh_dx = np.gradient(h_crop, cell_hi, axis=1)
    dh_dz = np.gradient(h_crop, cell_hi, axis=0)
    # Normal = normalize(-dh/dx, 1.0, -dh/dz)
    nx = -dh_dx
    ny = np.ones_like(dh_dx)
    nz = -dh_dz
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    nx *= inv_len
    ny *= inv_len
    nz *= inv_len
    # Encode [-1, 1] -> [0, 255]
    nmap = np.stack([(nx * 0.5 + 0.5), (ny * 0.5 + 0.5), (nz * 0.5 + 0.5)], axis=-1)
    nmap_u8 = np.clip(nmap * 255.0, 0, 255).astype(np.uint8)
    nmap_path = os.path.join(OUT_DIR, "dem_normal.png")
    Image.fromarray(nmap_u8, mode="RGB").save(nmap_path, optimize=True)
    print(f"Saved {nmap_path} ({os.path.getsize(nmap_path)} bytes)")

    # 2. Fetch real satellite imagery at z=14 (~9m/px raw -> crisp 4096x4096 = 6.3m/px!)
    sat_mosaic, six0, siy0, sz = download_mosaic("sat", 14, cx_m, cy_m, half)
    sat_arr = np.asarray(sat_mosaic, dtype=np.float32)
    print("Resampling 4096x4096 real satellite orthophoto...")
    sat_4k, _, _ = sample_rotated_grid(sat_arr, six0, siy0, sz, 4096, cx_m, cy_m)

    # Subtle natural color balance (prevent overly dark shadows in satellite imagery)
    sat_4k = np.clip(sat_4k, 0, 255).astype(np.uint8)
    sat_path = os.path.join(OUT_DIR, "satellite.jpg")
    Image.fromarray(sat_4k, mode="RGB").save(sat_path, quality=90, optimize=True)
    print(f"Saved {sat_path} ({os.path.getsize(sat_path)} bytes)")

    # 3. Water mask (1024x1024): ocean where shaped height <= 0.15m
    h_1k = h_hi[::2, ::2][:1024, :1024]
    water = smoothstep(0.6, -0.3, h_1k)
    water_u8 = np.clip(water * 255.0, 0, 255).astype(np.uint8)
    w_img = Image.fromarray(water_u8, mode="L").filter(ImageFilter.GaussianBlur(radius=1.0))
    w_path = os.path.join(OUT_DIR, "water_mask.png")
    w_img.save(w_path, optimize=True)
    print(f"Saved {w_path} ({os.path.getsize(w_path)} bytes)")
    print("DONE! Real VHHH Hong Kong scenery built successfully.")


if __name__ == "__main__":
    main()
