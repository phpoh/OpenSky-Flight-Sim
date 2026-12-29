extends SceneTree
## Capture all 10 ultra-crisp 1600x900 GitHub Showcase screenshots (docs/screenshots/*.jpg)
## featuring the new GTA-style bottom-right HK/SZ minimap, 3D multi-livery airport fleet,
## all 3 VHHH runways, Victoria Harbour, Tsing Ma Bridge, Shenzhen skyline, ZGSZ & 3D Cockpit!

var main: Node
var frame_n := 0
var out_dir := ProjectSettings.globalize_path("res://docs/screenshots")

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _save_jpg(filename: String) -> void:
	var img := root.get_viewport().get_texture().get_image()
	var path := "%s/%s" % [out_dir, filename]
	img.save_jpg(path, 0.92)
	print("GALLERY_SAVED ", filename, " fps=", Engine.get_frames_per_second())

func _place_cruise(pos: Vector3, yaw_deg: float, pitch_deg: float, roll_deg: float, cam_yaw: float, cam_pitch: float, zoom := 1.0, gear_a := 0.0, flaps_i := 0, map_zoom := 0) -> void:
	main.plane.paused = true
	main.plane.on_ground = false
	main.plane.gear_down = gear_a > 0.5
	main.plane.gear_anim = gear_a
	main.plane.flaps_idx = flaps_i
	main.plane.flaps_deg = [0.0, 5.0, 15.0, 25.0, 30.0][clampi(flaps_i, 0, 4)]
	main.plane.thr = 0.84
	main.plane.eng_n1 = 0.84
	main.plane.global_position = pos
	main.plane.global_basis = Basis(Vector3.UP, deg_to_rad(yaw_deg)) * Basis(Vector3.RIGHT, deg_to_rad(pitch_deg)) * Basis(Vector3.FORWARD, deg_to_rad(roll_deg))
	main.plane.linear_velocity = -main.plane.global_basis.z * 135.0
	main.plane.airspeed = 135.0
	main.plane.flight_model.ias = 130.0
	main.plane.flight_model.mach = 0.40
	main.plane.set_cam(0)
	main.plane.mouse_yaw = cam_yaw
	main.plane.mouse_yaw_tgt = cam_yaw
	main.plane.mouse_pitch = cam_pitch
	main.plane.mouse_pitch_tgt = cam_pitch
	main.plane.cam_zoom = zoom
	main.plane.cam_zoom_tgt = zoom
	main.plane._cam_yaw_init = false
	if main.hud.minimap != null:
		main.hud.minimap.zoom_mode = map_zoom
		main.hud.minimap._hdg_init = false

func _process(_delta: float) -> bool:
	frame_n += 1
	if frame_n == 12:
		main.hud.menu.visible = false
		main.hud.help_visible = false
		main.plane.running = true
		main.plane.mouse_freed = true
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		main.plane.set_cam(0)
		main.plane.mouse_yaw = 0.0
		main.plane.mouse_yaw_tgt = 0.0
		main.plane.mouse_pitch = 0.04
		main.plane.mouse_pitch_tgt = 0.04
		if main.hud.minimap != null:
			main.hud.minimap.zoom_mode = 1  # 10km crisp airport view on runway
	elif frame_n == 38:
		_save_jpg("01_runway_hero.jpg")
		# 02: Wing + Flaps + 6-wheel bogie PBR detail
		main.plane.set_cam(2)
		main.plane.mouse_yaw = 0.0
		main.plane.mouse_yaw_tgt = 0.0
		main.plane.mouse_pitch = 0.0
		main.plane.mouse_pitch_tgt = 0.0
	elif frame_n == 62:
		_save_jpg("02_wing_detail.jpg")
		# 03: Hero front-3/4 portrait on VHHH 07R
		main.plane.set_cam(0)
		main.plane.mouse_yaw = 2.42
		main.plane.mouse_yaw_tgt = 2.42
		main.plane.mouse_pitch = 0.06
		main.plane.mouse_pitch_tgt = 0.06
		main.plane.cam_zoom = 0.88
		main.plane.cam_zoom_tgt = 0.88
	elif frame_n == 88:
		_save_jpg("03_plane_front.jpg")
		# 04 (README Hero Banner!): Soaring over Hong Kong Victoria Harbour (ICC + 2IFC + BOC + 25k OSM skyline + HK GTA minimap!)
		_place_cruise(Vector3(5600, 540, -21400), -46.0, -1.5, -12.0, 0.14, 0.16, 0.98, 0.0, 0, 2)
	elif frame_n == 118:
		_save_jpg("04_gear_retract.jpg")
		# 05: Tsing Ma Bridge + Stonecutters Bridge + Kwai Chung Port
		_place_cruise(Vector3(-1200, 420, -14200), -10.0, -1.0, -8.0, 0.14, 0.18, 0.95, 0.0, 0, 2)
	elif frame_n == 146:
		_save_jpg("05_departure_bridge.jpg")
		# 06: Hong Kong VHHH 3-Runway + Vaulted T1 + 61 3D Airliners Aerial Panorama
		_place_cruise(Vector3(-2400, 1020, 1800), -32.0, -2.0, -10.0, 0.12, 0.22, 1.02, 0.0, 0, 1)
	elif frame_n == 176:
		_save_jpg("06_aerial_panorama.jpg")
		# 07: Interactive 3D Boeing 777 Cockpit + GBA ND Radar + GTA Minimap + 3D fleet outside windshield
		main.plane.reset_flight()
		main.plane.running = true
		main.plane.mouse_freed = true
		main.plane.set_cam(1)
		if main.hud.minimap != null:
			main.hud.minimap.zoom_mode = 1
	elif frame_n == 206:
		_save_jpg("07_cockpit_interactive.jpg")
		# 08: Golden Hour Sunset over Hong Kong Victoria Harbour
		main.world.set_time_mode(1)
		_place_cruise(Vector3(4600, 640, -20600), -48.0, 0.0, -10.0, 0.22, 0.14, 0.95, 0.0, 0, 2)
	elif frame_n == 236:
		_save_jpg("08_golden_sunset.jpg")
		# 09: Shenzhen Bay Bridge + Chun Sun (392m) + Futian Ping An (599m) + Amber "深圳" GTA Minimap!
		main.world.set_time_mode(0)
		_place_cruise(Vector3(-19600, 580, -7600), 34.0, -1.5, 9.0, -0.16, 0.16, 0.98, 0.0, 0, 2)
	elif frame_n == 266:
		_save_jpg("09_shenzhen_skyline.jpg")
		# 10: Shenzhen Bao'an Airport ZGSZ Final Approach (3 runways + Manta Ray T3 + X-Satellite + "深圳 · 宝安国际机场 ZGSZ" Minimap!)
		_place_cruise(Vector3(-35600, 460, 1250), 96.0, -3.5, 0.0, 0.06, 0.18, 0.96, 1.0, 2, 1)
	elif frame_n == 296:
		_save_jpg("10_szx_airport_approach.jpg")
		quit()
	return false
