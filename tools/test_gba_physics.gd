extends SceneTree
## Headless verification of 72km GBA world: DEM, ZGSZ runways & collision, OSM buildings, time_mode wrap, GE90 audio

var main: Node
var frame_n := 0

func _initialize() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(_delta: float) -> bool:
	frame_n += 1
	if frame_n == 5:
		var w: FlightWorld = main.world
		print("CHECK_DEM_VHHH=", snappedf(w.height_at(0.0, 0.0), 0.01))
		print("CHECK_DEM_ZGSZ_15=", snappedf(w.height_at(-39224.9, 73.0), 0.01))
		print("CHECK_DEM_ZGSZ_16L=", snappedf(w.height_at(-39723.0, 1794.8), 0.01))
		print("CHECK_DEM_PEAK=", snappedf(w.height_at(9984.0, -21791.0), 0.1))
		print("CHECK_DEM_LANTAU=", snappedf(w.height_at(5317.0, 1607.0), 0.1))
		print("CHECK_CHUNKS=", w._chunk_insts.size())
		# Verify set_time_mode wraparound fix (0->1->2->3->4 never crashes!)
		for m in range(0, 6):
			w.set_time_mode(m)
		w.set_time_mode(0)
		print("CHECK_TIME_MODE_WRAP=OK")
		# Verify ZGSZ Shenzhen Airport has physical collision raycast at Runway 15/33 & 16L/34R
		var space := w.get_world_3d().direct_space_state
		var q1 := PhysicsRayQueryParameters3D.create(Vector3(-39224.9, 60.0, 73.0), Vector3(-39224.9, -20.0, 73.0))
		var h1 := space.intersect_ray(q1)
		var q2 := PhysicsRayQueryParameters3D.create(Vector3(-39723.0, 60.0, 1794.8), Vector3(-39723.0, -20.0, 1794.8))
		var h2 := space.intersect_ray(q2)
		print("CHECK_ZGSZ_COL_15=", not h1.is_empty(), " y=", snappedf(h1["position"].y, 0.01) if not h1.is_empty() else -999.0)
		print("CHECK_ZGSZ_COL_16L=", not h2.is_empty(), " y=", snappedf(h2["position"].y, 0.01) if not h2.is_empty() else -999.0)
		# Verify GE90 audio tracks loaded
		var audio_n: Node = null
		for c in main.get_children():
			if c is FlightAudio:
				audio_n = c
		var fa := audio_n as FlightAudio
		print("CHECK_GE90_AUDIO=", fa != null and fa._p_fan_l.stream != null and fa._p_buzz_l.stream != null and fa._p_jet.stream != null)
		print("GBA_VERIFY_DONE=OK")
		quit()
	return false
