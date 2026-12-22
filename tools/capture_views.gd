extends SceneTree
## GPU 实时渲染多角度展示截图工具 + FPS 采样

var main: Node
var frame_n := 0
var tag := "showcase"
var out_dir := ProjectSettings.globalize_path("res://docs/screenshots_dev")
var fps_samples: Array[float] = []

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--tag="):
			tag = a.trim_prefix("--tag=")
		elif a.begins_with("--out="):
			out_dir = a.trim_prefix("--out=")
	DirAccess.make_dir_recursive_absolute(out_dir)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _save_shot(name: String) -> void:
	var img := root.get_viewport().get_texture().get_image()
	var path := "%s/%s_%s.png" % [out_dir, tag, name]
	img.save_png(path)
	print("SAVED ", path, " fps=", Engine.get_frames_per_second())

func _process(delta: float) -> bool:
	frame_n += 1
	if frame_n == 10:
		main.hud.menu.visible = false
		main.hud.help_visible = false
		main.plane.running = true
		main.plane.mouse_freed = true
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		main.plane.set_cam(0)
		main.plane.cam_pos = main.plane.global_position + Vector3(0, 8.5, 62)
	elif frame_n == 32:
		_save_shot("01_runway_hero")
		# 2. 机翼 + 襟翼/襟副翼 + 6 轮主起落架特写
		main.plane.set_cam(2)
		main.plane.cam_pos = main.plane.global_position + Vector3(17.5, 3.0, 11.0)
	elif frame_n == 52:
		_save_shot("02_wing_detail")
		# 3. 飞机前斜 45° 跑道全景特写
		main.plane.set_cam(0)
		main.plane.mouse_yaw = 2.35
		main.plane.mouse_pitch = 0.09
		main.plane.cam_zoom = 0.72
		main.plane.cam_pos = main.plane.global_position + Vector3(32, 9, -30)
	elif frame_n == 72:
		_save_shot("03_plane_front")
		# 4. 真实波音 777 起落架收轮中段特写（腹门大开 + 6轮小车倾斜内收 + 前轮前收）
		main.plane.paused = true
		main.plane.on_ground = false
		main.plane.gear_down = false
		main.plane.gear_anim = 0.52
		main.plane.bogie_tilt_vis = deg_to_rad(11.0)
		main.plane.flaps_idx = 1
		main.plane.flaps_deg = 5.0
		main.plane.thr = 0.88
		main.plane.eng_n1 = 0.88
		main.plane.global_position = Vector3(-180, 165, -750)
		main.plane.global_basis = Basis(Vector3.UP, deg_to_rad(-16)) * Basis(Vector3.RIGHT, deg_to_rad(10))
		main.plane.linear_velocity = -main.plane.global_basis.z * 96.0
		main.plane.airspeed = 96.0
		main.plane.flight_model.ias = 95.0
		main.plane.flight_model.mach = 0.28
		main.plane.set_cam(0)
		main.plane.mouse_yaw = 2.45
		main.plane.mouse_pitch = -0.22
		main.plane.cam_zoom = 0.56
		main.plane.cam_pos = main.plane.global_position + Vector3(24, -10, -24)
	elif frame_n == 94:
		_save_shot("04_gear_retract")
		# 5. 低空起飞爬升俯瞰：赤鱲角机场 + 跨海斜拉大桥 + 货轮 + 3D 积云
		main.plane.gear_anim = 0.0
		main.plane.flaps_idx = 0
		main.plane.flaps_deg = 0.0
		main.plane.global_position = Vector3(-400, 310, -1400)
		main.plane.global_basis = Basis(Vector3.UP, deg_to_rad(-28)) * Basis(Vector3.RIGHT, deg_to_rad(5))
		main.plane.linear_velocity = -main.plane.global_basis.z * 116.0
		main.plane.airspeed = 116.0
		main.plane.flight_model.ias = 114.0
		main.plane.flight_model.mach = 0.34
		main.plane.mouse_yaw = 0.35
		main.plane.mouse_pitch = 0.18
		main.plane.cam_zoom = 1.0
		main.plane.cam_pos = main.plane.global_position + Vector3(-35, 16, 55)
	elif frame_n == 116:
		_save_shot("05_departure_bridge")
		# 6. 高空全景巡航：赤鱲角三跑道岛 + 大屿山 + 货轮尾迹 + Mie 阳光海面
		main.plane.global_position = Vector3(-2800, 1200, 2200)
		main.plane.global_basis = Basis(Vector3.UP, deg_to_rad(-42)) * Basis(Vector3.RIGHT, deg_to_rad(-2)) * Basis(Vector3.FORWARD, deg_to_rad(-12))
		main.plane.linear_velocity = -main.plane.global_basis.z * 148.0
		main.plane.airspeed = 148.0
		main.plane.flight_model.ias = 139.0
		main.plane.flight_model.mach = 0.44
		main.plane.mouse_yaw = 0.16
		main.plane.mouse_pitch = 0.24
		main.plane.cam_zoom = 1.08
		main.plane.cam_pos = main.plane.global_position + Vector3(-50, 24, 55)
	elif frame_n == 138:
		_save_shot("06_aerial_panorama")
		# 7. 可交互 3D 波音 777 驾驶舱视角
		main.plane.reset_flight()
		main.plane.running = true
		main.plane.mouse_freed = true
		main.plane.set_cam(1)
	elif frame_n == 160:
		_save_shot("07_cockpit_interactive")
		# 8. 黄金日落巡航展示（验证 N 键实时日落大气、金色海面反光与暖色云顶）
		main.world.set_time_mode(1)
		main.plane.paused = true
		main.plane.on_ground = false
		main.plane.gear_down = false
		main.plane.gear_anim = 0.0
		main.plane.flaps_idx = 0
		main.plane.flaps_deg = 0.0
		main.plane.thr = 0.82
		main.plane.eng_n1 = 0.82
		main.plane.global_position = Vector3(-1600, 620, 800)
		main.plane.global_basis = Basis(Vector3.UP, deg_to_rad(-38)) * Basis(Vector3.RIGHT, deg_to_rad(2)) * Basis(Vector3.FORWARD, deg_to_rad(-10))
		main.plane.linear_velocity = -main.plane.global_basis.z * 136.0
		main.plane.airspeed = 136.0
		main.plane.flight_model.ias = 132.0
		main.plane.flight_model.mach = 0.40
		main.plane.set_cam(0)
		main.plane.mouse_yaw = 0.48
		main.plane.mouse_pitch = 0.14
		main.plane.cam_zoom = 0.92
		main.plane.cam_pos = main.plane.global_position + Vector3(-42, 16, 48)
	elif frame_n == 184:
		_save_shot("08_golden_sunset")
		var avg := 0.0
		for f in fps_samples:
			avg += f
		if fps_samples.size() > 0:
			avg /= float(fps_samples.size())
		print("AVG_FPS=", snappedf(avg, 0.1))
		quit()
	if frame_n > 20 and delta > 0.0001:
		fps_samples.append(1.0 / delta)
	return false
