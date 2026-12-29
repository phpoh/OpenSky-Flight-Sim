extends SceneTree
## Pure real-time gameplay FPS benchmark (ZERO PNG disk saves!) across 5 Greater Bay Area locations

var main: Node
var frame_n := 0
var stage := 0
var stage_frames := 0
var stage_dt := 0.0
var stages := [
	["VHHH Runway 07R",         func(): main.plane.set_cam(0); main.plane.cam_pos = main.plane.global_position + Vector3(0, 8.5, 62)],
	["HK Victoria Harbour",     func(): _fly(Vector3(5600, 560, -21400), -46.0)],
	["Shenzhen Bay + Futian",   func(): _fly(Vector3(-17500, 620, -6800), 38.0)],
	["Shenzhen Airport ZGSZ",   func(): _fly(Vector3(-35600, 480, 1250), 96.0)],
	["3D Interactive Cockpit",  func(): main.plane.reset_flight(); main.plane.running = true; main.plane.set_cam(1)],
]

func _initialize() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _fly(pos: Vector3, yaw_d: float) -> void:
	main.plane.paused = true
	main.plane.on_ground = false
	main.plane.gear_down = false
	main.plane.gear_anim = 0.0
	main.plane.global_position = pos
	main.plane.global_basis = Basis(Vector3.UP, deg_to_rad(yaw_d))
	main.plane.linear_velocity = -main.plane.global_basis.z * 135.0
	main.plane.set_cam(0)
	main.plane.mouse_yaw = 0.1
	main.plane.mouse_pitch = 0.18
	main.plane.cam_pos = pos + Vector3(0, 18, 58)

func _process(delta: float) -> bool:
	frame_n += 1
	if frame_n == 10:
		main.hud.menu.visible = false
		main.plane.running = true
		main.plane.mouse_freed = true
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		stages[0][1].call()
		return false
	if frame_n > 10:
		stage_frames += 1
		if stage_frames > 15:  # skip 15 warmup frames per teleport
			stage_dt += delta
		if stage_frames >= 75:  # measure 60 steady frames
			var fps := 60.0 / maxf(stage_dt, 0.001)
			print("LIVE_FPS [", stages[stage][0], "] = ", snappedf(fps, 0.1), " fps")
			stage += 1
			stage_frames = 0
			stage_dt = 0.0
			if stage >= stages.size():
				quit()
			else:
				stages[stage][1].call()
	return false
