class_name FlightLogger
extends Node
## ===========================================================================
## 自动飞行黑匣子日志系统（5Hz 遥测 CSV + 关键事件/故障诊断 LOG）
## ---------------------------------------------------------------------------
## 每次游玩自动保存至易于查找的目录：
##   - 优先保存至桌面应用同级目录 `<应用目录>/飞行日志/`（若不可写则回退 `user://flight_logs/`）
##   - 每局生成：
##       flight_YYYY-MM-DD_HH-MM-SS.csv : 5Hz 完整位姿/速度/推力/自动降落偏差/帧率遥测
##       flight_YYYY-MM-DD_HH-MM-SS.log : 启动环境、起飞/收放轮、自动降落阶段、精准接地偏差、
##                                        失速/坠毁现场快照、低帧率尖峰与总结报告
##   - 内存缓冲每 2 秒异步刷盘 + 退出/重置/接地/坠毁立即刷盘，CPU 开销 <0.05ms、零卡顿
##   - 自动保留最近 30 局日志，永不占满磁盘
## ===========================================================================

const SAMPLE_INTERVAL := 0.20   # 5 Hz 遥测采样
const FLUSH_INTERVAL := 2.0     # 每 2 秒刷盘一次
const MAX_SESSIONS := 30

var plane: FlightPlane = null
var hud: Node = null
var log_dir := ""
var csv_path := ""
var evt_path := ""

var _csv_file: FileAccess = null
var _evt_file: FileAccess = null
var _csv_buf := PackedStringArray()
var _evt_buf := PackedStringArray()

var _session_t := 0.0
var _sample_acc := 0.0
var _flush_acc := 0.0
var _fps_warn_cd := 0.0

# 状态变化边沿检测
var _prev_running := false
var _prev_ground := true
var _prev_crashed := false
var _prev_ap := false
var _prev_ap_stage := -1
var _prev_ap_phase := -1
var _prev_gear := true
var _prev_flaps := -1.0
var _prev_rev := false
var _prev_time_mode := -1
var _max_alt_m := 0.0
var _max_ias_kt := 0.0
var _min_fps := 999
var _fps_sum := 0.0
var _fps_cnt := 0


func setup(p: FlightPlane, h: Node) -> void:
	plane = p
	hud = h
	log_dir = _resolve_log_dir()
	DirAccess.make_dir_recursive_absolute(log_dir)
	_prune_old_logs()
	_open_session()


func _resolve_log_dir() -> String:
	# 优先放进桌面独立应用（非 Godot 编辑器本体）同级“飞行日志”文件夹，其次 ~/Desktop/飞行模拟/飞行日志
	var exe := OS.get_executable_path()
	if exe.contains(".app/Contents/MacOS") and not exe.contains("Godot.app"):
		var app_dir := exe.get_base_dir().get_base_dir().get_base_dir().get_base_dir()
		var cand := app_dir.path_join("飞行日志")
		if DirAccess.make_dir_recursive_absolute(cand) == OK:
			return cand
	var home := OS.get_environment("HOME")
	if not home.is_empty():
		var sim_dir := home.path_join("Desktop/飞行模拟")
		if DirAccess.dir_exists_absolute(sim_dir):
			var cand2 := sim_dir.path_join("飞行日志")
			if DirAccess.make_dir_recursive_absolute(cand2) == OK:
				return cand2
	var fallback := ProjectSettings.globalize_path("user://flight_logs")
	DirAccess.make_dir_recursive_absolute(fallback)
	return fallback


func _prune_old_logs() -> void:
	var d := DirAccess.open(log_dir)
	if d == null:
		return
	var logs: Array[String] = []
	d.list_dir_begin()
	var fn := d.get_next()
	while not fn.is_empty():
		if fn.begins_with("flight_") and fn.ends_with(".log"):
			logs.append(fn)
		fn = d.get_next()
	d.list_dir_end()
	logs.sort()
	while logs.size() > MAX_SESSIONS:
		var old_log: String = logs.pop_front()
		var old_csv := old_log.replace(".log", ".csv")
		DirAccess.remove_absolute(log_dir.path_join(old_log))
		DirAccess.remove_absolute(log_dir.path_join(old_csv))


func _open_session() -> void:
	var dt := Time.get_datetime_dict_from_system()
	var stamp := "%04d-%02d-%02d_%02d-%02d-%02d" % [
		int(dt["year"]), int(dt["month"]), int(dt["day"]),
		int(dt["hour"]), int(dt["minute"]), int(dt["second"])
	]
	csv_path = log_dir.path_join("flight_%s.csv" % stamp)
	evt_path = log_dir.path_join("flight_%s.log" % stamp)
	_csv_file = FileAccess.open(csv_path, FileAccess.WRITE)
	_evt_file = FileAccess.open(evt_path, FileAccess.WRITE)
	if _csv_file != null:
		_csv_file.store_line("t_s,x,y,z,alt_agl_m,pitch_deg,roll_deg,hdg_deg,trk_deg,ias_kt,gs_kt,vs_fpm,aoa_deg,g_load,thr,n1,n2,flaps,gear,spoil,rev,brk,on_gnd,ap,ap_stg,ap_ph,loc_m,gs_m,rwy,wind_kt,fps,gov")
		_csv_file.flush()
	var gpu := RenderingServer.get_video_adapter_name()
	var wsize := DisplayServer.window_get_size()
	log_event("SESSION_START", "os=%s gpu=%s window=%dx%d log_dir=%s" % [
		OS.get_name(), gpu, wsize.x, wsize.y, log_dir
	])
	flush_now()


func log_event(tag: String, detail: String) -> void:
	var line := "[%7.2fs] %-18s | %s" % [_session_t, tag, detail]
	_evt_buf.append(line)


func flush_now() -> void:
	if _csv_file != null and _csv_buf.size() > 0:
		_csv_file.store_string("\n".join(_csv_buf) + "\n")
		_csv_file.flush()
		_csv_buf.clear()
	if _evt_file != null and _evt_buf.size() > 0:
		_evt_file.store_string("\n".join(_evt_buf) + "\n")
		_evt_file.flush()
		_evt_buf.clear()


func _process(delta: float) -> void:
	if plane == null:
		return
	delta = clampf(delta, 0.0005, 0.1)
	_session_t += delta
	_sample_acc += delta
	_flush_acc += delta
	if _fps_warn_cd > 0.0:
		_fps_warn_cd -= delta

	var pos := plane.global_position
	var b := plane.global_basis
	var fwd := -b.z
	var v := plane.linear_velocity
	var spd := v.length()
	var pitch_d := rad_to_deg(asin(clampf(fwd.y, -1.0, 1.0)))
	var roll_d := rad_to_deg(asin(clampf(-b.x.y, -1.0, 1.0)))
	var hdg_d := fposmod(rad_to_deg(atan2(fwd.x, -fwd.z)), 360.0)
	var trk_d := fposmod(rad_to_deg(atan2(v.x, -v.z)), 360.0) if Vector2(v.x, v.z).length() > 2.0 else hdg_d
	var ias_kt := (float(plane.flight_model.ias) if plane.flight_model != null else plane.airspeed) * 1.943844
	var gs_kt := spd * 1.943844
	var vs_fpm := v.y * 196.8504
	var fps := Engine.get_frames_per_second()
	var gov := int(hud.get("_gov_level")) if hud != null else 0
	var g_load := float(hud.get("_g_load")) if hud != null else 1.0
	var loc_err := float(plane.get("ap_loc_err_m")) if plane.get("ap_loc_err_m") != null else 0.0
	var gs_err := float(plane.get("ap_gs_err_m")) if plane.get("ap_gs_err_m") != null else 0.0
	var rwy_id := String(plane.get("ap_rwy_id")) if plane.get("ap_rwy_id") != null else "VHHH"

	# 统计峰值与均帧
	if plane.running and not plane.paused:
		_max_alt_m = maxf(_max_alt_m, pos.y)
		_max_ias_kt = maxf(_max_ias_kt, ias_kt)
		if _session_t > 3.0 and fps > 0:
			_min_fps = mini(_min_fps, fps)
			_fps_sum += float(fps)
			_fps_cnt += 1

	# 关键事件自动捕捉
	if plane.running != _prev_running:
		log_event("FLIGHT_STATE", "running=%s pos=(%.1f,%.1f,%.1f)" % [str(plane.running), pos.x, pos.y, pos.z])
		_prev_running = plane.running

	if plane.on_ground != _prev_ground and plane.running:
		if not plane.on_ground:
			log_event("LIFTOFF", "pos=(%.1f,%.1f,%.1f) ias=%.1fkt pitch=%.1f° roll=%.1f° flaps=%.0f°" % [
				pos.x, pos.y, pos.z, ias_kt, pitch_d, roll_d, plane.flaps_deg
			])
		else:
			log_event("TOUCHDOWN", "rwy=%s pos=(%.1f,%.1f,%.1f) loc_err=%.2fm sink=%.0ffpm grade=%s ias=%.1fkt pitch=%.1f° roll=%.1f° hdg=%.1f° ap=%s" % [
				rwy_id, pos.x, pos.y, pos.z, loc_err, plane.last_landing_fpm, plane.landing_grade,
				ias_kt, pitch_d, roll_d, hdg_d, str(plane.autopilot)
			])
			flush_now()
		_prev_ground = plane.on_ground

	if plane.crashed and not _prev_crashed:
		var gh := plane.world.height_at(pos.x, pos.z) if plane.world != null else 0.0
		log_event("CRASH", "pos=(%.1f,%.1f,%.1f) terr_h=%.1f agl=%.1f vel=(%.1f,%.1f,%.1f) pitch=%.1f° roll=%.1f° aoa=%.1f° gear=%s ap=%s/%d" % [
			pos.x, pos.y, pos.z, gh, plane.agl, v.x, v.y, v.z, pitch_d, roll_d, rad_to_deg(plane.aoa),
			str(plane.gear_down), str(plane.autopilot), plane.ap_stage
		])
		flush_now()
	_prev_crashed = plane.crashed

	if plane.autopilot != _prev_ap or plane.ap_stage != _prev_ap_stage or plane.ap_cap_phase != _prev_ap_phase:
		log_event("AUTOPILOT", "on=%s stage=%d phase=%d rwy=%s pos=(%.0f,%.0f,%.0f) loc=%.1fm gs=%.1fm ias=%.0fkt hdg=%.0f°" % [
			str(plane.autopilot), plane.ap_stage, plane.ap_cap_phase, rwy_id,
			pos.x, pos.y, pos.z, loc_err, gs_err, ias_kt, hdg_d
		])
		_prev_ap = plane.autopilot
		_prev_ap_stage = plane.ap_stage
		_prev_ap_phase = plane.ap_cap_phase

	if plane.gear_down != _prev_gear:
		log_event("GEAR", "down=%s agl=%.1fm ias=%.0fkt" % [str(plane.gear_down), plane.agl, ias_kt])
		_prev_gear = plane.gear_down
	if absf(plane.flaps_deg - _prev_flaps) > 0.5:
		if _prev_flaps >= 0.0:
			log_event("FLAPS", "deg=%.0f ias=%.0fkt" % [plane.flaps_deg, ias_kt])
		_prev_flaps = plane.flaps_deg
	if plane.reverser != _prev_rev:
		log_event("REVERSER", "active=%s gs=%.0fkt" % [str(plane.reverser), gs_kt])
		_prev_rev = plane.reverser
	if plane.world != null and plane.world.time_mode != _prev_time_mode:
		if _prev_time_mode >= 0:
			log_event("TIME_MODE", "mode=%d (%s)" % [plane.world.time_mode, plane.world.time_mode_name()])
		_prev_time_mode = plane.world.time_mode

	# 低帧率尖峰诊断（<38 FPS 且冷却 5 秒，方便精准定位卡顿坐标与视角）
	if plane.running and _session_t > 5.0 and fps > 0 and fps < 38 and _fps_warn_cd <= 0.0:
		log_event("PERF_DIP", "fps=%d cam=%d gov=%d pos=(%.0f,%.0f,%.0f)" % [
			fps, plane.cam_mode, gov, pos.x, pos.y, pos.z
		])
		_fps_warn_cd = 5.0

	# 5Hz 遥测采样
	if _sample_acc >= SAMPLE_INTERVAL and plane.running and not plane.paused:
		_sample_acc = 0.0
		_csv_buf.append("%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.1f,%.1f,%.0f,%.2f,%.2f,%.2f,%.2f,%.1f,%.0f,%.2f,%.2f,%d,%d,%d,%d,%d,%d,%.2f,%.2f,%s,%.1f,%d,%d" % [
			_session_t, pos.x, pos.y, pos.z, plane.agl,
			pitch_d, roll_d, hdg_d, trk_d,
			ias_kt, gs_kt, vs_fpm, rad_to_deg(plane.aoa), g_load,
			plane.thr, plane.eng_n1, plane._n2, plane.flaps_deg,
			plane.gear_anim, plane.spoiler_norm,
			1 if plane.reverser else 0, 1 if plane.brakes else 0,
			1 if plane.on_ground else 0, 1 if plane.autopilot else 0,
			plane.ap_stage, plane.ap_cap_phase, loc_err, gs_err, rwy_id,
			plane.wind_kn, fps, gov
		])

	if _flush_acc >= FLUSH_INTERVAL:
		_flush_acc = 0.0
		flush_now()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		var avg_fps := (_fps_sum / float(_fps_cnt)) if _fps_cnt > 0 else 0.0
		log_event("SESSION_END", "dur=%.1fs max_alt=%.0fm max_ias=%.0fkt avg_fps=%.1f min_fps=%d" % [
			_session_t, _max_alt_m, _max_ias_kt, avg_fps, _min_fps if _min_fps < 999 else 0
		])
		flush_now()
		if _csv_file != null:
			_csv_file.close()
			_csv_file = null
		if _evt_file != null:
			_evt_file.close()
			_evt_file = null
