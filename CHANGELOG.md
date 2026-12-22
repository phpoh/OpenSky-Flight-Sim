# Changelog

## v1.0.0 — Flagship Open-Source Release (2026-12-22)

### Scenery & Atmosphere
- Real-world **Hong Kong International Airport (VHHH)** & Lantau Island 26×26 km scenery built from **4K Esri satellite orthophoto + Zoom-16 (2.2 m/px) airport island layer + 16-bit AWS Terrarium DEM + 2048² world-space DEM normal map**.
- Custom GPU PBR shaders: `terrain.gdshader` (3-scale ground detail + Mie solar forward-scattering haze), `water.gdshader` (5-octave ocean swells + coastal turquoise shelf + surf foam + solar glitter), `runway.gdshader` (weathered asphalt + rubber touchdown deposits), `verge.gdshader` (feathered airport grass), `cloud.gdshader` (38 clusters of sunlit 3D cumulus clouds).
- Added Hong Kong cable-stayed twin-pylon bridge, Pearl River Estuary container ships with ocean wakes, Terminal 1 with parked widebody fleet, ICAO Cat III runway centerline lights, live dynamic PAPI glideslope lights, and wind-reactive windsock.

### Aircraft & Interactive 3D Cockpit
- Replaced procedural meshes with **37-part articulated Boeing 777-300ER** with PBR panel-line normal map and Cathay Pacific livery.
- True 3-phase Boeing 777 landing gear retraction sequence: belly/nose doors open → 6-wheel bogies tilt 13.5° & fold inward + nose gear folds forward with ground steering & oleo compression → doors close flush; 7 individual spinning wheels.
- Synchronized inboard/outboard flaps + flaperon droop, leading-edge slats, speedbrakes, translating GE90 thrust reverser sleeves, and soft wispy touchdown tire smoke (zero fake takeoff smoke).
- Compact ergonomic cockpit sidestick + **16 clickable 3D cockpit switches & levers** (MCP AP/HDG/ALT/TOGA/AT/SPD±, Gear, Brakes, Flaps, Speedbrake, Reverser, Overhead Landing & Strobe Lights) with glowing LEDs and mechanical click audio.

### Flight Physics, Audio & Performance
- **120 Hz 6-DOF Flight Dynamics** (`flight_model.gd`) with exact wind-to-body force rotation, unsteady \(C_{m_{\dot{\alpha}}}\) damping, Wieselsberger dual ground effect, live ISA atmosphere, dynamic fuel burn, and sub-frame `VisualRoot` interpolation eliminating all flight judder.
- Rewritten **24 kHz real-time widebody turbofan DSP engine** (`audio.gd`) modeling GE90/Trent 900 deep sub-bass thunder, broadband roar, and low-frequency fan buzzsaw with zero looping artifacts.
- Optimized for integrated GPUs (~45–60 FPS on Intel Iris Plus 1536 MB).
