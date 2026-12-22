# Third-Party Open-Source Assets & Attributions

While all GDScript code, GLSL shaders, flight physics, DSP audio engine, and scenery pipeline scripts in this repository are **100% AI-authored under the MIT License**, this project gratefully builds upon the following open-source community assets:

## 1. FlightGear Boeing 777 Aircraft & Cockpit (`assets/aircraft/`, `cockpit/`, `assets/audio/touchdown.wav`, `flaps_motor.wav`, `switch_click.wav`, `lever_clunk.wav`, `ap_click.wav`)
- **Source**: [FlightGear 777](https://gitlab.com/flightgear/fgdata) open-source aircraft project (Justin Smithies, Syd Adams, Hyde Yamakawa, and FlightGear contributors)
- **License**: **GNU General Public License v2.0 or later (GPL-2.0+)**
- **Usage**: Converted from AC3D/XML to articulated Godot OBJ meshes and cockpit textures/sounds.

## 2. Poly Haven HDRI Sky & Ground PBR Textures (`assets/sky.hdr`, `assets/grass_*.jpg`, `assets/runway_*.jpg`)
- **Source**: [Poly Haven](https://polyhaven.com/)
- **License**: **CC0 1.0 Universal (Public Domain)**

## 3. Elevation & Satellite Scenery Pipeline (`tools/fetch_real_scenery.py`, `tools/upgrade_scenery_hd.py`)
- **Elevation Data**: AWS Open Data Terrain Tiles (Mapzen Terrarium format, derived from SRTM / GMTED / NED public elevation datasets).
- **Satellite Imagery**: Esri World Imagery public tile service (for non-commercial demonstration / educational orthophoto scenery generation; users regenerating scenery for other regions should respect tile provider terms of use or swap in open Sentinel-2 / OpenAerialMap imagery).

## 4. Aerodynamics Methodology Reference
- Flight dynamics coefficient formulation inspired by **[JSBSim](https://github.com/JSBSim-Team/jsbsim)** (LGPL-2.1) open-source flight dynamics methodology; all GDScript equations in `flight_model.gd` are clean-room re-implementations.
