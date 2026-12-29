class_name FlightAudio
extends Node
## ===========================================================================
## 波音 777-300ER · GE90-115B 真实录音多轨混合 + 22 叶片超音速锯齿物理引擎
## ---------------------------------------------------------------------------
## 彻底告别“电子合成器/白噪声感”和“机械循环重复感”：
##   1. 真实宽体涡扇四轨无循环实录底噪（经 4x 重叠随机 Hann 颗粒重构至 16~18s，
##      左/右发独立 7~9s 相位错开 + 0.7% 自然转速失谐，数学上永不产生重复节拍）：
##        - ge90_idle_core.wav : 慢车低沉空腔进气呼吸与厚重怠速底音
##        - ge90_fan_spool.wav : 真实宽体压气机/大风扇金属加速扫频（随 N2/N1 丝滑爬升）
##        - ge90_buzz_roar.wav : 真实波音 777 大推力咆哮与共振喉音（>60% N1 爆发涌现）
##        - ge90_jet_blast.wav : 真实宽体高涵道比立体声尾喷轰鸣与反推狂风
##   2. 真实 GE90-115B 双转子非线性加速动力学：
##        - 高压核心 N2 领先低速大风扇 N1 约 1.1s 率先起转，模拟真实先起核心涡轮声、
##          再推起 3.25m 巨型碳纤维风扇沉重惯性的 4.5s 经典 S 型加速曲线。
##   3. 22 叶片超音速叶尖激波物理层（MPT Buzzsaw，2355 RPM @ 100% N1，BPF=863.5 Hz）：
##        - 当 N1 跨过 ~65% 音速阈值时，实时生成 22 枚略微不对称叶片的激波脉冲列，
##          与真实录音无缝融合，还原波音 777-300ER 起飞加速瞬间标志性的“嗡——轰隆锯齿咆哮”。
##   4. 视角自适应声学总线（AudioEffectLowPassFilter）：
##        - 驾驶舱温暖隔音 + 777 真实舱内空调底噪；翼下近距震撼锯齿咆哮；追尾深沉喷流雷鸣。
## ===========================================================================

signal stall_warning_active(active: bool)

const SR := 24000.0
const MAX_FILL := 2048
const BUS_ENGINE := "GE90Engine"

const IDLE_WAV := "res://assets/audio/ge90_idle_core.wav"
const FAN_WAV := "res://assets/audio/ge90_fan_spool.wav"
const BUZZ_WAV := "res://assets/audio/ge90_buzz_roar.wav"
const JET_WAV := "res://assets/audio/ge90_jet_blast.wav"
const CABIN_WAV := "res://assets/audio/boeing777_cabin.wav"
const WIND_WAV := "res://assets/audio/wind_airframe.wav"
const STALL_WAV := "res://assets/audio/stall_warning.wav"
const TOUCHDOWN_WAV := "res://assets/audio/touchdown.wav"
const FLAPS_WAV := "res://assets/audio/flaps_motor.wav"
const STALL_INTERVAL := 2.6

var plane: FlightPlane = null
var muted := false
var enable_ambient := true

# 真实录音多轨播放器（全部运行在 Godot C++ 原生混音器上，极低 CPU 开销）
var _p_idle_l: AudioStreamPlayer
var _p_idle_r: AudioStreamPlayer
var _p_fan_l: AudioStreamPlayer
var _p_fan_r: AudioStreamPlayer
var _p_buzz_l: AudioStreamPlayer
var _p_buzz_r: AudioStreamPlayer
var _p_jet: AudioStreamPlayer
var _p_cabin: AudioStreamPlayer
var _p_wind: AudioStreamPlayer
var _eng_lpf: AudioEffectLowPassFilter

# 物理微细节层（22 叶片超音速叶尖激波 + 尾喷爆裂声 + 跑道道面滚动接缝 + 接地冲击 + 失速抖杆）
var _dsp_player: AudioStreamPlayer
var _gen: AudioStreamGenerator
var _pb: AudioStreamGeneratorPlayback
var _stall_player: AudioStreamPlayer
var _td_player: AudioStreamPlayer
var _flap_player: AudioStreamPlayer
var _rng := RandomNumberGenerator.new()

# 双转子真实非线性加速状态（0.0=慢车 21% N1 / 60% N2, 1.0=TOGA 102% N1 / 100% N2）
var _n1_l := 0.0
var _n1_r := 0.0
var _n2 := 0.0
var _rev := 0.0
var _master := 0.0
var _cab_mix := 0.35
var _cutoff_hz := 4800.0
var _time := 0.0
var _prev_ground := true
var _prev_vy := 0.0
var _prev_flaps := 15.0
var _thud_amp := 0.0
var _thud_ph := 0.0
var _stall_t := 0.0
var _stall_was := false
var _shaker_ph := 0.0
var _joint_dist := 0.0
var _joint_amp := 0.0
var _joint_ph := 0.0

# 22 叶片 GE90-115B 独立不对称叶尖激波表（模拟真实微小加工公差产生多纯音 MPT 锯齿声）
var _blade_amp_l := PackedFloat32Array()
var _blade_amp_r := PackedFloat32Array()
var _shaft_ph_l := 0.0
var _shaft_ph_r := 0.31
var _prev_bi_l := -1
var _prev_bi_r := -1
var _bp_l0 := 0.0; var _bp_b0 := 0.0
var _bp_l1 := 0.0; var _bp_b1 := 0.0
var _crk_l := 0.0; var _crk_b := 0.0
var _roll1 := 0.0; var _roll2 := 0.0
var _rev_l := 0.0; var _rev_b := 0.0
var _turb_slow := 0.0


func _ensure_engine_bus() -> void:
	var idx := AudioServer.get_bus_index(BUS_ENGINE)
	if idx == -1:
		idx = AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, BUS_ENGINE)
		AudioServer.set_bus_send(idx, "Master")
		_eng_lpf = AudioEffectLowPassFilter.new()
		_eng_lpf.cutoff_hz = 4800.0
		_eng_lpf.resonance = 0.55
		AudioServer.add_bus_effect(idx, _eng_lpf)
	else:
		if AudioServer.get_bus_effect_count(idx) > 0 and AudioServer.get_bus_effect(idx, 0) is AudioEffectLowPassFilter:
			_eng_lpf = AudioServer.get_bus_effect(idx, 0) as AudioEffectLowPassFilter
		else:
			_eng_lpf = AudioEffectLowPassFilter.new()
			_eng_lpf.cutoff_hz = 4800.0
			_eng_lpf.resonance = 0.55
			AudioServer.add_bus_effect(idx, _eng_lpf)


func _make_loop(path: String, bus_name: String, start_offset: float) -> AudioStreamPlayer:
	var ap := AudioStreamPlayer.new()
	ap.bus = bus_name
	ap.volume_db = -80.0
	if ResourceLoader.exists(path):
		var res := ResourceLoader.load(path)
		if res is AudioStreamWAV:
			var w := (res as AudioStreamWAV).duplicate() as AudioStreamWAV
			w.loop_mode = AudioStreamWAV.LOOP_FORWARD
			w.loop_begin = 0
			var bps := 2 if w.format == AudioStreamWAV.FORMAT_16_BITS else 1
			var ch := 2 if w.stereo else 1
			w.loop_end = int(w.data.size() / maxi(bps * ch, 1))
			ap.stream = w
	add_child(ap)
	if ap.stream != null:
		ap.play(start_offset)
	return ap


func _make_oneshot(path: String, vol_db: float) -> AudioStreamPlayer:
	var ap := AudioStreamPlayer.new()
	ap.bus = "Master"
	ap.volume_db = vol_db
	if ResourceLoader.exists(path):
		var res := ResourceLoader.load(path)
		if res is AudioStreamWAV:
			var w := (res as AudioStreamWAV).duplicate() as AudioStreamWAV
			w.loop_mode = AudioStreamWAV.LOOP_DISABLED
			ap.stream = w
	add_child(ap)
	return ap


func setup(p: FlightPlane) -> void:
	plane = p
	_rng.seed = 777300
	_ensure_engine_bus()

	# 初始化 22 枚碳纤维风扇叶片的真实非均匀激波幅值（包含 1E/2E/3E 低阶不对称包络）
	_blade_amp_l.resize(22)
	_blade_amp_r.resize(22)
	for k in 22:
		var ang := float(k) / 22.0 * TAU
		var env_l := 1.0 + 0.34 * sin(ang + 0.4) + 0.24 * cos(ang * 2.0 - 0.8) + 0.18 * sin(ang * 3.0 + 1.5)
		var env_r := 1.0 + 0.36 * cos(ang - 0.9) + 0.22 * sin(ang * 2.0 + 1.1) + 0.20 * cos(ang * 3.0 - 0.4)
		_blade_amp_l[k] = env_l * _rng.randf_range(0.72, 1.32)
		_blade_amp_r[k] = env_r * _rng.randf_range(0.72, 1.32)
	_rng.randomize()

	# 多轨实录发动机：左/右发起始相位完全错开，彻底杜绝同步循环感
	_p_idle_l = _make_loop(IDLE_WAV, BUS_ENGINE, 0.3)
	_p_idle_r = _make_loop(IDLE_WAV, BUS_ENGINE, 8.7)
	_p_fan_l = _make_loop(FAN_WAV, BUS_ENGINE, 1.1)
	_p_fan_r = _make_loop(FAN_WAV, BUS_ENGINE, 9.4)
	_p_buzz_l = _make_loop(BUZZ_WAV, BUS_ENGINE, 2.2)
	_p_buzz_r = _make_loop(BUZZ_WAV, BUS_ENGINE, 11.3)
	_p_jet = _make_loop(JET_WAV, BUS_ENGINE, 4.5)
	_p_cabin = _make_loop(CABIN_WAV, "Master", 1.7)
	_p_wind = _make_loop(WIND_WAV, "Master", 3.1)

	# 轻量级物理细节 DSP 通道（仅跑超音速 22 叶片激波 + 尾喷爆裂 + 滑跑道面接缝 + 接地冲击）
	_gen = AudioStreamGenerator.new()
	_gen.mix_rate = SR
	_gen.buffer_length = 0.35
	_dsp_player = AudioStreamPlayer.new()
	_dsp_player.stream = _gen
	_dsp_player.bus = BUS_ENGINE
	add_child(_dsp_player)
	_dsp_player.play()
	_pb = _dsp_player.get_stream_playback()

	_stall_player = _make_oneshot(STALL_WAV, -6.0)
	_td_player = _make_oneshot(TOUCHDOWN_WAV, -3.5)
	_flap_player = _make_oneshot(FLAPS_WAV, -12.0)


func set_muted(v: bool) -> void:
	muted = v


func _p(name: String, default: Variant) -> Variant:
	if plane == null:
		return default
	var v: Variant = plane.get(name)
	return default if v == null else v


func _vec(name: String) -> Vector3:
	var v: Variant = _p(name, Vector3.ZERO)
	return v if v is Vector3 else Vector3.ZERO


func _gain_to_db(g: float) -> float:
	if g <= 0.00025:
		return -80.0
	return clampf(linear_to_db(g), -72.0, 4.0)


func _process(delta: float) -> void:
	if plane == null:
		return
	if _pb == null:
		_pb = _dsp_player.get_stream_playback()
	delta = clampf(delta, 0.0005, 0.05)
	_time += delta

	var thr_cmd := clampf(float(_p("thr", 0.0)), 0.0, 1.0)
	var eng_n1 := clampf(float(_p("eng_n1", 0.0)), 0.0, 1.0)
	var rev_a := clampf(float(_p("reverser_anim", 0.0)), 0.0, 1.0)
	var crashed := bool(_p("crashed", false))
	var running := bool(_p("running", false)) and not crashed and not bool(_p("paused", false))
	var on_ground := bool(_p("on_ground", true))
	var brakes := bool(_p("brakes", false))
	var aoa := float(_p("aoa", 0.0))
	var flaps := float(_p("flaps_deg", 15.0))
	var cam := int(_p("cam_mode", 0))
	var is_muted := muted or bool(_p("muted", false))
	var v3 := _vec("vel")
	if v3.length_squared() < 0.01:
		v3 = _vec("linear_velocity")
	var speed := v3.length()

	# ---- 真实 GE90-115B 双转子非线性加速曲线 ----
	# 目标推力（取油门指令与物理 eng_n1 的平滑融合，反推时自动抬升至 0.80）
	var tgt := maxf(maxf(thr_cmd, eng_n1), rev_a * 0.82) if running else 0.0
	# 高压核心 N2 响应快（1.7s），先拉起高压涡轮扫频
	var tau_n2 := 1.55 if tgt > _n2 else 2.15
	_n2 += (tgt - _n2) * (1.0 - exp(-delta / tau_n2))
	# 3.25m 巨型低速风扇 N1 遵循真实喷气机 S 型惯性：低转速区沉重缓慢，跨过 45% N1 后爆发加速！
	var accel_rate_l := lerpf(0.165, 0.34, smoothstep(0.12, 0.65, _n1_l))
	var accel_rate_r := accel_rate_l * 0.965  # 右发略慢 3.5%，营造真实双发交错加速的立体感！
	if tgt > _n1_l:
		_n1_l = minf(tgt, _n1_l + accel_rate_l * delta * (0.45 + 0.85 * clampf(tgt - _n1_l + 0.25, 0.0, 1.0)))
	else:
		_n1_l += (tgt - _n1_l) * (1.0 - exp(-delta / 1.85))
	if tgt > _n1_r:
		_n1_r = minf(tgt, _n1_r + accel_rate_r * delta * (0.45 + 0.85 * clampf(tgt - _n1_r + 0.25, 0.0, 1.0)))
	else:
		_n1_r += (tgt - _n1_r) * (1.0 - exp(-delta / 1.92))

	_rev += (rev_a - _rev) * (1.0 - exp(-delta / 0.28))
	var n1_avg := (_n1_l + _n1_r) * 0.5
	var dspool := clampf((_n2 - n1_avg) * 2.6, 0.0, 1.0)

	var m_tgt := 0.0 if (is_muted or not running) else 1.0
	_master += (m_tgt - _master) * (1.0 - exp(-delta / 0.14))

	# ---- 视角自适应声学特性（驾驶舱隔音 / 翼下近距超音速锯齿 / 追尾深沉尾喷）----
	var is_cockpit := (cam == 1)
	var is_wing := (cam == 2 or cam == 5 or cam == 6)
	var cab_tgt := 1.0 if is_cockpit else (0.08 if is_wing else 0.28)
	_cab_mix += (cab_tgt - _cab_mix) * (1.0 - exp(-delta * 5.0))
	var cut_tgt := 1280.0 if is_cockpit else (8600.0 if is_wing else 4600.0)
	_cutoff_hz += (cut_tgt - _cutoff_hz) * (1.0 - exp(-delta * 5.0))
	if _eng_lpf != null:
		_eng_lpf.cutoff_hz = _cutoff_hz

	# ---- 驱动 9 路真实录音播放器（精确按 N1/N2 曲线映射音高与电平）----
	var ext_boost := 1.0 if not is_cockpit else 0.52
	var wing_buzz_boost := 1.28 if is_wing else (0.95 if not is_cockpit else 0.78)
	var chase_jet_boost := 1.18 if (cam == 0 or cam == 4) else (0.95 if is_wing else 0.62)

	# 1) 宽体慢车空腔底音（慢车沉稳克制，让推油门后的动态膨胀更具震撼力）
	var g_idle := (0.30 - 0.14 * smoothstep(0.30, 0.85, n1_avg)) * ext_boost * _master
	_set_track(_p_idle_l, g_idle * 0.62, 0.84 + 0.44 * _n1_l)
	_set_track(_p_idle_r, g_idle * 0.58, (0.84 + 0.44 * _n1_r) * 1.007)

	# 2) 真实宽体涡扇进气/核心加速扫频（随 N2 领先、N1 跟进丝滑宽幅扫频，加速瞬间最具灵魂！）
	var fan_curve := 0.10 + 0.58 * smoothstep(0.03, 0.72, _n2) * (1.0 - 0.28 * smoothstep(0.72, 1.0, n1_avg)) + 0.26 * dspool
	var g_fan := fan_curve * ext_boost * (1.15 if is_wing else 1.0) * _master
	var p_fan_l := 0.46 + 0.74 * pow(clampf(_n1_l * 0.64 + _n2 * 0.36, 0.0, 1.0), 0.92)
	var p_fan_r := (0.46 + 0.74 * pow(clampf(_n1_r * 0.64 + _n2 * 0.36, 0.0, 1.0), 0.92)) * 1.008
	_set_track(_p_fan_l, g_fan * 0.62, p_fan_l)
	_set_track(_p_fan_r, g_fan * 0.58, p_fan_r)

	# 3) 标志性波音 777 超音速锯齿/喉音咆哮（实录主体占绝对主导，>60% N1 爆发涌现！）
	var buzz_env_l := smoothstep(0.38, 0.88, _n1_l)
	var buzz_env_r := smoothstep(0.38, 0.88, _n1_r)
	var g_buzz_base := wing_buzz_boost * ext_boost * _master
	_set_track(_p_buzz_l, (0.02 + 0.98 * pow(buzz_env_l, 1.30)) * g_buzz_base * 0.76, 0.64 + 0.52 * _n1_l)
	_set_track(_p_buzz_r, (0.02 + 0.98 * pow(buzz_env_r, 1.30)) * g_buzz_base * 0.72, (0.64 + 0.52 * _n1_r) * 1.007)

	# 4) 巨型高涵道比立体声尾喷雷鸣（随推力与反推强劲膨胀）
	var g_jet := (0.08 + 1.02 * pow(n1_avg, 1.30) + 0.65 * _rev) * chase_jet_boost * ext_boost * _master
	_set_track(_p_jet, g_jet, 0.76 + 0.38 * n1_avg + 0.14 * _rev)

	# 5) 真实 777 驾驶舱底噪 + 气动风噪
	var g_cab := (0.28 * _cab_mix + 0.04) * _master
	_set_track(_p_cabin, g_cab, 1.0)
	var spn := clampf(speed / 235.0, 0.0, 1.0)
	var g_wind := pow(spn, 1.75) * (0.42 if not is_cockpit else 0.24) * _master
	_set_track(_p_wind, g_wind, 0.75 + 0.60 * spn)

	# ---- 一次性真实机械音效：接地撞击 + 襟翼作动 + 失速告警 ----
	if on_ground and not _prev_ground and _prev_vy < -0.55 and running and not is_muted:
		_thud_amp = clampf(-_prev_vy / 6.0, 0.16, 0.70)
		if _td_player.stream != null:
			_td_player.volume_db = clampf(-11.0 + (-_prev_vy) * 2.2, -11.0, -0.5)
			_td_player.play()
	_prev_ground = on_ground
	_prev_vy = v3.y

	if absf(flaps - _prev_flaps) > 0.5 and running and not is_muted:
		if _flap_player.stream != null and not _flap_player.playing:
			_flap_player.play()
	_prev_flaps = flaps

	var stall_thr := 0.26 + flaps / 30.0 * 0.04
	var stall_active := absf(aoa) > stall_thr and speed > 8.0 and not on_ground and running
	if stall_active != _stall_was:
		_stall_was = stall_active
		stall_warning_active.emit(stall_active)
	if stall_active and not is_muted:
		_stall_t += delta
		if _stall_t >= STALL_INTERVAL:
			_stall_t = 0.0
			if _stall_player.stream != null:
				_stall_player.play()
	else:
		_stall_t = 0.0

	# 跑道道面混凝土伸缩缝低沉“咚-咚”节拍（每 30 米一条，速度越快频率越高，起飞滑跑极其真实！）
	if on_ground and speed > 5.0 and running:
		_joint_dist += speed * delta
		if _joint_dist >= 30.0:
			_joint_dist = fmod(_joint_dist, 30.0)
			_joint_amp = clampf(speed / 95.0, 0.06, 0.34) * (0.75 if is_cockpit else 0.45)

	# ---- 物理微细节层 DSP：22 叶片 GE90 超音速激波 + 尾喷爆裂 + 反推气流 + 滑跑滚噪 ----
	if _pb == null:
		return
	var frames := mini(_pb.get_frames_available(), MAX_FILL)
	if frames <= 0:
		return
	var buf := PackedVector2Array()
	buf.resize(frames)

	# GE90-115B 实际轴频：慢车 21% N1 (~8.2 Hz) -> 100% N1 (2355 RPM = 39.25 Hz), BPF = 22 * f_shaft = 863.5 Hz
	var f_shaft_l := (0.21 + 0.80 * _n1_l) * 39.25
	var f_shaft_r := (0.21 + 0.80 * _n1_r) * 39.25 * 1.007
	var d_sh_l := f_shaft_l / SR
	var d_sh_r := f_shaft_r / SR

	# 跨音速激波微调层：柔和自然地融进实录波音 777 咆哮中（绝不喧宾夺主出“合成器味”）
	var mpt_g_l := smoothstep(0.54, 0.90, _n1_l) * 0.12 * wing_buzz_boost * ext_boost
	var mpt_g_r := smoothstep(0.54, 0.90, _n1_r) * 0.12 * wing_buzz_boost * ext_boost
	var f_duct_l := 2.0 * sin(PI * clampf(175.0 + 360.0 * _n1_l, 140.0, 720.0) / SR)
	var f_duct_r := 2.0 * sin(PI * clampf(175.0 + 360.0 * _n1_r, 140.0, 720.0) / SR)

	# 尾喷超高温气流爆裂声（仅大推力 >75% 出现）+ 反推强湍流
	var crk_g := smoothstep(0.68, 1.0, n1_avg) * 0.16 * chase_jet_boost * ext_boost
	var f_crk := 2.0 * sin(PI * (620.0 + 580.0 * n1_avg) / SR)
	var rev_g := _rev * 0.34 * ext_boost
	var f_rev := 2.0 * sin(PI * (240.0 + 280.0 * _rev) / SR)

	# 滑跑滚动低频震动
	var roll_on := 1.0 if (on_ground and speed > 0.8) else 0.0
	var roll_g := pow(clampf(speed / 85.0, 0.0, 1.0), 1.25) * 3.0 * roll_on
	var k_roll := 1.0 - exp(-TAU * (48.0 + 2.5 * speed) / SR)
	var k_roll2 := 1.0 - exp(-TAU * 14.0 / SR)
	var brake_g := (clampf(speed / 45.0, 0.0, 1.0) * 0.06) if (on_ground and brakes and speed > 1.0) else 0.0

	var sh_l := _shaft_ph_l; var sh_r := _shaft_ph_r
	var pbi_l := _prev_bi_l; var pbi_r := _prev_bi_r
	var bpl0 := _bp_l0; var bpb0 := _bp_b0
	var bpl1 := _bp_l1; var bpb1 := _bp_b1
	var crkl := _crk_l; var crkb := _crk_b
	var revl := _rev_l; var revb := _rev_b
	var r1 := _roll1; var r2 := _roll2
	var tslow := _turb_slow
	var th_a := _thud_amp; var th_p := _thud_ph
	var jt_a := _joint_amp; var jt_p := _joint_ph
	var shk_p := _shaker_ph
	var rng := _rng
	var master := _master
	var eng_on := 1.0 if running else 0.0

	for i in frames:
		var wn := rng.randf() * 2.0 - 1.0
		tslow += 0.00012 * (wn - tslow)
		var out_l := 0.0
		var out_r := 0.0

		# ---- 22 叶片 GE90-115B 超音速叶尖激波锯齿 ----
		if (mpt_g_l > 0.0005 or mpt_g_r > 0.0005) and eng_on > 0.5:
			sh_l += d_sh_l * (1.0 + tslow * 0.18)
			if sh_l >= 1.0:
				sh_l -= 1.0
			var bi_l := int(sh_l * 22.0) % 22
			var imp_l := 0.0
			if bi_l != pbi_l:
				pbi_l = bi_l
				imp_l = _blade_amp_l[bi_l] * (1.0 + wn * 0.14)
			bpl0 += f_duct_l * bpb0
			bpb0 += f_duct_l * (imp_l - bpl0 - 0.78 * bpb0)

			sh_r += d_sh_r * (1.0 - tslow * 0.18)
			if sh_r >= 1.0:
				sh_r -= 1.0
			var bi_r := int(sh_r * 22.0) % 22
			var imp_r := 0.0
			if bi_r != pbi_r:
				pbi_r = bi_r
				imp_r = _blade_amp_r[bi_r] * (1.0 - wn * 0.14)
			bpl1 += f_duct_r * bpb1
			bpb1 += f_duct_r * (imp_r - bpl1 - 0.78 * bpb1)

			var s_l := (bpb0 + 0.35 * bpl0) * mpt_g_l
			var s_r := (bpb1 + 0.35 * bpl1) * mpt_g_r
			out_l += s_l * 0.65 + s_r * 0.35
			out_r += s_l * 0.35 + s_r * 0.65

		# ---- 大推力尾喷爆裂声（不对称正向冲击，真实喷气机起飞特有撕裂感）----
		if crk_g > 0.0005 and eng_on > 0.5:
			var spike := maxf(0.0, wn - 0.72) * 3.6
			crkl += f_crk * crkb
			crkb += f_crk * (spike * spike - crkl - 1.10 * crkb)
			var ck := crkb * crk_g
			out_l += ck
			out_r += ck * 0.92

		# ---- 反推偏流狂暴低中频乱流 ----
		if rev_g > 0.0005 and eng_on > 0.5:
			revl += f_rev * revb
			revb += f_rev * (wn - revl - 0.95 * revb)
			var rv_s := revb * rev_g * (1.0 + tslow * 14.0)
			out_l += rv_s
			out_r += rv_s * 0.96

		# ---- 滑跑轮胎滚噪 + 混凝土道面接缝 + 接地冲击 ----
		if roll_g > 0.0005:
			r1 += k_roll * (wn - r1)
			r2 += k_roll2 * (r1 - r2)
			var rl := r2 * roll_g * 2.2 + wn * brake_g * 0.45
			out_l += rl
			out_r += rl * 0.95
		if jt_a > 0.0005:
			jt_p += 58.0 / SR
			if jt_p >= 1.0:
				jt_p -= 1.0
			var jts := sin(TAU * jt_p) * jt_a
			out_l += jts
			out_r += jts
			jt_a *= 0.9982
		if th_a > 0.0005:
			th_p += 44.0 / SR
			if th_p >= 1.0:
				th_p -= 1.0
			var th := (sin(TAU * th_p) + 0.42 * sin(TAU * th_p * 1.94)) * th_a
			out_l += th
			out_r += th
			th_a *= 0.99980

		# ---- 失速抖杆器 ----
		if stall_active:
			shk_p += 18.5 / SR
			if shk_p >= 1.0:
				shk_p -= 1.0
			var sh := sin(TAU * shk_p) * sin(TAU * 260.0 * shk_p) * 0.055
			out_l += sh
			out_r += sh

		out_l = out_l * master
		out_r = out_r * master
		out_l = out_l / (1.0 + absf(out_l) * 0.45)
		out_r = out_r / (1.0 + absf(out_r) * 0.45)
		buf[i] = Vector2(clampf(out_l, -0.96, 0.96), clampf(out_r, -0.96, 0.96))

	_shaft_ph_l = sh_l; _shaft_ph_r = sh_r
	_prev_bi_l = pbi_l; _prev_bi_r = pbi_r
	_bp_l0 = bpl0; _bp_b0 = bpb0
	_bp_l1 = bpl1; _bp_b1 = bpb1
	_crk_l = crkl; _crk_b = crkb
	_rev_l = revl; _rev_b = revb
	_roll1 = r1; _roll2 = r2
	_turb_slow = tslow
	_thud_amp = th_a; _thud_ph = th_p
	_joint_amp = jt_a; _joint_ph = jt_p
	_shaker_ph = shk_p
	_pb.push_buffer(buf)


func _set_track(ap: AudioStreamPlayer, gain: float, pitch: float) -> void:
	if ap == null or ap.stream == null:
		return
	ap.volume_db = _gain_to_db(gain)
	ap.pitch_scale = clampf(pitch, 0.35, 2.2)
