#!/usr/bin/env python3
"""
Fetch real-world OpenStreetMap (OSM) 3D buildings across Hong Kong & Shenzhen
for OpenSky Flight 3D, orient every building to its true street/footprint axis,
extract real heights / floor counts, supplement any sparse suburban urban blocks
from satellite urban density, and bake a super-compact binary file:
    assets/terrain/buildings_gba.bin

Binary Format (little-endian):
  Header: uint32 magic = 0x47424142 ('GBAB'), uint32 count
  Per building (24 bytes):
    float32 x, z, base_y, width, height, depth  (Wait: pack yaw + style + color neatly!)
  Actually 32 bytes/building (8 float32s or 7 float32 + 4 uint8 = 32 bytes):
    float32 x, z, base_y, w, h, d, yaw
    uint8   archetype (0=HK cruciform tower, 1=glass skyscraper, 2=urban block, 3=wide/port)
    uint8   palette_idx (0..15)
    uint8   tier (0=mid/low urban <55m, 1=skyline >=55m)
    uint8   flags (bit0=lit_rich)
  For 22,000 buildings: 22,000 * 32 bytes = ~704 KB! Loads in < 20ms in GDScript!
"""

import json
import math
import os
import struct
import subprocess
import time
import urllib.parse
import numpy as np
from PIL import Image

PROJECT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TERRAIN_DIR = os.path.join(PROJECT_DIR, "assets", "terrain")
CACHE_DIR = os.path.join(PROJECT_DIR, "tools", ".osm_cache")
os.makedirs(CACHE_DIR, exist_ok=True)

CENTER_LAT = 22.3016
CENTER_LON = 113.9195
HDG = math.radians(73.5)
CH, SH = math.cos(HDG), math.sin(HDG)
EARTH_R = 6378137.0

TERRAIN_SIZE = 72000.0
TERRAIN_OFFSET_X = -14000.0
TERRAIN_OFFSET_Z = -12000.0
DEM_RES = 1025

# Real Greater Bay Area urban districts to query from OSM Overpass
# (name, s, w, n, e, default_min_h, default_max_h, is_cbd, hk_style_bias, max_buildings)
DISTRICTS = [
    # Hong Kong Island & Victoria Harbour (SUPER DENSE + ICONIC!)
    ("hk_central_wanchai", 22.270, 114.132, 22.290, 114.198, 42.0, 165.0, True,  0.55, 2800),
    ("hk_east_northpoint", 22.274, 114.198, 22.295, 114.242, 45.0, 130.0, False, 0.72, 1200),
    ("hk_west_kowloon",    22.294, 114.152, 22.332, 114.198, 36.0, 135.0, True,  0.65, 2800),
    ("hk_east_kowloon",    22.300, 114.198, 22.345, 114.245, 38.0, 125.0, False, 0.70, 1600),
    ("hk_tsuenwan_tsingyi",22.335, 114.085, 22.382, 114.148, 42.0, 135.0, False, 0.75, 1600),
    ("hk_tung_chung",      22.276, 113.928, 22.298, 113.962, 48.0, 135.0, False, 0.85,  900),
    ("hk_tuen_mun",        22.370, 113.952, 22.415, 114.000, 38.0, 115.0, False, 0.80, 1100),
    ("hk_yuen_long",       22.435, 113.990, 22.465, 114.045, 35.0, 105.0, False, 0.75,  700),
    # Shenzhen Bay, Shekou, Qianhai, Nanshan, Futian, Luohu, Bao'an!
    ("sz_shekou_nanshan",  22.476, 113.880, 22.555, 113.968, 32.0, 150.0, True,  0.30, 3000),
    ("sz_futian_cbd",      22.512, 114.015, 22.565, 114.088, 36.0, 185.0, True,  0.25, 2800),
    ("sz_luohu",           22.530, 114.088, 22.570, 114.145, 32.0, 145.0, True,  0.35, 1600),
    ("sz_baoan_center",    22.542, 113.855, 22.612, 113.918, 26.0, 105.0, False, 0.25, 1500),
    ("sz_fuyong_szx",      22.615, 113.816, 22.670, 113.858, 16.0,  58.0, False, 0.10,  700),
]

# Exclusion circles around exact hand-crafted Hero Landmarks so OSM boxes never z-fight them!
HERO_EXCLUSIONS = [
    # (lat, lon, radius_m)
    (22.2852, 114.1582, 85.0),   # 2 IFC
    (22.2793, 114.1615, 70.0),   # Bank of China Tower
    (22.2802, 114.1737, 70.0),   # Central Plaza
    (22.2848, 114.1547, 65.0),   # The Center
    (22.2833, 114.1731, 170.0),  # HKCEC
    (22.2712, 114.1499, 75.0),   # Peak Tower
    (22.3034, 114.1602, 105.0),  # ICC West Kowloon
    (22.5168, 113.9442, 80.0),   # China Resources Tower (Spring Bamboo)
    (22.5331, 114.0558, 95.0),   # Ping An Finance Centre
    (22.5418, 114.1072, 75.0),   # KK100
    (22.5427, 114.1061, 65.0),   # Shun Hing Square
]


def ll2g(lat: float, lon: float):
    north = math.radians(lat - CENTER_LAT) * EARTH_R
    east = math.radians(lon - CENTER_LON) * EARTH_R * math.cos(math.radians(CENTER_LAT))
    return (CH * east - SH * north, -(SH * east + CH * north))


def parse_height(tags: dict):
    h_str = tags.get("height") or tags.get("building:height")
    if h_str:
        s = h_str.strip().lower().replace("m", "").replace("'", "").split()[0]
        try:
            val = float(s)
            if 4.0 <= val <= 620.0:
                return val
        except ValueError:
            pass
    lv_str = tags.get("building:levels")
    if lv_str:
        try:
            lv = float(lv_str.strip().split(";")[0].split("-")[0])
            if 1.0 <= lv <= 140.0:
                return max(6.0, lv * 3.35)
        except ValueError:
            pass
    return None


def fetch_district_osm(name, s, w, n, e):
    cache_path = os.path.join(CACHE_DIR, f"{name}.json")
    if os.path.exists(cache_path) and os.path.getsize(cache_path) > 50:
        with open(cache_path, "r", encoding="utf-8") as f:
            return json.load(f)

    # First prioritize tagged buildings (with height/levels) + larger footprints; cap at 6000 ways/district
    q = f"""[out:json][timeout:45];
(
  way["building"]["height"]({s},{w},{n},{e});
  way["building"]["building:levels"]({s},{w},{n},{e});
  way["building"]({s},{w},{n},{e});
);
out geom qt 5500;"""
    endpoints = [
        "https://overpass-api.de/api/interpreter",
        "https://overpass.kumi.systems/api/interpreter",
    ]
    for attempt in range(4):
        ep = endpoints[attempt % len(endpoints)]
        try:
            r = subprocess.run(
                [
                    "curl", "-sSL", "--fail", "--connect-timeout", "15", "--max-time", "55",
                    "-A", "OpenSkyFlightSim/2.0",
                    "--data-urlencode", f"data={q}",
                    ep,
                ],
                capture_output=True,
                text=True,
                timeout=60,
            )
            if r.returncode == 0 and len(r.stdout) > 50:
                data = json.loads(r.stdout)
                if "elements" in data:
                    with open(cache_path, "w", encoding="utf-8") as f:
                        f.write(r.stdout)
                    return data
            print(f"    [retry {attempt+1}] {name} via {ep}: rc={r.returncode} len={len(r.stdout)}")
        except Exception as ex:
            print(f"    [retry {attempt+1}] {name} via {ep}: {ex}")
        time.sleep(2.5 * (attempt + 1))
    print(f"  [WARN] Failed OSM district {name}, using satellite infill fallback")
    return {"elements": []}


def hash2(a: float, b: float) -> float:
    s = math.sin(a * 127.1 + b * 311.7) * 43758.5453123
    return s - math.floor(s)


def oriented_bbox_from_geom(geom):
    """Compute center (x,z), width, depth, yaw (radians) in Godot world space from OSM polygon."""
    pts = [ll2g(g["lat"], g["lon"]) for g in geom]
    if len(pts) < 3:
        return None
    arr = np.array(pts, dtype=np.float64)
    cx, cz = arr[:, 0].mean(), arr[:, 1].mean()
    # Find longest edge for clean street-aligned orientation
    best_len = 0.0
    best_ang = 0.0
    for i in range(len(arr) - 1):
        dx = arr[i + 1, 0] - arr[i, 0]
        dz = arr[i + 1, 1] - arr[i, 1]
        l2 = dx * dx + dz * dz
        if l2 > best_len:
            best_len = l2
            best_ang = math.atan2(dx, dz)
    ca, sa = math.cos(-best_ang), math.sin(-best_ang)
    rx = arr[:, 0] - cx
    rz = arr[:, 1] - cz
    lx = rx * ca - rz * sa
    lz = rx * sa + rz * ca
    w = float(lx.max() - lx.min())
    d = float(lz.max() - lz.min())
    return cx, cz, w, d, best_ang


def load_dem_sampler():
    dem_path = os.path.join(TERRAIN_DIR, "dem_height.bin")
    heights = np.fromfile(dem_path, dtype=np.float32).reshape((DEM_RES, DEM_RES))
    half = TERRAIN_SIZE * 0.5
    min_x = TERRAIN_OFFSET_X - half
    min_z = TERRAIN_OFFSET_Z - half

    def sample(x, z):
        fx = (x - min_x) / TERRAIN_SIZE * (DEM_RES - 1)
        fz = (z - min_z) / TERRAIN_SIZE * (DEM_RES - 1)
        if fx < 1 or fx >= DEM_RES - 2 or fz < 1 or fz >= DEM_RES - 2:
            return -5.0
        x0, z0 = int(fx), int(fz)
        tx, tz = fx - x0, fz - z0
        a = heights[z0, x0] * (1 - tx) + heights[z0, x0 + 1] * tx
        b = heights[z0 + 1, x0] * (1 - tx) + heights[z0 + 1, x0 + 1] * tx
        return float(a * (1 - tz) + b * tz)
    return sample, heights


def main():
    t0 = time.time()
    sample_h, heights = load_dem_sampler()
    hero_ex = [(ll2g(lat, lon), r) for lat, lon, r in HERO_EXCLUSIONS]

    # ZGSZ & VHHH exclusion check
    szx_cx, szx_cz = -39600.0, 1150.0
    szx_ang = math.radians(-79.61)
    cs_s, ss_s = math.cos(szx_ang), math.sin(szx_ang)

    def in_excluded(x, z):
        # VHHH airport island
        if -3800.0 < x < 1450.0 and -3100.0 < z < 3000.0:
            return True
        # ZGSZ airport pad
        dx, dz = x - szx_cx, z - szx_cz
        if abs(ss_s * dx + cs_s * dz) < 3000.0 and abs(cs_s * dx - ss_s * dz) < 2200.0:
            return True
        for (hx, hz), r in hero_ex:
            if (x - hx) ** 2 + (z - hz) ** 2 < r * r:
                return True
        return False

    buildings = []
    seen_cells = set()  # spatial dedup grid (14m cells for small, 24m for tall)

    for name, s, w, n, e, hmin, hmax, is_cbd, hk_bias, cap in DISTRICTS:
        print(f"Fetching OSM district: {name}...")
        data = fetch_district_osm(name, s, w, n, e)
        els = data.get("elements", [])
        # Score & sort: buildings with explicit heights/levels first, then largest footprint
        parsed = []
        for el in els:
            geom = el.get("geometry")
            if not geom or len(geom) < 3:
                continue
            tags = el.get("tags", {})
            obb = oriented_bbox_from_geom(geom)
            if obb is None:
                continue
            cx, cz, bw, bd, yaw = obb
            if bw < 9.0 or bd < 9.0 or bw > 240.0 or bd > 240.0:
                continue
            if in_excluded(cx, cz):
                continue
            gy = sample_h(cx, cz)
            if gy < 1.2 or gy > 240.0:
                continue
            h_real = parse_height(tags)
            score = (1000.0 + h_real) if h_real is not None else (bw * bd * 0.01)
            parsed.append((score, cx, cz, gy, bw, bd, yaw, h_real, tags))

        parsed.sort(key=lambda t: t[0], reverse=True)
        added = 0
        for _, cx, cz, gy, bw, bd, yaw, h_real, tags in parsed:
            if added >= cap:
                break
            cell_s = 22.0 if (h_real or 0) >= 55.0 else 18.0
            ckey = (int(math.floor(cx / cell_s)), int(math.floor(cz / cell_s)))
            if ckey in seen_cells:
                continue
            seen_cells.add(ckey)

            rnd1 = hash2(cx * 0.07, cz * 0.09)
            rnd2 = hash2(cx * 0.13 + 7.0, cz * 0.11 - 3.0)
            btype = tags.get("building", "")

            if h_real is not None:
                bh = h_real
            else:
                # Realistic regional height estimation based on footprint & district density
                area = bw * bd
                if area > 4500.0:
                    bh = 16.0 + rnd1 * 28.0  # mall / podium / industrial warehouse
                elif btype in ("industrial", "warehouse", "school", "retail", "house"):
                    bh = 12.0 + rnd1 * 24.0
                else:
                    bh = hmin + (rnd1 ** 1.45) * (hmax - hmin)

            # Clamp extreme aspect ratios so slender towers look refined and never degenerate
            bw = max(12.0, min(bw, 130.0))
            bd = max(12.0, min(bd, 130.0))
            if bh > 120.0:
                bw = max(22.0, min(bw, 68.0))
                bd = max(22.0, min(bd, 68.0))

            # Classify architectural archetype:
            # 0 = HK Cruciform / slender residential tower
            # 1 = Modern reflective glass commercial skyscraper
            # 2 = Mid-rise urban concrete/glass block
            # 3 = Wide industrial / port / commercial podium
            if bw > 62.0 or bd > 62.0 or (bh < 26.0 and bw * bd > 1600.0):
                arch = 3
            elif bh >= 65.0:
                if btype in ("commercial", "office", "hotel") or (is_cbd and rnd2 > hk_bias):
                    arch = 1
                elif rnd2 < hk_bias:
                    arch = 0
                else:
                    arch = 1
            elif bh >= 32.0:
                arch = 0 if (rnd2 < hk_bias * 0.75 and max(bw, bd) < 42.0) else 2
            else:
                arch = 2

            # Palette index (0..15): HK warm ivory/pastel/glass vs SZ crisp blue-silver-modern
            if arch == 1:
                pal = int(rnd2 * 5.0) % 5          # 0..4: modern glass tints (blue/silver/cyan/champagne/slate)
            elif arch == 0:
                pal = 5 + int(rnd1 * 6.0) % 6      # 5..10: HK warm ivory, cream, soft peach, mint-grey, sandstone
            elif arch == 2:
                pal = 5 + int(rnd2 * 8.0) % 8      # 5..12: urban concrete & residential mix
            else:
                pal = 11 + int(rnd1 * 5.0) % 5     # 11..15: industrial light grey/cool concrete

            tier = 1 if bh >= 58.0 else 0
            flags = 1 if (is_cbd or bh >= 55.0) else 0
            buildings.append((cx, cz, gy, bw, bh, bd, yaw, arch, pal, tier, flags))
            added += 1

        print(f"  -> {name}: OSM elements={len(els)}, added={added} (total={len(buildings)})")
        time.sleep(0.4)

    # Supplement any sparse satellite-detected urban areas outside dense OSM hits (e.g. outer Bao'an, Tuen Mun, Kowloon fill)
    umask_path = os.path.join(TERRAIN_DIR, "urban_mask.png")
    if os.path.exists(umask_path):
        u_arr = np.asarray(Image.open(umask_path).convert("L"))
        half = TERRAIN_SIZE * 0.5
        infill_added = 0
        # Coarse 240m check: only add infill where NO OSM building exists within 220m!
        occ_coarse = set((int(math.floor(b[0] / 220.0)), int(math.floor(b[1] / 220.0))) for b in buildings)
        for gz_i in range(-180, 95):
            for gx_i in range(-195, 85):
                wx = gx_i * 220.0
                wz = gz_i * 220.0
                if (gx_i, gz_i) in occ_coarse:
                    continue
                if in_excluded(wx, wz):
                    continue
                # Map to urban_mask pixel
                ix = int((wx - (TERRAIN_OFFSET_X - half)) / TERRAIN_SIZE * (DEM_RES - 1))
                iz = int((wz - (TERRAIN_OFFSET_Z - half)) / TERRAIN_SIZE * (DEM_RES - 1))
                if not (4 <= ix < DEM_RES - 4 and 4 <= iz < DEM_RES - 4):
                    continue
                if u_arr[iz, ix] < 128:
                    continue
                gy = sample_h(wx, wz)
                if gy < 2.2 or gy > 85.0:
                    continue
                # Add 2 clean street-aligned buildings in this urban block
                base_yaw = round(hash2(gx_i * 3.1, gz_i * 5.7) * 4.0) * (math.pi * 0.25)
                for k in range(2):
                    ox = (hash2(gx_i * 11 + k, gz_i * 7) - 0.5) * 110.0
                    oz = (hash2(gx_i * 7, gz_i * 13 + k) - 0.5) * 110.0
                    px, pz = wx + ox, wz + oz
                    if in_excluded(px, pz):
                        continue
                    py = sample_h(px, pz)
                    if py < 2.2 or py > 88.0:
                        continue
                    r1 = hash2(px * 0.03, pz * 0.05)
                    r2 = hash2(px * 0.07, pz * 0.02)
                    bw = 24.0 + r1 * 26.0
                    bd = 22.0 + r2 * 24.0
                    bh = 22.0 + (r1 ** 1.6) * 76.0
                    arch = 0 if (bh > 52.0 and r2 > 0.45) else (2 if bh > 26.0 else 3)
                    pal = 5 + int(r2 * 9.0) % 9
                    tier = 1 if bh >= 58.0 else 0
                    buildings.append((px, pz, py, bw, bh, bd, base_yaw, arch, pal, tier, 0))
                    infill_added += 1
                    if infill_added >= 4200:
                        break
                if infill_added >= 4200:
                    break
            if infill_added >= 4200:
                break
        print(f"  -> Satellite urban infill added: {infill_added} buildings")

    # Write compact binary file
    out_path = os.path.join(TERRAIN_DIR, "buildings_gba.bin")
    with open(out_path, "wb") as f:
        f.write(struct.pack("<II", 0x47424142, len(buildings)))
        for b in buildings:
            f.write(struct.pack("<fffffffBBBB", *b))

    t1_cnt = sum(1 for b in buildings if b[9] == 1)
    t0_cnt = len(buildings) - t1_cnt
    print(f"SAVED {out_path}: {len(buildings)} real GBA buildings (skyline={t1_cnt}, urban={t0_cnt}), {os.path.getsize(out_path)/1024:.1f} KB in {time.time()-t0:.1f}s")


if __name__ == "__main__":
    main()
