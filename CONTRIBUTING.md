# Contributing to OpenSky Flight 3D

Welcome! This project is **100% AI-authored and completely open** for everyone to fork, modify, improve, and build upon freely.

## Development Workflow

1. **Install Godot 4.3** (Standard build, Vulkan Forward+).
2. **Clone the repository** and open `project.godot` in Godot 4.3.
3. **Run automated headless physics verification** after any change to `flight_model.gd` or `plane.gd`:
   ```bash
   godot --headless --path . --script res://shot.gd -- --takeoff
   ```
   Expected result: smooth rotation at ~150 kt, positive climb to >90 m AGL within 9 s, `crash=false`.
4. **Capture real-time GPU verification screenshots** after any shader/scenery/aircraft change:
   ```bash
   godot --path . --script res://tools/capture_views.gd -- --tag=dev
   ```
   Inspect all 7 generated angles and verify FPS remains smooth on integrated GPUs.

## Generating Scenery for Another Real Airport

Edit `CENTER_LAT`, `CENTER_LON`, and `RUNWAY_HEADING_DEG` in `tools/fetch_real_scenery.py`, then run:
```bash
python3 tools/fetch_real_scenery.py
python3 tools/upgrade_scenery_hd.py
```

## Pull Requests
Feel free to open Issues or Pull Requests for new aircraft, airports, weather presets, ATC/ILS navigation, or performance improvements!
