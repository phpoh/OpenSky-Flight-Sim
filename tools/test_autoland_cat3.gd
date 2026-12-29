extends SceneTree
## CAT IIIB Precision Autoland Stress Suite (5 tough real-world scenarios: VHHH 07R, VHHH 25L, Offset, Abeam Mountain, ZGSZ 15)

var main: Node
var scenarios := [
	{"name": "VHHH_07R_Offset350m",   "pos": Vector3(350.0, 340.0, 6800.0),    "hdg": 0.0,    "spd": 98.0},
	{"name": "VHHH_25L_Reverse300m",  "pos": Vector3(-300.0, 340.0, -6800.0),  "hdg": 180.0,  "spd": 98.0},
	{"name": "VHHH_Abeam_Lantau",     "pos": Vector3(2600.0, 620.0, 2200.0),   "hdg": -65.0,  "spd": 105.0},
	{"name": "ZGSZ_15_ShenzhenApt",   "pos": Vector3(-45800.0, 330.0, 1280.0), "hdg": 100.4,  "spd": 96.0},
]
var sc_idx := 0
var step_n := 0
var touched := false
var td_x := 0.0
var td_u_past_thr := 0.0
var td_fpm := 0.0
var td_hdg_err := 0.0
var max_steps := 30000  # 250s @ 120Hz

func _initialize() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _start_scenario() -> void:
	var s: Dictionary = scenarios[sc_idx]
	var p: FlightPlane = main.plane
	p.reset_flight()
	p.running = true
	p.freeze = false
	p.on_ground = false
	p.was_on_ground = false
	p.gear_down = false
	p.gear_anim = 0.0
	p.flaps_idx = 1
	p.flaps_deg = 5.0
	p.thr = 0.65
	p.eng_n1 = 0.65
	var b := Basis(Vector3.UP, deg_to_rad(-float(s["hdg"])))
	var t := Transform3D(b, s["pos"])
	var v0 := -b.z * float(s["spd"])
	p.global_transform = t
	p.linear_velocity = v0
	p.angular_velocity = Vector3.ZERO
	PhysicsServer3D.body_set_state(p.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, t)
	PhysicsServer3D.body_set_state(p.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, v0)
	PhysicsServer3D.body_set_state(p.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	p.airspeed = float(s["spd"])
	p.toggle_autoland()
	step_n = 0
	touched = false

func _physics_process(_delta: float) -> bool:
	if sc_idx == 0 and step_n == 0 and not main.plane.running:
		_start_scenario()
		return false
	var p: FlightPlane = main.plane
	step_n += 1
	if p.on_ground and not touched:
		touched = true
		var rel := p.global_position - p.ap_rwy_center
		td_x = rel.dot(p.ap_rwy_right)
		td_u_past_thr = p.ap_rwy_half_len - (-rel.dot(p.ap_rwy_fwd))
		td_fpm = p.last_landing_fpm
		var fwd := -p.global_basis.z
		var fn := Vector3(fwd.x, 0.0, fwd.z).normalized()
		td_hdg_err = rad_to_deg(atan2(fn.dot(p.ap_rwy_right), fn.dot(p.ap_rwy_fwd)))

	var done := p.crashed or (touched and not p.autopilot) or step_n >= max_steps
	if done:
		var rel_e := p.global_position - p.ap_rwy_center
		var stop_x := rel_e.dot(p.ap_rwy_right)
		var stop_u := p.ap_rwy_half_len - (-rel_e.dot(p.ap_rwy_fwd))
		var s: Dictionary = scenarios[sc_idx]
		print("AUTOLAND [%-22s] rwy=%-8s crash=%-5s td=%-5s td_x=%+6.2fm td_past=%5.0fm fpm=%4.0f hdg=%+5.1f° stop_x=%+6.2fm stop_past=%5.0fm t=%.1fs" % [
			s["name"], p.ap_rwy_id, str(p.crashed), str(touched),
			td_x, td_u_past_thr, td_fpm, td_hdg_err, stop_x, stop_u, float(step_n) / 120.0
		])
		sc_idx += 1
		if sc_idx >= scenarios.size():
			quit()
			return true
		_start_scenario()
	return false
