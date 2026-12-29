<div align="center">

# ✈️ OpenSky Flight 3D

### **Photorealistic Open-Source 3D Flight Simulator · Boeing 777-300ER · 72 km Hong Kong (VHHH / Victoria Harbour) & Shenzhen (CBD / ZGSZ) Real Scenery · 120 Hz 6-DOF Physics**

[![AI Built](https://img.shields.io/badge/100%25_Built_by-AI-ff6b35?style=for-the-badge&logo=sparkles&logoColor=white)](#-important-notice)
[![License](https://img.shields.io/badge/Code_License-MIT_(Free_to_Use)-22c55e?style=for-the-badge)](./LICENSE)
[![Godot Engine](https://img.shields.io/badge/Godot-4.3_Forward+-478cbf?style=for-the-badge&logo=godot-engine&logoColor=white)](https://godotengine.org/)
[![Physics](https://img.shields.io/badge/FDM-120Hz_6--DOF-8b5cf6?style=for-the-badge)](#-key-features)
[![Platform](https://img.shields.io/badge/Platform-macOS_%7C_Windows_%7C_Linux-0ea5e9?style=for-the-badge)](#-quick-start)

**[简体中文](./README.md)** · **[English](./README_EN.md)** · **[Changelog](./CHANGELOG.md)** · **[Contributing](./CONTRIBUTING.md)** · **[Third-Party Licenses](./THIRD_PARTY_LICENSES.md)**

<br/>

<img src="docs/screenshots/04_gear_retract.jpg" alt="OpenSky Flight 3D - Boeing 777-300ER Soaring Over Hong Kong Victoria Harbour" width="100%" />

</div>

---

> [!IMPORTANT]
> ## 🤖 100% Built by AI · Maximum Freedom · Free for Anyone to Use!
>
> **This entire flight simulator — GDScript codebase, custom PBR GLSL shaders, 6-DOF flight dynamics, real-time heavy turbofan DSP audio synthesizer, and satellite/DEM scenery pipeline — was written and iteratively GPU-verified by AI.**
>
> - **Maximum Freedom to Use**: All AI-authored code, shaders, and tools are released under the ultra-permissive **[MIT License](./LICENSE)**. **Anyone is free to play, learn, fork, modify, redistribute, or build commercial projects on top of it with zero restrictions!**
> - *(Third-party open-source 3D aircraft meshes & PBR textures from FlightGear and Poly Haven retain their original attributions and licenses — see [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md).)*

---

## 📸 Real-Time GPU Gallery

> Every screenshot below is captured live on an **Intel Core i5 + Intel Iris Plus integrated GPU (1536 MB VRAM)** at native 1600×900 in Godot 4.3 Vulkan Forward+.

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/06_aerial_panorama.jpg" alt="Hong Kong VHHH 3-Runway Aerial Panorama" />
      <p align="center"><b>Hong Kong VHHH 3-Runway Hub</b> — All 3 playable 3D runways (07R/07C/07L), Norman Foster vaulted T1/Midfield, 61 multi-livery 3D airliners & GTA-style satellite minimap</p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/07_cockpit_interactive.jpg" alt="Interactive 3D Boeing 777 Cockpit" />
      <p align="center"><b>Interactive 3D 777 Flight Deck (60 FPS)</b> — Live PFD/ND/EICAS displays, 16 clickable illuminated switches/levers & real 3D parked fleet outside the windshield</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/09_shenzhen_skyline.jpg" alt="Shenzhen Bay & Futian Ping An Skyline" />
      <p align="center"><b>Cross-Border Shenzhen Skyline</b> — Shenzhen Bay Bridge, Spring Bamboo (392 m), Ping An (599 m) & automatic amber "SZ" minimap badge across the border</p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/10_szx_airport_approach.jpg" alt="Shenzhen Bao'an Airport ZGSZ Final Approach" />
      <p align="center"><b>Shenzhen Bao'an Airport (ZGSZ) Approach</b> — 3 landable 3D runways, iconic Manta Ray T3 & X-Satellite Hall with CAT IIIB precision autoland</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/05_departure_bridge.jpg" alt="Hong Kong Tsing Ma Bridge & Kowloon" />
      <p align="center"><b>Tsing Ma & Kap Shui Mun Bridges</b> — World-class suspension & cable-stayed bridges, Kwai Chung container port & Kowloon/Victoria Harbour skyline</p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/08_golden_sunset.jpg" alt="Golden Sunset Over Victoria Harbour" />
      <p align="center"><b>Golden-Hour Victoria Harbour (Press N)</b> — 25,871 real OSM buildings with Rayleigh+Mie aerial haze, Fresnel glass reflections & moving cargo ships</p>
    </td>
  </tr>
</table>

---

## ✨ Key Features

- **Real-World Satellite & DEM Scenery Pipeline**: 26×26 km 4K Esri World Imagery + Zoom-16 (2.2 m/px) airport island orthophoto + AWS Terrarium 16-bit DEM & 2048² world-space normal map. Includes Python builders to generate **any airport on Earth**.
- **37-Part Articulated Boeing 777-300ER**: True 3-phase landing gear retraction (belly doors open → 6-wheel bogies tilt 13.5° & fold inward + nose gear folds forward → doors close flush), spinning individual wheels, oleo compression, synchronized inboard/outboard flaps + flaperon droop, slats, spoilers, translating GE90 thrust reversers, and wispy realistic touchdown tire smoke.
- **Interactive 3D Cockpit**: 16 clickable 3D switches & levers (MCP A/P, HDG HOLD, ALT HOLD, TO/GA, A/T, SPD ±, Gear Lever, Autobrake, Flaps, Speedbrake, Reverser, Overhead Landing & Strobe Lights) with glowing annunciator LEDs and mechanical switch audio.
- **120 Hz 6-DOF Flight Dynamics (`flight_model.gd`)**: Exact wind-to-body force rotation, unsteady \(C_{m_{\dot{\alpha}}}\) downwash lag damping, Wieselsberger dual ground effect (lift boost + 42% induced drag reduction), live ISA atmosphere (IAS/TAS/Mach), dynamic fuel burn, and sub-frame visual interpolation for silky zero-judder motion.
- **Zero-Loop Widebody Turbofan DSP Audio (`audio.gd`)**: Real-time 24 kHz procedural synthesis modeling GE90 / Trent 900 deep sub-bass rumble (28–88 Hz), broadband jet roar, signature widebody fan buzzsaw resonance (62–184 Hz) with twin-engine detuning, and 3-timescale non-periodic turbulence modulation.

---

## 🚀 Quick Start

1. Install **[Godot Engine 4.3](https://godotengine.org/download/)**.
2. Clone and run:
   ```bash
   git clone https://github.com/phpoh/OpenSky-Flight-Sim.git
   cd OpenSky-Flight-Sim
   godot --path .
   ```
3. Press **`T`** for automated takeoff & 1500 ft level cruise, **`C`** to enter the clickable 3D cockpit, **`G`** for landing gear, **`F`** for flaps, **`Z`** for speedbrakes, and **`X`** for thrust reversers on landing.

---

## 📜 License

All AI-written source code, shaders, and tools are licensed under the **[MIT License](./LICENSE)** — use freely for any purpose! See [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md) for third-party open-source 3D models & texture attributions.
