extends SceneTree
## 72km 粤港澳大湾区（香港 VHHH / 青马大桥 / 维多利亚港 / 深圳湾 / 深圳宝安机场 ZGSZ）实机 GPU 截图 + 帧率校验

var main: Node
var frame_n := 0
var tag := "gba"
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

func _place_cruise(pos: Vector3, yaw_deg: float, pitch_deg: float, roll_deg: float, cam_yaw: float, cam_pitch: float, zoom := 1.0, gear_a := 0.0, flaps_i := 0) -> void:
	main.plane.paused = true
	main.plane.on_ground = false
	main.plane.gear_down = gear_a > 0.5
	main.plane.gear_anim = gear_a
	main.plane.flaps_idx = flaps_i
	main.plane.flaps_deg = [0.0, 5.0, 15.0, 30.0][clampi(flaps_i, 0, 3)]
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
	main.plane.mouse_pitch = cam_pitch
	main.plane.cam_zoom = zoom
	main.plane.cam_pos = pos + Vector3(0, 18, 60)

func _process(delta: float) -> bool:
	frame_n += 1
	if frame_n == 12:
		main.hud.menu.visible = false
		main.hud.help_visible = false
		main.plane.running = true
		main.plane.mouse_freed = true
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		main.plane.set_cam(0)
		main.plane.cam_pos = main.plane.global_position + Vector3(0, 8.5, 62)
	elif frame_n == 36:
		_save_shot("01_vhhh_runway")
		# 2. 机翼 + 机身 PBR 细节特写（检查消除阴影斜纹 + 新粗糙度/法线质感）
		main.plane.set_cam(2)
		main.plane.cam_pos = main.plane.global_position + Vector3(17.5, 3.0, 11.0)
	elif frame_n == 58:
		_save_shot("02_wing_pbr_detail")
		# 3. 赤鱲角机场高空全景：真实 Y 形 T1 + 中场廊 + 东涌高楼 + 无山体黑点 + 远处青马/维港天际线
		_place_cruise(Vector3(-2400, 1050, 1800), -32.0, -2.0, -10.0, 0.12, 0.22, 1.05)
	elif frame_n == 84:
		_save_shot("03_vhhh_aerial")
		# 4. 青马大桥 + 昂船洲大桥 + 葵涌货柜码头低空飞越
		_place_cruise(Vector3(-1200, 420, -14200), -10.0, -1.0, -8.0, 0.14, 0.18, 0.95)
	elif frame_n == 110:
		_save_shot("04_tsingma_bridge")
		# 5. 香港维多利亚港世界级天际线（中环 2IFC / 中银大厦 / 中环广场 / 会展中心 / 太平山 / 西九龙 ICC / 密集 OSM 楼宇）
		_place_cruise(Vector3(5600, 560, -21400), -46.0, -2.0, -12.0, 0.12, 0.18, 1.0)
	elif frame_n == 138:
		_save_shot("05_hk_victoria_harbour_day")
		# 6. 黄金日落/暮色维多利亚港（同时测试 set_time_mode 0->1->2->3 循环不越界崩溃！）
		main.world.set_time_mode(3)  # 验证 mode=3 安全回绕到 0 不崩！
		main.world.set_time_mode(2)  # 切换到暮色微光展示香港万家灯火！
		_place_cruise(Vector3(6000, 520, -21800), -42.0, -1.0, -8.0, 0.15, 0.16, 1.0)
	elif frame_n == 166:
		_save_shot("06_hk_victoria_harbour_dusk")
		# 7. 深圳湾大桥 + 后海春笋 (392m) + 福田平安金融中心 (599m) 深圳实景天际线
		main.world.set_time_mode(0)
		_place_cruise(Vector3(-17500, 620, -6800), 38.0, -2.0, 10.0, -0.18, 0.18, 1.0)
	elif frame_n == 194:
		_save_shot("07_shenzhen_skyline")
		# 8. 深圳宝安国际机场 ZGSZ 进近（三条跑道 + “大飞鱼”T3 航站楼 + X 卫星厅 + 空管塔台）
		_place_cruise(Vector3(-35600, 480, 1250), 96.0, -3.5, 0.0, 0.05, 0.18, 0.96, 1.0, 2)
	elif frame_n == 222:
		_save_shot("08_szx_airport_approach")
		# 9. 黄金日落巡航俯瞰维港/大屿山
		main.world.set_time_mode(1)
		_place_cruise(Vector3(4600, 680, -20600), -48.0, 0.0, -10.0, 0.25, 0.15, 0.95)
	elif frame_n == 250:
		_save_shot("09_hk_golden_sunset")
		# 10. 3D 交互驾驶舱 + 粤港澳实时 ND 导航雷达
		main.world.set_time_mode(0)
		main.plane.reset_flight()
		main.plane.running = true
		main.plane.mouse_freed = true
		main.plane.set_cam(1)
	elif frame_n == 276:
		_save_shot("10_cockpit_nd_gba")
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
