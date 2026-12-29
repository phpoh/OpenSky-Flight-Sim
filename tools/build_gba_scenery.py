#!/usr/bin/env python3
"""
Build real-world 72 km x 72 km Greater Bay Area scenery for OpenSky Flight 3D:
  - Covers Hong Kong Intl Airport (VHHH), Lantau Island, Tung Chung, HZMB,
    Tsing Ma Bridge, Stonecutters Bridge, Victoria Harbour (Central, Wan Chai,
    Victoria Peak, West Kowloon ICC, TST, Kai Tak), Tuen Mun, Shenzhen Bay Bridge,
    Shekou, Qianhai, Nanshan (Spring Bamboo), Futian CBD (Ping An 599m), Luohu,
    and Shenzhen Bao'an International Airport (ZGSZ / SZX - all 3 runways + T3!).

Coordinate System (exact backward compatibility with VHHH spawn & autoland):
  - Origin (0, 0): VHHH Runway 07R/25L center (22.3016 N, 113.9195 E)
  - Godot -Z points along true heading 073.5 deg (Runway 07R departure)
  - Terrain box: TERRAIN_SIZE = 72000 m, TERRAIN_OFFSET = (-14000, -12000)
    -> World X in [-50000, +22000], World Z in [-48000, +24000]

Outputs (all mipmap-ready, VRAM-compressible):
  - assets/terrain/dem_height.bin         (1025x1025 float32 meters)
  - assets/terrain/dem_normal.png         (2048x2048 RGB8 world normals + baked mid relief)
  - assets/terrain/satellite_baked.png    (4096x4096 RGBA8: RGB=sat+baked detail, A=water mask)
  - assets/terrain/water_mask.png         (2048x2048 L8 coastal shelf mask for water shader)
  - assets/terrain/airport_hd_baked.png   (2048x2048 RGB8: VHHH + Tung Chung + HZMB)
  - assets/terrain/hk_downtown_hd_baked.png (2048x2048 RGB8: Victoria Harbour HK Island + Kowloon)
  - assets/terrain/sz_bay_hd_baked.png    (2048x2048 RGB8: Shenzhen Bay / Nanshan / Qianhai / Shekou)
  - assets/terrain/sz_futian_hd_baked.png (2048x2048 RGB8: Shenzhen Futian CBD / Ping An / Luohu)
  - assets/terrain/szx_airport_hd_baked.png (2048x2048 RGB8: Shenzhen Bao'an Airport ZGSZ)
  - assets/terrain/urban_mask.png         (1025x1025 L8 built-up mask for infill)
  - assets/terrain/forest_mask.png        (1025x1025 L8 low-elevation tree mask)
"""

import io
import math
import os
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
import numpy as np
from PIL import Image, ImageFilter

PROJECT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "terrain")
CACHE_DIR = os.path.join(PROJECT_DIR, "tools", ".tile_cache")
os.makedirs(OUT_DIR, exist_ok=True)
os.makedirs(CACHE_DIR, exist_ok=True)

CENTER_LAT = 22.3016
CENTER_LON = 113.9195
RUNWAY_HEADING_DEG = 73.5
AIRPORT_Y = 12.0
ZGSZ_Y = 6.0

TERRAIN_SIZE_M = 72000.0
TERRAIN_OFFSET_X = -14000.0
TERRAIN_OFFSET_Z = -12000.0
DEM_RES = 1025

EARTH_R = 6378137.0
MERC_SCALE = 1.0 / math.cos(math.radians(CENTER_LAT))
HDG_RAD = math.radians(RUNWAY_HEADING_DEG)
CH, SH = math.cos(HDG_RAD), math.sin(HDG_RAD)

# 5 Targeted Ultra-HD Satellite Patches: (filename, center_x, center_z, span_m, zoom, res)
HD_PATCHES = [
    ("airport_hd_baked.png",     200.0,    -500.0,  6800.0, 16, 2048),
    ("hk_downtown_hd_baked.png", 7600.0, -23800.0,  9600.0, 15, 2048),
    ("sz_bay_hd_baked.png",    -21500.0,  -7600.0,  9600.0, 15, 2048),
    ("sz_futian_hd_baked.png", -20500.0, -22000.0,  9600.0, 15, 2048),
    ("szx_airport_hd_baked.png", -39200.0,  900.0,  7200.0, 16, 2048),
]


def latlon_to_merc(lat: float, lon: float):
    x = math.radians(lon) * EARTH_R
    y = math.log(math.tan(math.pi / 4.0 + math.radians(lat) / 2.0)) * EARTH_R
    return x, y


def godot_to_merc(gx, gz, cx_m, cy_m):
    east_m = SH * (-gz) + CH * gx
    north_m = CH * (-gz) - SH * gx
    return cx_m + east_m * MERC_SCALE, cy_m + north_m * MERC_SCALE


def merc_to_tile_xy(mx, my, z: int):
    n = 2 ** z
    world_size = 2.0 * math.pi * EARTH_R
    tx = (mx + world_size * 0.5) / world_size * n
    ty = (world_size * 0.5 - my) / world_size * n
    return tx, ty


def _validate_tile(kind: str, im: Image.Image) -> bool:
    return im.size == (256, 256)


def fetch_tile(kind: str, z: int, x: int, y: int) -> Image.Image:
    ext = "png" if kind == "dem" else "jpg"
    cache_path = os.path.join(CACHE_DIR, f"{kind}_{z}_{x}_{y}.{ext}")
    if os.path.exists(cache_path) and os.path.getsize(cache_path) > 100:
        try:
            im = Image.open(cache_path)
            im.load()
            if _validate_tile(kind, im):
                return im
        except Exception:
            pass
        try:
            os.remove(cache_path)
        except OSError:
            pass

    if kind == "dem":
        url = f"https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"
    else:
        url = f"https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"

    tmp = cache_path + f".tmp.{os.getpid()}.{x}_{y}"
    for attempt in range(5):
        try:
            r = subprocess.run(
                ["curl", "-sSL", "--fail", "--connect-timeout", "12", "--max-time", "25", "-o", tmp, url],
                capture_output=True,
                timeout=30,
            )
            if r.returncode == 0 and os.path.exists(tmp) and os.path.getsize(tmp) > 100:
                im = Image.open(tmp)
                im.load()
                if _validate_tile(kind, im):
                    os.replace(tmp, cache_path)
                    return im
        except Exception:
            pass
        if os.path.exists(tmp):
            try:
                os.remove(tmp)
            except OSError:
                pass
        time.sleep(0.4 * (attempt + 1))

    raise RuntimeError(f"Failed to fetch valid tile {kind} {z}/{x}/{y} from {url}")


def download_mosaic_for_godot_box(kind: str, z: int, cx_m: float, cy_m: float,
                                  box_cx: float, box_cz: float, span_m: float):
    """Download exact set of Web Mercator tiles covering a rotated Godot square."""
    h = span_m * 0.52
    corners = [
        (box_cx - h, box_cz - h),
        (box_cx + h, box_cz - h),
        (box_cx - h, box_cz + h),
        (box_cx + h, box_cz + h),
    ]
    mxs, mys = [], []
    for gx, gz in corners:
        mx, my = godot_to_merc(gx, gz, cx_m, cy_m)
        mxs.append(mx)
        mys.append(my)

    tx0, ty1 = merc_to_tile_xy(min(mxs), min(mys), z)
    tx1, ty0 = merc_to_tile_xy(max(mxs), max(mys), z)
    ix0, ix1 = int(math.floor(tx0)), int(math.floor(tx1))
    iy0, iy1 = int(math.floor(ty0)), int(math.floor(ty1))

    coords = [(x, y) for y in range(iy0, iy1 + 1) for x in range(ix0, ix1 + 1)]
    cached = sum(1 for (x, y) in coords if os.path.exists(os.path.join(CACHE_DIR, f"{kind}_{z}_{x}_{y}.{'png' if kind=='dem' else 'jpg'}")))
    print(f"  [{kind}] z={z} ({ix1-ix0+1}x{iy1-iy0+1} = {len(coords)} tiles, {cached} cached)...")

    tiles = {}
    workers = 8 if kind == "dem" else 10
    done = 0
    with ThreadPoolExecutor(max_workers=workers) as ex:
        futs = {ex.submit(fetch_tile, kind, z, x, y): (x, y) for (x, y) in coords}
        for fut in as_completed(futs):
            xy = futs[fut]
            tiles[xy] = fut.result().convert("RGB")
            done += 1
            if done % 100 == 0 or done == len(coords):
                print(f"    progress {done}/{len(coords)}")

    w_tiles = ix1 - ix0 + 1
    h_tiles = iy1 - iy0 + 1
    mosaic = Image.new("RGB", (w_tiles * 256, h_tiles * 256))
    for (x, y), im in tiles.items():
        mosaic.paste(im, ((x - ix0) * 256, (y - iy0) * 256))
    return mosaic, ix0, iy0, z


def sample_godot_box(mosaic_arr: np.ndarray, ix0: int, iy0: int, z: int, res: int,
                     cx_m: float, cy_m: float, box_cx: float, box_cz: float, span_m: float):
    half = span_m * 0.5
    lin_x = np.linspace(box_cx - half, box_cx + half, res, dtype=np.float64)
    lin_z = np.linspace(box_cz - half, box_cz + half, res, dtype=np.float64)
    gx, gz = np.meshgrid(lin_x, lin_z)

    mx, my = godot_to_merc(gx, gz, cx_m, cy_m)
    tx, ty = merc_to_tile_xy(mx, my, z)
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
    return out, gx, gz


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def load_grass_detail():
    grass_path = os.path.join(PROJECT_DIR, "assets", "grass_diff.jpg")
    gnor_path = os.path.join(PROJECT_DIR, "assets", "grass_nor.jpg")
    g_lum = None
    g_nor = None
    if os.path.exists(grass_path):
        g_arr = np.asarray(Image.open(grass_path).convert("RGB").resize((512, 512), Image.BILINEAR), dtype=np.float32) / 255.0
        g_lum = 0.299 * g_arr[:, :, 0] + 0.587 * g_arr[:, :, 1] + 0.114 * g_arr[:, :, 2]
    if os.path.exists(gnor_path):
        g_nor = np.asarray(Image.open(gnor_path).convert("RGB").resize((512, 512), Image.BILINEAR), dtype=np.float32) / 255.0 * 2.0 - 1.0
    return g_lum, g_nor


def bake_detail_into_sat(sat_rgb_f32: np.ndarray, gx: np.ndarray, gz: np.ndarray, g_lum: np.ndarray) -> np.ndarray:
    """Pre-bake subtle 240m macro + 78m mid texture modulation into satellite RGB (zero runtime fetch!)."""
    if g_lum is None:
        return sat_rgb_f32
    H = g_lum.shape[0]
    # Vectorized nearest/wrapped tile sampling (fast & crisp at 2K/4K)
    u_mac = (np.floor((gx / 240.0 % 1.0) * H).astype(np.int32)) % H
    v_mac = (np.floor((gz / 240.0 % 1.0) * H).astype(np.int32)) % H
    u_mid = (np.floor((gx / 78.0 % 1.0) * H).astype(np.int32)) % H
    v_mid = (np.floor((gz / 78.0 % 1.0) * H).astype(np.int32)) % H
    lmac = g_lum[v_mac, u_mac]
    lmid = g_lum[v_mid, u_mid]
    # Subtle natural photographic texture modulation (does NOT wash out or over-contrast urban areas)
    s_r, s_g, s_b = sat_rgb_f32[:, :, 0], sat_rgb_f32[:, :, 1], sat_rgb_f32[:, :, 2]
    is_green = smoothstep(-0.01, 0.06, s_g - s_b)
    strength = 0.25 + 0.75 * is_green
    mod = 1.0 + ((lmac - 0.34) * 0.14 + (lmid - 0.34) * 0.16) * strength
    mod = np.clip(mod, 0.84, 1.18)[..., None]
    return np.clip(sat_rgb_f32 * mod, 0.0, 1.0)


def write_vram_import(png_path: str, is_normal: bool = False):
    """Ensure Godot imports texture as VRAM-compressed (S3TC/BPTC) with mipmaps for peak Intel Iris Plus FPS."""
    imp_path = png_path + ".import"
    rel = "res://" + os.path.relpath(png_path, PROJECT_DIR).replace("\\", "/")
    # Preserve existing uid/dest if present, otherwise let Godot regenerate cleanly on import
    if os.path.exists(imp_path):
        txt = open(imp_path, "r", encoding="utf-8").read()
        txt = txt.replace("compress/mode=0", "compress/mode=2")
        txt = txt.replace("mipmaps/generate=false", "mipmaps/generate=true")
        if is_normal:
            txt = txt.replace("compress/normal_map=0", "compress/normal_map=0")
        with open(imp_path, "w", encoding="utf-8") as f:
            f.write(txt)


def main():
    t0 = time.time()
    cx_m, cy_m = latlon_to_merc(CENTER_LAT, CENTER_LON)
    g_lum, g_nor = load_grass_detail()

    print("=== 1/4: Downloading 72km x 72km Global Esri Satellite Imagery (z=13) ===")
    sat_mosaic, six0, siy0, sz = download_mosaic_for_godot_box(
        "sat", 13, cx_m, cy_m, TERRAIN_OFFSET_X, TERRAIN_OFFSET_Z, TERRAIN_SIZE_M
    )
    sat_arr = np.asarray(sat_mosaic, dtype=np.float32) / 255.0
    print("  Resampling 4096x4096 rotated satellite map...")
    sat_4k, gx_4k, gz_4k = sample_godot_box(
        sat_arr, six0, siy0, sz, 4096, cx_m, cy_m, TERRAIN_OFFSET_X, TERRAIN_OFFSET_Z, TERRAIN_SIZE_M
    )
    # Save raw JPG backup (small) + keep float32 for baking
    sat_jpg_path = os.path.join(OUT_DIR, "satellite.jpg")
    Image.fromarray(np.clip(sat_4k * 255.0, 0, 255).astype(np.uint8), mode="RGB").save(
        sat_jpg_path, quality=90, optimize=True
    )

    print("=== 2/4: Downloading 72km x 72km Real 16-bit AWS Terrarium DEM (z=12 native) ===")
    dem_mosaic, dix0, diy0, dz = download_mosaic_for_godot_box(
        "dem", 12, cx_m, cy_m, TERRAIN_OFFSET_X, TERRAIN_OFFSET_Z, TERRAIN_SIZE_M
    )
    dem_rgb = np.asarray(dem_mosaic, dtype=np.float64)
    dem_elev = (dem_rgb[:, :, 0] * 256.0 + dem_rgb[:, :, 1] + dem_rgb[:, :, 2] / 256.0) - 32768.0
    # Clamp any rare Terrarium 256-carry outlier to realistic Greater Bay Area elevation range
    dem_elev = np.clip(dem_elev, -30.0, 1020.0)
    print(f"  Raw DEM range: min={dem_elev.min():.1f}m, max={dem_elev.max():.1f}m")

    print("  Resampling 2049x2049 DEM (stride-2 -> 1025x1025 heightmap, 2048x2048 normals)...")
    h_hi, gx_hi, gz_hi = sample_godot_box(
        dem_elev, dix0, diy0, dz, 2049, cx_m, cy_m, TERRAIN_OFFSET_X, TERRAIN_OFFSET_Z, TERRAIN_SIZE_M
    )

    # Downsample 4K satellite to 2049x2049 strictly for modern concrete runway reclamation detection
    # IMPORTANT: Never match jade-green Pearl River / Victoria Harbour / Shenzhen Bay water!
    # Real reclaimed concrete/asphalt/fill is bright & low-chroma neutral (r>0.30, g>0.30, b>0.26, g<r*1.10, g<b*1.15).
    sat_2k = np.asarray(
        Image.fromarray(np.clip(sat_4k * 255.0, 0, 255).astype(np.uint8)).resize((2049, 2049), Image.BILINEAR),
        dtype=np.float32,
    ) / 255.0
    sr, sg, sb = sat_2k[:, :, 0], sat_2k[:, :, 1], sat_2k[:, :, 2]
    is_concrete_fill = (sr > 0.28) & (sg > 0.28) & (sb > 0.24) & (sg < sr * 1.12) & (sg < sb * 1.16)

    # Base terrain height strictly from real 16-bit SRTM DEM (z=12): ocean floor cleanly at -3.5m!
    h = np.where(h_hi <= 0.45, -3.5, h_hi + 0.8)

    # --- Reclaimed Land Fix #1: VHHH Chek Lap Kok 3-Runway Airport Island + HZMB HK Port ---
    vhhh_zone = (gx_hi > -3750.0) & (gx_hi < 1350.0) & (gz_hi > -4100.0) & (gz_hi < 2950.0)
    vhhh_rec = Image.fromarray(((vhhh_zone & is_concrete_fill).astype(np.uint8) * 255), mode="L")
    vhhh_rec = vhhh_rec.filter(ImageFilter.MaxFilter(9)).filter(ImageFilter.MinFilter(5)).filter(ImageFilter.GaussianBlur(radius=3.0))
    vhhh_mask = np.asarray(vhhh_rec, dtype=np.float32) / 255.0
    h = np.maximum(h, -3.5 + (AIRPORT_Y + 3.5) * smoothstep(0.22, 0.65, vhhh_mask))

    # --- Reclaimed Land Fix #2: ZGSZ Shenzhen Bao'an Airport (tight around actual 3 runways & T3!) ---
    # Rotated frame aligned with ZGSZ runways (center -39600, +1150, axis angle -79.61 deg)
    szx_cx, szx_cz = -39600.0, 1150.0
    szx_ang = math.radians(-79.61)
    cs, ss = math.cos(szx_ang), math.sin(szx_ang)
    dx_s = gx_hi - szx_cx
    dz_s = gz_hi - szx_cz
    # Local u along runway length (~4200m span), v across the 3 runways (east shore to 16R/34L seawall)
    szx_u = ss * dx_s + cs * dz_s
    szx_v = cs * dx_s - ss * dz_s
    # Tight coastal seawall mask: only flatten actual runway + T3 footprint, NEVER extend out into Pearl River!
    du_pad = np.maximum(0.0, np.abs(szx_u) - 2150.0)
    dv_pad = np.maximum(0.0, np.maximum(-1520.0 - szx_v, szx_v - 1360.0))
    d_szx_pad = np.sqrt(du_pad * du_pad + dv_pad * dv_pad)
    szx_pad_blend = smoothstep(0.0, 320.0, d_szx_pad)

    # Exact flat VHHH Runway 07R/25L + Terminal pad at AIRPORT_Y = 12.0 m
    dx_pad = np.maximum(0.0, np.maximum(-340.0 - gx_hi, gx_hi - 580.0))
    dz_pad = np.maximum(0.0, np.abs(gz_hi) - 1460.0)
    d_pad = np.sqrt(dx_pad * dx_pad + dz_pad * dz_pad)
    vhhh_pad_blend = smoothstep(0.0, 480.0, d_pad)

    # Smooth ocean fade near 72km map boundaries so horizon blends invisibly into sea
    half = TERRAIN_SIZE_M * 0.5
    edge_d = half - np.maximum(np.abs(gx_hi - TERRAIN_OFFSET_X), np.abs(gz_hi - TERRAIN_OFFSET_Z))
    edge_fade = smoothstep(0.0, 3200.0, edge_d)
    h_shaped = h * edge_fade + (-3.5) * (1.0 - edge_fade)
    # Apply exact flat pads for both VHHH and ZGSZ
    h_shaped = ZGSZ_Y * (1.0 - szx_pad_blend) + h_shaped * szx_pad_blend
    h_final = (AIRPORT_Y * (1.0 - vhhh_pad_blend) + h_shaped * vhhh_pad_blend).astype(np.float32)

    # Save 1025x1025 exact float32 DEM binary
    h_1025 = h_final[::2, ::2].copy()
    assert h_1025.shape == (DEM_RES, DEM_RES)
    dem_bin_path = os.path.join(OUT_DIR, "dem_height.bin")
    h_1025.tofile(dem_bin_path)
    print(f"  Saved dem_height.bin ({DEM_RES}x{DEM_RES}): min={h_1025.min():.2f}m, max={h_1025.max():.2f}m")

    # Verify exact elevation at VHHH (0,0) and ZGSZ (-39225, +73)
    def check_h(wx, wz):
        fx = (wx - (TERRAIN_OFFSET_X - half)) / TERRAIN_SIZE_M * (DEM_RES - 1)
        fz = (wz - (TERRAIN_OFFSET_Z - half)) / TERRAIN_SIZE_M * (DEM_RES - 1)
        return h_1025[int(round(fz)), int(round(fx))]
    print(f"  Check VHHH(0,0)={check_h(0,0):.2f}m, ZGSZ_15/33={check_h(-39225,73):.2f}m, ZGSZ_16L={check_h(-39723,1795):.2f}m, VictoriaPeak={check_h(9984,-21791):.1f}m, LantauPeak={check_h(5317,1607):.1f}m")

    # Bake 2048x2048 world-space DEM normal map (+ subtle baked terrain normal texture)
    print("  Baking 2048x2048 DEM normal map...")
    cell_hi = TERRAIN_SIZE_M / 2048.0
    h_crop = h_final[:2048, :2048]
    dh_dx = np.gradient(h_crop, cell_hi, axis=1)
    dh_dz = np.gradient(h_crop, cell_hi, axis=0)
    nx, ny, nz = -dh_dx, np.ones_like(dh_dx), -dh_dz
    if g_nor is not None:
        gn_h = g_nor.shape[0]
        gx_c = gx_hi[:2048, :2048]
        gz_c = gz_hi[:2048, :2048]
        u_m = (np.floor((gx_c / 120.0 % 1.0) * gn_h).astype(np.int32)) % gn_h
        v_m = (np.floor((gz_c / 120.0 % 1.0) * gn_h).astype(np.int32)) % gn_h
        land_w = smoothstep(2.0, 25.0, h_crop) * 0.14
        nx = nx + g_nor[v_m, u_m, 0] * land_w
        nz = nz + g_nor[v_m, u_m, 1] * land_w
    inv_l = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    nmap = np.stack([(nx * inv_l) * 0.5 + 0.5, (ny * inv_l) * 0.5 + 0.5, (nz * inv_l) * 0.5 + 0.5], axis=-1)
    nmap_path = os.path.join(OUT_DIR, "dem_normal.png")
    Image.fromarray(np.clip(nmap * 255.0, 0, 255).astype(np.uint8), mode="RGB").save(nmap_path, optimize=True)
    write_vram_import(nmap_path, is_normal=True)

    # Bake 2048x2048 water_mask.png (1=deep water, 0=land, feathered turquoise shelf)
    water_2k = smoothstep(1.2, -0.4, h_crop)
    w_img = Image.fromarray(np.clip(water_2k * 255.0, 0, 255).astype(np.uint8), mode="L")
    w_img = w_img.filter(ImageFilter.GaussianBlur(radius=2.5))
    w_path = os.path.join(OUT_DIR, "water_mask.png")
    w_img.save(w_path, optimize=True)
    write_vram_import(w_path)

    # Bake 4096x4096 satellite_baked.png (RGB = sat + baked detail, Alpha = water mask!)
    print("  Baking 4096x4096 satellite_baked.png (RGB + water mask alpha)...")
    sat_baked = bake_detail_into_sat(sat_4k, gx_4k, gz_4k, g_lum)
    w_4k = np.asarray(w_img.resize((4096, 4096), Image.BILINEAR), dtype=np.uint8)
    sat_rgba = np.dstack([np.clip(sat_baked * 255.0, 0, 255).astype(np.uint8), w_4k])
    sat_baked_path = os.path.join(OUT_DIR, "satellite_baked.png")
    Image.fromarray(sat_rgba, mode="RGBA").save(sat_baked_path, compress_level=6)
    write_vram_import(sat_baked_path)

    # Bake 1025x1025 urban_mask.png & forest_mask.png (aligned to 72km world!)
    sat_1025 = np.asarray(
        Image.fromarray(np.clip(sat_4k * 255.0, 0, 255).astype(np.uint8)).resize((DEM_RES, DEM_RES), Image.BILINEAR),
        dtype=np.float32,
    ) / 255.0
    r1, g1, b1 = sat_1025[:, :, 0], sat_1025[:, :, 1], sat_1025[:, :, 2]
    lum1 = 0.299 * r1 + 0.587 * g1 + 0.114 * b1
    chr1 = np.maximum(np.maximum(r1, g1), b1) - np.minimum(np.minimum(r1, g1), b1)
    cell_1k = TERRAIN_SIZE_M / (DEM_RES - 1)
    slope1 = np.sqrt(np.gradient(h_1025, cell_1k, axis=1) ** 2 + np.gradient(h_1025, cell_1k, axis=0) ** 2)
    gx_1k = gx_hi[::2, ::2]
    gz_1k = gz_hi[::2, ::2]
    # Exclude VHHH and ZGSZ airport pads
    excl_vhhh = (gx_1k > -3850.0) & (gx_1k < 1550.0) & (gz_1k > -3200.0) & (gz_1k < 3100.0)
    dx_s1 = gx_1k - szx_cx; dz_s1 = gz_1k - szx_cz
    excl_szx = (np.abs(ss * dx_s1 + cs * dz_s1) < 3300.0) & (np.abs(cs * dx_s1 - ss * dz_s1) < 2300.0)
    excl_all = excl_vhhh | excl_szx

    # Low-elevation lush trees only (foothills 10m-140m near VHHH/HK/SZ, never black dots on high peaks!)
    forest = (h_1025 > 12.0) & (h_1025 < 160.0) & (g1 > r1 * 1.03) & (g1 > b1 * 1.12) & (lum1 < 0.42) & (~excl_all)
    raw_urban = (h_1025 > 2.0) & (h_1025 < 95.0) & (slope1 < 0.16) & (lum1 > 0.27) & (chr1 < 0.15) & (~forest) & (~excl_all)
    u_img = Image.fromarray((raw_urban.astype(np.uint8) * 255), mode="L")
    u_img = u_img.filter(ImageFilter.MinFilter(3)).filter(ImageFilter.MaxFilter(3))
    u_clean = (np.asarray(u_img) > 128) & (h_1025 > 2.0) & (slope1 < 0.18) & (~excl_all)
    Image.fromarray((u_clean.astype(np.uint8) * 255), mode="L").save(os.path.join(OUT_DIR, "urban_mask.png"))
    Image.fromarray((forest.astype(np.uint8) * 255), mode="L").save(os.path.join(OUT_DIR, "forest_mask.png"))
    print(f"  Urban mask px={u_clean.sum()}, forest mask px={forest.sum()}")

    print("=== 3/4: Downloading & Baking 5 Targeted Ultra-HD Satellite Patches ===")
    for fname, bcx, bcz, span, zoom, res in HD_PATCHES:
        print(f"  Patch {fname}: center=({bcx:.0f}, {bcz:.0f}) span={span:.0f}m z={zoom} ({span/res:.1f}m/px)")
        pm, pix0, piy0, pz = download_mosaic_for_godot_box("sat", zoom, cx_m, cy_m, bcx, bcz, span)
        parr = np.asarray(pm, dtype=np.float32) / 255.0
        p2k, pgx, pgz = sample_godot_box(parr, pix0, piy0, pz, res, cx_m, cy_m, bcx, bcz, span)
        pbaked = bake_detail_into_sat(p2k, pgx, pgz, g_lum)
        out_p = os.path.join(OUT_DIR, fname)
        Image.fromarray(np.clip(pbaked * 255.0, 0, 255).astype(np.uint8), mode="RGB").save(out_p, compress_level=6)
        write_vram_import(out_p)
        print(f"    Saved {fname} ({os.path.getsize(out_p)/1024/1024:.1f} MB)")

    print(f"=== 4/4: DONE in {time.time() - t0:.1f}s! ===")


if __name__ == "__main__":
    main()
