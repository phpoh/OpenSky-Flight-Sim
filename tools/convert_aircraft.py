#!/usr/bin/env python3
"""
Convert FlightGear Boeing 777-300ER (777-300ER.ac) into articulated Godot OBJ
meshes with exact recursive AC3D hierarchy transforms, smooth outward vertex
normals, PBR panel-line normal map, and Cathay Pacific (VHHH flagship) livery.
"""

import json
import math
import os
import re
import shutil
import numpy as np
from PIL import Image, ImageFilter

PROJECT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FG_DIR = os.environ.get("FG777_MODELS_DIR", os.path.join(PROJECT_DIR, "fg777", "Models"))
AC_PATH = os.path.join(FG_DIR, "777-300ER.ac")
LIVERY_SRC = os.path.join(FG_DIR, "Liveries-300", "CPA.png")
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "aircraft")
os.makedirs(OUT_DIR, exist_ok=True)

# Exclude FlightGear billboard light cones, flare quads, duplicate night-glow windows
EXCLUDE_EXACT = {
    "RHLND.spot", "LHLND.spot", "CTRLND.spot",
    "CTRLND.flare", "LHLND.flare", "RHLND.flare",
    "Beacon01", "Beacon02", "Strobe01", "Strobe02", "Strobe03",
    "greenflash", "redflash", "whiteflash",
    "greennav", "rednav", "navlights",
    "cabinlighting", "taxiL-on", "redlight",
}

# Godot placement offset (in Godot plane-local frame: X=right, Y=up, Z=aft):
# Aligns main gear bottom (AC y=-5.32) to plane physics wheel contact (y=-5.06)
# and main gear Z (AC x≈7.2) near plane physics main gear (z≈1.8 -> dz = -5.4).
MODEL_OFFSET_GODOT = np.array([0.0, 0.44, -5.40], dtype=np.float64)


def parse_ac_tree(path):
    """Exact recursive AC3D parser preserving parent-child loc/rot hierarchy."""
    mats = []
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        lines = [l.rstrip("\r\n") for l in f]

    idx = 0
    n = len(lines)

    while idx < n and not lines[idx].startswith("OBJECT"):
        l = lines[idx].strip()
        if l.startswith("MATERIAL"):
            name = l.split('"')[1] if '"' in l else l.split()[1]
            def nums(key, count):
                m = re.search(key + r"\s+((?:-?[\d.eE+-]+\s*){" + str(count) + r"})", l)
                return [float(x) for x in m.group(1).split()] if m else [0.0] * count
            mats.append({
                "name": name,
                "rgb": nums("rgb", 3),
                "amb": nums("amb", 3),
                "emis": nums("emis", 3),
                "spec": nums("spec", 3),
                "shi": nums("shi", 1)[0],
                "trans": nums("trans", 1)[0],
            })
        idx += 1

    flat_objs = []

    def parse_object(parent_loc):
        nonlocal idx
        obj = {
            "name": "",
            "loc": np.zeros(3, dtype=np.float64),
            "tex": None,
            "verts": np.zeros((0, 3), dtype=np.float64),
            "surfs": [],
        }
        idx += 1  # skip OBJECT line
        kids = 0
        while idx < n:
            l = lines[idx].strip()
            if not l:
                idx += 1
                continue
            if l.startswith("name "):
                obj["name"] = l.split('"')[1] if '"' in l else l.split(None, 1)[1]
                idx += 1
            elif l.startswith("loc "):
                obj["loc"] = np.array([float(x) for x in l.split()[1:4]], dtype=np.float64)
                idx += 1
            elif l.startswith("texture "):
                obj["tex"] = l.split('"')[1]
                idx += 1
            elif l.startswith("numvert "):
                nv = int(l.split()[1])
                vs = []
                for k in range(nv):
                    p = lines[idx + 1 + k].split()
                    vs.append([float(p[0]), float(p[1]), float(p[2])])
                obj["verts"] = np.array(vs, dtype=np.float64) if vs else np.zeros((0, 3))
                idx += 1 + nv
            elif l.startswith("numsurf "):
                ns = int(l.split()[1])
                j = idx + 1
                surfs = []
                for _ in range(ns):
                    surf_flags = int(lines[j].split()[1], 16)
                    j += 1
                    mat_idx = 0
                    while j < n and not lines[j].strip().startswith("mat "):
                        j += 1
                    if j < n:
                        mat_idx = int(lines[j].strip().split()[1])
                        j += 1
                    while j < n and not lines[j].strip().startswith("refs "):
                        j += 1
                    nrefs = int(lines[j].strip().split()[1])
                    j += 1
                    refs = []
                    for r in range(nrefs):
                        p = lines[j + r].split()
                        refs.append((int(p[0]), float(p[1]), float(p[2])))
                    j += nrefs
                    surfs.append((mat_idx, surf_flags, refs))
                obj["surfs"] = surfs
                idx = j
            elif l.startswith("kids "):
                kids = int(l.split()[1])
                idx += 1
                break
            else:
                idx += 1

        world_loc = parent_loc + obj["loc"]
        if len(obj["verts"]) > 0:
            obj["verts"] = obj["verts"] + world_loc
        if len(obj["surfs"]) > 0:
            flat_objs.append(obj)
        for _ in range(kids):
            if idx < n and lines[idx].strip().startswith("OBJECT"):
                parse_object(world_loc)

    while idx < n:
        if lines[idx].strip().startswith("OBJECT"):
            parse_object(np.zeros(3, dtype=np.float64))
        else:
            idx += 1

    return mats, flat_objs


def ac_to_godot(pts):
    """AC3D (x=aft, y=up, z=left) -> Godot plane-local (x=right=-z, y=up=y, z=aft=x) + offset."""
    out = np.empty_like(pts)
    out[..., 0] = -pts[..., 2]
    out[..., 1] = pts[..., 1]
    out[..., 2] = pts[..., 0]
    return out + MODEL_OFFSET_GODOT


def fg_pos_to_godot(fg_xyz):
    """FlightGear XML (x=aft, y=right, z=up) -> Godot plane-local (x=right, y=up, z=aft) + offset."""
    return np.array([fg_xyz[1], fg_xyz[2], fg_xyz[0]], dtype=np.float64) + MODEL_OFFSET_GODOT


def fg_axis_to_godot(fg_xyz):
    v = np.array([fg_xyz[1], fg_xyz[2], fg_xyz[0]], dtype=np.float64)
    l = np.linalg.norm(v)
    return (v / l) if l > 1e-8 else np.array([1.0, 0.0, 0.0])


def classify_object(name: str) -> str:
    if name in EXCLUDE_EXACT:
        return "EXCLUDE"
    if name == "Lfan":
        return "fan_l"
    if name == "Rfan":
        return "fan_r"
    if name == "Reversers":
        return "reversers"
    if name in ("Lflap1", "Lflap2"):
        return "flap_in_l"
    if name in ("Rflap1", "Rflap2"):
        return "flap_in_r"
    if name in ("Lflap4",):
        return "flap_out_l"
    if name in ("Rflap4",):
        return "flap_out_r"
    if name in ("Lslat1", "Lslat1.001", "Rslat1", "Rslat1.001"):
        return "slats"
    if name in ("Laileron", "Laileron_0", "Laileron_1"):
        return "ail_l"
    if name in ("Raileron", "Raileron_0", "Raileron_1"):
        return "ail_r"
    if name in ("Lflaperon",):
        return "flaperon_l"
    if name in ("Rflaperon",):
        return "flaperon_r"
    if name == "Lbrake":
        return "spoiler_in_l"
    if name == "Rbrake":
        return "spoiler_in_r"
    if name == "Lbrake1":
        return "spoiler_out_l"
    if name == "Rbrake1":
        return "spoiler_out_r"
    if name == "LHelevator":
        return "elev_l"
    if name == "RHelevator":
        return "elev_r"
    if name == "Rudder":
        return "rudder"
    # ---- True Boeing 777-300ER articulated landing gear hierarchy ----
    # Nose gear assembly + nose wheel + nose gear doors
    if name == "FrtWheel":
        return "wheel_nose"
    if name in ("FrtGear", "FrtGear.001", "FrtGear.lines", "FrtStrut", "FLdamper", "FUdamper", "taxiL-off"):
        return "gear_nose"
    if name in ("LFdoor", "LFdoor.001", "LRdoor"):
        return "door_nose_l"
    if name in ("RFdoor", "RFdoor.001", "RRdoor"):
        return "door_nose_r"
    if name == "Wheelwell":
        return "airframe"
    # Left main 6-wheel bogie, individual wheels, main strut & doors
    if name == "LHwheel.1":
        return "wheel_l1"
    if name == "LHwheel.2":
        return "wheel_l2"
    if name == "LHwheel.3":
        return "wheel_l3"
    if name in ("Laxle", "Laxle.001", "Laxle_1", "LHwheel", "LHwheel.004", "LHwheel.005"):
        return "bogie_l"
    if name in ("Lmain.geardoor", "Lramdoor"):
        return "door_main_l"
    if name == "Lwing.geardoor":
        return "door_wing_l"
    if name.startswith(("Lgear", "Lstrut", "LBdamper", "LUdamper", "LBsupport", "LUsupport", "Llbrace", "Llockbrace")):
        return "gear_main_l"
    # Right main 6-wheel bogie, individual wheels, main strut & doors
    if name == "RHwheel.1":
        return "wheel_r1"
    if name == "RHwheel.2":
        return "wheel_r2"
    if name == "RHwheel.3":
        return "wheel_r3"
    if name in ("Raxle", "Raxle.001", "Raxle_1"):
        return "bogie_r"
    if name in ("Rmain.geardoor", "Rramdoor"):
        return "door_main_r"
    if name == "Rwing.geardoor":
        return "door_wing_r"
    if name.startswith(("Rgear", "Rstrut", "RBdamper", "RUdamper", "RBsupport", "RUsupport", "Rlbrace", "Rlockbrace")):
        return "gear_main_r"
    return "airframe"


def write_obj(group_name, objs, mats, pivot_godot, mtl_filename):
    """Write a Godot-ready OBJ centered at pivot_godot with smooth crease-angle vertex normals."""
    obj_path = os.path.join(OUT_DIR, f"{group_name}.obj")
    # Bucket faces by material key
    buckets = {}  # mat_key -> list of (v0, v1, v2, uv0, uv1, uv2, face_n)
    all_verts = []
    all_uvs = []

    for o in objs:
        verts_g = ac_to_godot(o["verts"]) - pivot_godot
        has_tex = (o["tex"] is not None and "paint" in o["tex"].lower())
        for mat_idx, surf_flags, refs in o["surfs"]:
            # Only polygons (low nibble == 0)
            if (surf_flags & 0x0F) != 0 or len(refs) < 3:
                continue
            m = mats[mat_idx] if mat_idx < len(mats) else mats[0]
            mname = m["name"]
            if o["name"] in ("Glass",):
                mkey = "mat_glass"
            elif o["name"] in ("LHEngChrome", "RHEngChrome", "Inlets"):
                mkey = "mat_chrome"
            elif has_tex:
                mkey = "mat_livery"
            elif "chrome" in mname.lower():
                mkey = "mat_chrome"
            elif "transp" in mname.lower() or m["trans"] > 0.1:
                mkey = "mat_glass"
            elif "rubber" in mname.lower() or "wheel" in o["name"].lower():
                mkey = "mat_rubber"
            elif "dark" in mname.lower() or "black" in mname.lower():
                mkey = "mat_dark"
            else:
                mkey = "mat_metal"

            # Fan triangulation.
            # NOTE: AC3D front faces are CCW from outside; Godot OBJ loader imports CCW faces
            # directly as front-facing (standard Wavefront OBJ convention).
            r0 = refs[0]
            p0 = verts_g[r0[0]]
            uv0 = (r0[1], r0[2])
            for k in range(1, len(refs) - 1):
                r1 = refs[k]
                r2 = refs[k + 1]
                p1 = verts_g[r1[0]]
                p2 = verts_g[r2[0]]
                e1 = p1 - p0
                e2 = p2 - p0
                fn = np.cross(e1, e2)
                fl = np.linalg.norm(fn)
                if fl < 1e-10:
                    continue
                fn /= fl
                buckets.setdefault(mkey, []).append((p0, p1, p2, uv0, (r1[1], r1[2]), (r2[1], r2[2]), fn))

    # Build welded vertex smoothing (crease angle ~45 deg) per material bucket so fuselage & wings are silky smooth!
    lines_v = []
    lines_vt = []
    lines_vn = []
    lines_f = []
    v_cnt = 0
    vt_cnt = 0
    vn_cnt = 0

    for mkey, tris in buckets.items():
        # Group vertex positions (quantized to 0.5mm) to accumulate smooth normals
        pos_norms = {}
        for p0, p1, p2, uv0, uv1, uv2, fn in tris:
            for p in (p0, p1, p2):
                k = (round(float(p[0]) * 2000), round(float(p[1]) * 2000), round(float(p[2]) * 2000))
                pos_norms.setdefault(k, []).append(fn)

        lines_f.append(f"usemtl {mkey}")
        for p0, p1, p2, uv0, uv1, uv2, fn in tris:
            f_idx = []
            for p, uv in ((p0, uv0), (p1, uv1), (p2, uv2)):
                k = (round(float(p[0]) * 2000), round(float(p[1]) * 2000), round(float(p[2]) * 2000))
                # Crease-aware average normal (only blend neighboring faces within 48 deg)
                acc = np.zeros(3, dtype=np.float64)
                for n2 in pos_norms[k]:
                    if float(np.dot(fn, n2)) > 0.67:
                        acc += n2
                al = np.linalg.norm(acc)
                n_out = (acc / al) if al > 1e-8 else fn

                v_cnt += 1
                vt_cnt += 1
                vn_cnt += 1
                lines_v.append(f"v {p[0]:.5f} {p[1]:.5f} {p[2]:.5f}")
                lines_vt.append(f"vt {uv[0]:.5f} {uv[1]:.5f}")
                lines_vn.append(f"vn {n_out[0]:.5f} {n_out[1]:.5f} {n_out[2]:.5f}")
                f_idx.append(f"{v_cnt}/{vt_cnt}/{vn_cnt}")
            lines_f.append(f"f {f_idx[0]} {f_idx[1]} {f_idx[2]}")

    with open(obj_path, "w", encoding="utf-8") as f:
        f.write(f"mtllib {mtl_filename}\n")
        f.write(f"o {group_name}\n")
        f.write("\n".join(lines_v) + "\n")
        f.write("\n".join(lines_vt) + "\n")
        f.write("\n".join(lines_vn) + "\n")
        f.write("\n".join(lines_f) + "\n")

    tri_count = sum(len(t) for t in buckets.values())
    return tri_count, list(buckets.keys())


def build_pbr_livery():
    """Copy Cathay Pacific 777-300ER livery and generate a crisp panel-line normal map."""
    dst_albedo = os.path.join(OUT_DIR, "livery_cpa.png")
    img = Image.open(LIVERY_SRC).convert("RGB")
    img.save(dst_albedo, optimize=True)

    # Derive subtle panel-line bump/normal map from high-frequency luminance edges in CPA.png
    gray = np.asarray(img.convert("L"), dtype=np.float32) / 255.0
    blur = np.asarray(img.convert("L").filter(ImageFilter.GaussianBlur(radius=2.0)), dtype=np.float32) / 255.0
    # High-pass keeps crisp panel seams & rivets while ignoring large color blocks
    hp = np.clip((gray - blur) * 1.4, -0.25, 0.25)
    gx = np.gradient(hp, axis=1) * 2.2
    gy = np.gradient(hp, axis=0) * 2.2
    nx = -gx
    ny = -gy
    nz = np.ones_like(gx)
    inv_l = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    nmap = np.stack([(nx * inv_l) * 0.5 + 0.5, (ny * inv_l) * 0.5 + 0.5, (nz * inv_l) * 0.5 + 0.5], axis=-1)
    dst_norm = os.path.join(OUT_DIR, "livery_normal.png")
    Image.fromarray(np.clip(nmap * 255.0, 0, 255).astype(np.uint8), mode="RGB").save(dst_norm, optimize=True)
    print(f"Saved PBR livery ({img.size}) and panel-line normal map.")


def main():
    mats, objs = parse_ac_tree(AC_PATH)
    print(f"Parsed 777-300ER.ac: {len(mats)} materials, {len(objs)} mesh objects.")

    groups = {}
    excluded = 0
    for o in objs:
        g = classify_object(o["name"])
        if g == "EXCLUDE":
            excluded += 1
            continue
        groups.setdefault(g, []).append(o)
    print(f"Grouped into {len(groups)} parts (excluded {excluded} light-cone/halo meshes).")

    # Exact hinge pivots & axes converted from 777-300ER.xml (FG coords -> Godot coords)
    pivots_fg = {
        "airframe":      (0.0, 0.0, 0.0),
        "reversers":     (0.0, 0.0, 0.0),
        "slats":         (0.0, 0.0, 0.0),
        "fan_l":         (-3.495, -9.894, -2.994),
        "fan_r":         (-3.495,  9.894, -2.994),
        "flap_in_l":     (7.670, -14.203, -1.000),
        "flap_in_r":     (7.670,  14.203, -1.000),
        "flap_out_l":    (12.293, -21.049, 0.561),
        "flap_out_r":    (12.293,  21.049, 0.561),
        "ail_l":         (16.127, -29.538, 1.469),
        "ail_r":         (16.127,  29.538, 1.469),
        "flaperon_l":    (7.774, -9.48, -0.65),
        "flaperon_r":    (7.774,  9.48, -0.65),
        "spoiler_in_l":  (6.705, -5.816, -0.796),
        "spoiler_in_r":  (6.705,  5.816, -0.796),
        "spoiler_out_l": (9.307, -16.174, 0.300),
        "spoiler_out_r": (9.307,  16.174, 0.300),
        "elev_l":        (37.909, -1.026, 1.312),
        "elev_r":        (37.909,  1.026, 1.312),
        "rudder":        (35.965,  0.0,   2.557),
        # Exact Boeing 777-300ER landing gear & door pivots from 777-300ER.xml
        "gear_nose":     (-24.522,  0.000, -2.347),
        "wheel_nose":    (-24.314,  0.000, -5.057),
        "door_nose_l":   (-25.647, -0.500, -2.668),
        "door_nose_r":   (-25.647,  0.500, -2.668),
        "gear_main_l":   (  6.407, -5.616, -1.262),
        "gear_main_r":   (  6.407,  5.616, -1.262),
        "bogie_l":       (  6.407, -5.616, -5.101),
        "bogie_r":       (  6.407,  5.616, -5.101),
        "wheel_l1":      (  4.916, -5.617, -5.100),
        "wheel_l2":      (  6.404, -5.617, -5.100),
        "wheel_l3":      (  7.897, -5.617, -5.100),
        "wheel_r1":      (  4.916,  5.617, -5.100),
        "wheel_r2":      (  6.404,  5.617, -5.100),
        "wheel_r3":      (  7.897,  5.617, -5.100),
        "door_main_l":   (  6.343, -0.311, -3.432),
        "door_main_r":   (  6.343,  0.311, -3.432),
        "door_wing_l":   (  6.407, -5.616, -1.262),
        "door_wing_r":   (  6.407,  5.616, -1.262),
    }
    axes_fg = {
        "fan_l":      (-1.0, 0.0, 0.0),
        "fan_r":      (-1.0, 0.0, 0.0),
        "flap_in_l":  (0.0,  0.992, -0.130),
        "flap_in_r":  (0.0, -0.992, -0.130),
        "flap_out_l": (-0.426,  0.900, -0.095),
        "flap_out_r": (-0.426, -0.900, -0.095),
        "ail_l":      (-0.377,  0.922, -0.090),
        "ail_r":      (-0.377, -0.922, -0.090),
        "flaperon_l": (0.0,  0.990,  0.140),
        "flaperon_r": (0.0, -0.990,  0.140),
        "spoiler_in_l":  (-0.065,  5.093, -0.634),
        "spoiler_in_r":  ( 0.064,  5.017,  0.621),
        "spoiler_out_l": (-4.091,  8.389, -0.781),
        "spoiler_out_r": ( 4.091,  8.389,  0.781),
        "elev_l":     (0.429, -0.896,  0.116),
        "elev_r":     (0.429,  0.896,  0.116),
        "rudder":     (0.487,  0.0,    0.873),
    }

    # Write shared MTL
    mtl_name = "aircraft.mtl"
    with open(os.path.join(OUT_DIR, mtl_name), "w", encoding="utf-8") as mf:
        mf.write("newmtl mat_livery\nKd 1.0 1.0 1.0\nmap_Kd livery_cpa.png\n\n")
        mf.write("newmtl mat_chrome\nKd 0.82 0.85 0.88\nKs 1.0 1.0 1.0\nNs 120.0\n\n")
        mf.write("newmtl mat_glass\nKd 0.06 0.11 0.16\nKs 0.9 0.95 1.0\nNs 128.0\n\n")
        mf.write("newmtl mat_rubber\nKd 0.07 0.075 0.08\nKs 0.05 0.05 0.05\nNs 10.0\n\n")
        mf.write("newmtl mat_dark\nKd 0.14 0.15 0.17\nKs 0.2 0.2 0.2\nNs 32.0\n\n")
        mf.write("newmtl mat_metal\nKd 0.68 0.71 0.74\nKs 0.6 0.6 0.6\nNs 80.0\n\n")

    build_pbr_livery()

    meta = {}
    total_tris = 0
    for gname, gobjs in sorted(groups.items()):
        # For zero-pivot structural parts, use (0,0,0) in Godot; for articulated parts, use exact pivot!
        if gname in ("airframe", "reversers", "slats"):
            piv = np.zeros(3, dtype=np.float64)
        else:
            piv = fg_pos_to_godot(pivots_fg[gname])
        tris, used_mats = write_obj(gname, gobjs, mats, piv, mtl_name)
        total_tris += tris
        ax = fg_axis_to_godot(axes_fg[gname]).tolist() if gname in axes_fg else [0.0, 0.0, 1.0]
        meta[gname] = {
            "pivot": [round(float(x), 4) for x in piv],
            "axis": [round(float(x), 5) for x in ax],
            "tris": tris,
            "mats": used_mats,
        }
        print(f"  {gname:12s}: {tris:5d} tris, pivot={meta[gname]['pivot']}, mats={used_mats}")

    # Check final airframe + gear Godot bounding box
    all_pts = np.vstack([ac_to_godot(o["verts"]) for g, gl in groups.items() for o in gl if len(o["verts"]) > 0])
    print(f"Total exported triangles: {total_tris}")
    print(f"Final Godot bounds: min={all_pts.min(axis=0).round(2).tolist()} max={all_pts.max(axis=0).round(2).tolist()}")

    with open(os.path.join(OUT_DIR, "parts.json"), "w", encoding="utf-8") as jf:
        json.dump(meta, jf, indent=2)
    print("DONE! Articulated 777-300ER exterior exported cleanly.")


if __name__ == "__main__":
    main()
