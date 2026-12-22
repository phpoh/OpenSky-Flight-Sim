extends SceneTree
## 物理验证：godot --headless --path . --script res://shot.gd -- --takeoff

var time := 0.0
var main
var started := false
var boosted := false
var out_path := "/tmp/godot_shot.png"

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_path = arg.trim_prefix("--out=")
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(delta: float) -> bool:
	time += delta
	if not started and time >= 0.4:
		started = true
		main.hud.menu.visible = false
		main.plane.running = true
		main.plane.mouse_freed = true
		print("SETTLE_BEGIN y=", snappedf(main.plane.global_position.y, 0.01))
	if started and not boosted and time >= 2.2:
		boosted = true
		var plane = main.plane
		plane.thr = 1.0
		plane.eng_n1 = 1.0
		plane.flaps_idx = 2
		plane.flaps_deg = 15.0
		plane.elev_cmd = 1.0
		PhysicsServer3D.body_set_state(plane.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0, 0, -78))
		print("ROTATE_BEGIN y=", snappedf(plane.global_position.y, 0.01), " contacts=", plane.contacts, " ground=", plane.on_ground)
	if boosted and int(time * 2) != int((time - delta) * 2):
		var plane: FlightPlane = main.plane
		var e: Vector3 = plane.global_basis.get_euler()
		print("T=", snappedf(time, 0.1), " SPD=", roundi(plane.linear_velocity.length() * 3.6), " ALT=", snappedf(plane.agl, 0.1), " Y=", snappedf(plane.global_position.y, 0.1), " PITCH=", snappedf(rad_to_deg(e.x), 0.1), " ROLL=", snappedf(rad_to_deg(e.z), 0.1), " AOA=", snappedf(rad_to_deg(plane.aoa), 0.1), " GND=", plane.on_ground, " CT=", plane.contacts, " CRASH=", plane.crashed)
	if time >= 9.0 or main == null or main.plane == null:
		if main != null and main.plane != null:
			var plane: FlightPlane = main.plane
			print("RESULT alt=", snappedf(plane.agl, 0.1), " spd=", roundi(plane.linear_velocity.length() * 3.6), " pitch=", snappedf(rad_to_deg(plane.global_basis.get_euler().x), 0.1), " crash=", plane.crashed, " ground=", plane.on_ground)
		else:
			print("RESULT plane missing")
		quit()
	return false
