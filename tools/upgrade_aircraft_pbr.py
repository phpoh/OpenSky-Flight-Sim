#!/usr/bin/env python3
"""
Upgrade Boeing 777-300ER PBR surface realism (real-footage look):
  1. Generate a crisp 2048x2048 livery_normal.png with sharp aluminum skin panel
     seams, subtle fuselage lap joints, control-surface hinge lines, and
     micro-rivet surface variation (replaces blurry low-contrast normal map).
  2. Generate a matching 2048x2048 livery_roughness.png:
       - Painted white/green fuselage & tail: glossy aviation polyurethane clearcoat (rough ~0.26)
       - Darker panel seams, flap tracks & belly service panels: subtly weathered matte (rough ~0.58)
       - Window frames & dark accents: satin contrast
  3. Subtle photographic micro-weathering overlay on livery_cpa.png? Keep original crisp
     Cathay Pacific livery intact and add realism via PBR normal + roughness maps!
"""

import os
import numpy as np
from PIL import Image, ImageFilter

PROJECT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AIRCRAFT_DIR = os.path.join(PROJECT_DIR, "assets", "aircraft")
LIV_PATH = os.path.join(AIRCRAFT_DIR, "livery_cpa.png")
NOR_PATH = os.path.join(AIRCRAFT_DIR, "livery_normal.png")
ROUGH_PATH = os.path.join(AIRCRAFT_DIR, "livery_roughness.png")


def main():
    liv = np.asarray(Image.open(LIV_PATH).convert("RGB"), dtype=np.float32) / 255.0
    H, W = liv.shape[:2]
    lum = 0.299 * liv[:, :, 0] + 0.587 * liv[:, :, 1] + 0.114 * liv[:, :, 2]

    # Extract fine panel lines & doors directly from high-pass luminance edges of CPA.png
    blur_small = np.asarray(Image.fromarray((lum * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1.5)), dtype=np.float32) / 255.0
    blur_med = np.asarray(Image.fromarray((lum * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(5.0)), dtype=np.float32) / 255.0
    # Dark lines relative to local surround = panel seams / doors / vents / windows
    seam = np.clip((blur_small - lum) * 3.8, 0.0, 1.0)
    # Ignore deep black cabin windows so windows don't create bumpy craters
    is_win = lum < 0.14
    seam[is_win] *= 0.18

    # Subtle realistic aircraft aluminum skin oil-canning / panel waviness (very fine, photographic!)
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    grid_x = np.abs(np.sin(xx * np.pi / 48.0))
    grid_y = np.abs(np.sin(yy * np.pi / 44.0))
    panel_groove = ((grid_x < 0.045) | (grid_y < 0.045)).astype(np.float32) * 0.22
    # Oil-canning gentle skin pillow inside each fuselage panel
    oil_can = (np.sin(xx * np.pi / 48.0) * np.sin(yy * np.pi / 44.0)) * 0.06
    # Combine heightfield
    height = 0.5 - seam * 0.55 - panel_groove * 0.28 + oil_can

    # Compute crisp tangent-space normal map (OpenGL +Y up -> Godot standard normal map)
    gx = np.gradient(height, axis=1) * 2.2
    gy = np.gradient(height, axis=0) * 2.2
    nx = -gx
    ny = -gy
    nz = np.ones_like(nx)
    inv = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    nmap = np.stack([(nx * inv) * 0.5 + 0.5, (ny * inv) * 0.5 + 0.5, (nz * inv) * 0.5 + 0.5], axis=-1)
    Image.fromarray(np.clip(nmap * 255.0, 0, 255).astype(np.uint8), mode="RGB").save(NOR_PATH, optimize=True)

    # Build PBR roughness map (0.0 = mirror glass, 0.26 = glossy polyurethane paint, 0.58 = panel seams/weathered)
    # Bright painted fuselage/wings = glossy ~0.27; grey belly/corogard wing box = satin ~0.42; seams = matte ~0.62; windows = 0.08
    chroma = np.max(liv, axis=-1) - np.min(liv, axis=-1)
    is_grey_wing = (lum > 0.35) & (lum < 0.72) & (chroma < 0.08)
    rough = np.full((H, W), 0.27, dtype=np.float32)
    rough[is_grey_wing] = 0.42
    rough = np.clip(rough + seam * 0.34 + panel_groove * 0.16 + (blur_med - lum) * 0.18, 0.16, 0.78)
    rough[is_win] = 0.09
    Image.fromarray(np.clip(rough * 255.0, 0, 255).astype(np.uint8), mode="L").save(ROUGH_PATH, optimize=True)
    print(f"Saved {NOR_PATH} and {ROUGH_PATH} ({H}x{W})")


if __name__ == "__main__":
    main()
