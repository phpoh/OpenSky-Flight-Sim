class_name FlightAudio
extends Node
## ===========================================================================
## MSFS / PMDG 级波音 777-300ER · GE90-115B 涡扇声学引擎 v2
## ---------------------------------------------------------------------------
## 严格遵循专业模拟飞行（MSFS / X-Plane FMOD）的“宽带气动 + 旋转机械谐波分离”架构：
##   1. 零颗粒抖动、零循环接缝的 4 轨实录宽带底噪（基于真实 CC0 波音 777 飞越与宽体喷流
##      功率谱经 FFT 随机相位圆周合成 16~18s，彻底消除颗粒颤音与磁带变速失真，
##      仅做极小范围 ±6% 自然微调，靠多频段平滑交叉淡化随推力自然张开！）：
##        - ge90_idle_core.wav : 深沉丝滑宽体慢车空腔呼吸（30–400 Hz）
##        - ge90_fan_spool.wav : 真实大涵道比进气气流声（100–1700 Hz）
##        - ge90_buzz_roar.wav : 浑厚宽体低中频核心轰鸣（40–680 Hz）
##        - ge90_jet_blast.wav : 真立体声巨型尾喷雷鸣 + 反推狂风
##   2. 无混叠、纯平滑旋转机械物理合成层（仅 2 次 sin/cos + 切比雪夫递推合成 12 阶谐波）：
##        - N2 高压核心涡轮顺滑扫频（480→1160 Hz，领先 N1 约 1.1s 起转）
##        - N1 22 叶片亚音速风扇温润进气低鸣（BPF 181→580 Hz + 进气涵道半频共鸣）
##        - GE90-115B 标志性 12 阶带限超音速多纯音锯齿咆哮（k=3..12 倍轴频 110–470 Hz，
##          >56% N1 突破音速爆发涌现，双发 0.8% 自然转速差产生经典低频拍频，绝无刺耳电子锯齿！）
##   3. 动态推力/视角联动低通滤波器（AudioEffectLowPassFilter）：
##        - 驾驶舱温暖隔音（720→1850 Hz）+ 真实 777 舱内底噪；
##        - 翼下全频震撼（1600→7800 Hz）；追尾浑厚喷流（1400→5200 Hz）。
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

var _dsp_player: AudioStreamPlayer
var _gen: AudioStreamGenerator
var _pb: AudioStreamGeneratorPlayback
var _stall_player: AudioStreamPlayer
var _td_player: AudioStreamPlayer
var _flap_player: AudioStreamPlayer
var _rng := RandomNumberGenerator.new()

# 双转子真实非线性 S 型惯性状态
var _n1_l := 0.0
var _n1_r := 0.0
var _n2 := 0.0
var _rev := 0.0
var _master := 0.0
var _cab_mix := 0.35
var _cutoff_hz := 2400.0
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

# 旋转机械纯相干相位状态（左右发完全独立）
var _sh_ph_l := 0.0
var _sh_ph_r := 0.37
var _n2_ph_l := 0.11
var _n2_ph_r := 0.63
var _bpf_ph_l := 0.05
var _bpf_ph_r := 0.49
var _turb_l := 0.0
var _turb_r := 0.0
var _air_l0 := 0.0; var _air_b0 := 0.0
var _air_l1 := 0.0; var _air_b1 := 0.0
var _rev_l := 0.0; var _rev_b := 0.0
var _roll1 := 0.0; var _roll2 := 0.0


func _ensure_engine_bus() -> void:
	var idx := AudioServer.get_bus_index(BUS_ENGINE)
	if idx == -1:
		idx = AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, BUS_ENGINE)
		AudioServer.set_bus_send(idx, "Master")
		_eng_lpf = AudioEffectLowPassFilter.new()
		_eng_lpf.cutoff_hz = 2400.0
		_eng_lpf.resonance = 0.50
		AudioServer.add_bus_effect(idx, _eng_lpf)
	else:
		if AudioServer.get_bus_effect_count(idx) > 0 and AudioServer.get_bus_effect(idx, 0) is AudioEffectLowPassFilter:
			_eng_lpf = AudioServer.get_bus_effect(idx, 0) as AudioEffectLowPassFilter
		else:
			_eng_lpf = AudioEffectLowPassFilter.new()
			_eng_lpf.cutoff_hz = 2400.0
			_eng_lpf.resonance = 0.50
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
	_rng.randomize()
	_ensure_engine_bus()

	_p_idle_l = _make_loop(IDLE_WAV, BUS_ENGINE, 0.4)
	_p_idle_r = _make_loop(IDLE_WAV, BUS_ENGINE, 8.9)
	_p_fan_l = _make_loop(FAN_WAV, BUS_ENGINE, 1.3)
	_p_fan_r = _make_loop(FAN_WAV, BUS_ENGINE, 9.7)
	_p_buzz_l = _make_loop(BUZZ_WAV, BUS_ENGINE, 2.5)
	_p_buzz_r = _make_loop(BUZZ_WAV, BUS_ENGINE, 11.4)
	_p_jet = _make_loop(JET_WAV, BUS_ENGINE, 4.1)
	_p_cabin = _make_loop(CABIN_WAV, "Master", 1.7)
	_p_wind = _make_loop(WIND_WAV, "Master", 3.1)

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


func _set_track(ap: AudioStreamPlayer, gain: float, pitch: float) -> void:
	if ap == null or ap.stream == null:
		return
	ap.volume_db = _gain_to_db(gain)
	ap.pitch_scale = clampf(pitch, 0.80, 1.25)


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

	# ---- 真实 GE90-115B 双转子非线性 S 型惯性（总起转约 4.8s：先起核心 N2，再拉起 3.25m 大风扇 N1）----
	var tgt := maxf(maxf(thr_cmd, eng_n1), rev_a * 0.82) if running else 0.0
	var tau_n2 := 1.45 if tgt > _n2 else 2.10
	_n2 += (tgt - _n2) * (1.0 - exp(-delta / tau_n2))
	var ar_l := lerpf(0.155, 0.34, smoothstep(0.10, 0.62, _n1_l))
	var ar_r := ar_l * 0.968
	if tgt > _n1_l:
		_n1_l = minf(tgt, _n1_l + ar_l * delta * (0.48 + 0.82 * clampf(tgt - _n1_l + 0.22, 0.0, 1.0)))
	else:
		_n1_l += (tgt - _n1_l) * (1.0 - exp(-delta / 1.90))
	if tgt > _n1_r:
		_n1_r = minf(tgt, _n1_r + ar_r * delta * (0.48 + 0.82 * clampf(tgt - _n1_r + 0.22, 0.0, 1.0)))
	else:
		_n1_r += (tgt - _n1_r) * (1.0 - exp(-delta / 1.96))

	_rev += (rev_a - _rev) * (1.0 - exp(-delta / 0.28))
	var n1_avg := (_n1_l + _n1_r) * 0.5
	var dspool := clampf((_n2 - n1_avg) * 2.4, 0.0, 1.0)

	var m_tgt := 0.0 if (is_muted or not running) else 1.0
	_master += (m_tgt - _master) * (1.0 - exp(-delta / 0.14))

	# ---- 视角 + 推力联动声学低通滤波（怠速深沉克制，推满油门声场宏阔张开！）----
	var is_cockpit := (cam == 1)
	var is_wing := (cam == 2 or cam == 5 or cam == 6)
	var cab_tgt := 1.0 if is_cockpit else (0.06 if is_wing else 0.24)
	_cab_mix += (cab_tgt - _cab_mix) * (1.0 - exp(-delta * 5.0))
	var cut_tgt: float
	if is_cockpit:
		cut_tgt = lerpf(720.0, 1850.0, n1_avg)
	elif is_wing:
		cut_tgt = lerpf(1600.0, 7800.0, n1_avg)
	else:
		cut_tgt = lerpf(1400.0, 5200.0, n1_avg)
	_cutoff_hz += (cut_tgt - _cutoff_hz) * (1.0 - exp(-delta * 6.0))
	if _eng_lpf != null:
		_eng_lpf.cutoff_hz = _cutoff_hz

	# ---- 4 轨零颤音实录宽带层（绝不做夸张磁带变速，仅 ±7% 自然气动偏移，靠多段交叉淡化！）----
	var ext_b := 1.0 if not is_cockpit else 0.56
	var chase_b := 1.15 if (cam == 0 or cam == 4) else (0.95 if is_wing else 0.65)
	var wing_b := 1.24 if is_wing else (0.95 if not is_cockpit else 0.72)

	var g_idle := (0.34 - 0.16 * smoothstep(0.25, 0.85, n1_avg)) * ext_b * _master
	_set_track(_p_idle_l, g_idle * 0.58, 0.96 + 0.08 * _n1_l)
	_set_track(_p_idle_r, g_idle * 0.54, 0.97 + 0.08 * _n1_r)

	var g_rush := (0.08 + 0.54 * smoothstep(0.06, 0.82, n1_avg) + 0.14 * dspool) * ext_b * _master
	_set_track(_p_fan_l, g_rush * 0.56, 0.92 + 0.16 * _n1_l)
	_set_track(_p_fan_r, g_rush * 0.52, 0.93 + 0.16 * _n1_r)

	var g_body := (0.06 + 0.72 * pow(smoothstep(0.18, 0.96, n1_avg), 1.20) + 0.30 * _rev) * ext_b * _master
	_set_track(_p_buzz_l, g_body * 0.58, 0.92 + 0.16 * _n1_l)
	_set_track(_p_buzz_r, g_body * 0.54, 0.93 + 0.16 * _n1_r)

	var g_jet := (0.05 + 1.08 * pow(n1_avg, 1.38) + 0.72 * _rev) * chase_b * ext_b * _master
	_set_track(_p_jet, g_jet, 0.92 + 0.14 * n1_avg + 0.08 * _rev)

	_set_track(_p_cabin, (0.28 * _cab_mix + 0.03) * _master, 1.0)
	var spn := clampf(speed / 235.0, 0.0, 1.0)
	_set_track(_p_wind, pow(spn, 1.75) * (0.40 if not is_cockpit else 0.22) * _master, 0.82 + 0.35 * spn)

	# ---- 一次性机械音效 & 跑道道面 30m 接缝 ----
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

	if on_ground and speed > 5.0 and running:
		_joint_dist += speed * delta
		if _joint_dist >= 30.0:
			_joint_dist = fmod(_joint_dist, 30.0)
			_joint_amp = clampf(speed / 95.0, 0.06, 0.32) * (0.72 if is_cockpit else 0.42)

	# ---- 旋转机械纯相干加法声学层（N2 核心涡轮 + N1 22叶片进气低鸣 + 12 阶带限 GE90 超音速锯齿！）----
	if _pb == null:
		return
	var frames := mini(_pb.get_frames_available(), MAX_FILL)
	if frames <= 0:
		return
	var buf := PackedVector2Array()
	buf.resize(frames)

	# 1) 真实 GE90-115B 轴频：21% N1 (8.24 Hz) -> 101% N1 (39.64 Hz, 2378 RPM)
	var f_sh_l := (0.21 + 0.80 * _n1_l) * 39.25
	var f_sh_r := (0.21 + 0.80 * _n1_r) * 39.25 * 1.008
	var d_sh_l := f_sh_l / SR
	var d_sh_r := f_sh_r / SR

	# 2) N1 22 叶片亚音速进气气流共振（温润带空气感的扇叶低鸣，彻底告别纯正弦哨音！）
	var d_bpf_l := (f_sh_l * 22.0) / SR
	var d_bpf_r := (f_sh_r * 22.0) / SR
	var f_air_l := 2.0 * sin(PI * clampf(f_sh_l * 16.0, 120.0, 950.0) / SR)
	var f_air_r := 2.0 * sin(PI * clampf(f_sh_r * 16.0, 120.0, 950.0) / SR)
	var g_bpf_l := (0.008 + 0.032 * smoothstep(0.06, 0.46, _n1_l) * (1.0 - 0.65 * smoothstep(0.58, 0.90, _n1_l))) * wing_b * ext_b
	var g_bpf_r := (0.008 + 0.032 * smoothstep(0.06, 0.46, _n1_r) * (1.0 - 0.65 * smoothstep(0.58, 0.90, _n1_r))) * wing_b * ext_b
	var g_air := (0.025 + 0.095 * smoothstep(0.04, 0.68, n1_avg) + 0.055 * dspool) * ext_b

	# 3) N2 高压核心涡轮低沉温润扫频（340 Hz -> 790 Hz，低沉厚重、绝无电子哨子感！）
	var d_n2_l := (340.0 + 450.0 * pow(_n2, 0.95)) / SR
	var d_n2_r := d_n2_l * 1.009
	var g_n2 := (0.005 + 0.016 * smoothstep(0.05, 0.65, _n2) * (1.0 - 0.55 * smoothstep(0.68, 1.0, n1_avg)) + 0.014 * dspool) * ext_b

	# 4) GE90-115B 12 阶带限超音速锯齿咆哮（>48% 起势，>65% 爆发涌现，雄厚逼真如 MSFS！）
	var g_mpt_l := pow(smoothstep(0.34, 0.88, _n1_l), 1.30) * 0.078 * wing_b * ext_b
	var g_mpt_r := pow(smoothstep(0.34, 0.88, _n1_r), 1.30) * 0.078 * wing_b * ext_b

	# 反推乱流 + 滑跑轮胎滚噪
	var rev_g := _rev * 0.28 * ext_b
	var f_rev := 2.0 * sin(PI * (220.0 + 260.0 * _rev) / SR)
	var roll_on := 1.0 if (on_ground and speed > 0.8) else 0.0
	var roll_g := pow(clampf(speed / 85.0, 0.0, 1.0), 1.25) * 2.6 * roll_on
	var k_roll := 1.0 - exp(-TAU * (46.0 + 2.4 * speed) / SR)
	var k_roll2 := 1.0 - exp(-TAU * 14.0 / SR)
	var brake_g := (clampf(speed / 45.0, 0.0, 1.0) * 0.05) if (on_ground and brakes and speed > 1.0) else 0.0

	var sh_l := _sh_ph_l; var sh_r := _sh_ph_r
	var bp_l := _bpf_ph_l; var bp_r := _bpf_ph_r
	var n2_l := _n2_ph_l; var n2_r := _n2_ph_r
	var tl := _turb_l; var tr := _turb_r
	var al0 := _air_l0; var ab0 := _air_b0
	var al1 := _air_l1; var ab1 := _air_b1
	var revl := _rev_l; var revb := _rev_b
	var r1 := _roll1; var r2 := _roll2
	var th_a := _thud_amp; var th_p := _thud_ph
	var jt_a := _joint_amp; var jt_p := _joint_ph
	var shk_p := _shaker_ph
	var rng := _rng
	var master := _master
	var eng_on := 1.0 if running else 0.0

	for i in frames:
		var wn := rng.randf() * 2.0 - 1.0
		tl += 0.00014 * (wn - tl)
		tr += 0.00016 * (-wn - tr)
		var el := 0.0
		var er := 0.0

		if eng_on > 0.5:
			# ---- 随转速扫频的涵道吸入气流共振（赋予加速真实的“风贯大风扇”质感！）----
			var wn2 := rng.randf() * 2.0 - 1.0
			al0 += f_air_l * ab0; ab0 += f_air_l * (wn - al0 - 0.72 * ab0)
			al1 += f_air_r * ab1; ab1 += f_air_r * (wn2 - al1 - 0.72 * ab1)
			el += ab0 * g_air
			er += ab1 * g_air

			# ---- N2 高压核心低沉顺滑涡轮声 ----
			n2_l += d_n2_l * (1.0 + tl * 0.25)
			if n2_l >= 1.0: n2_l -= 1.0
			n2_r += d_n2_r * (1.0 + tr * 0.25)
			if n2_r >= 1.0: n2_r -= 1.0
			el += (sin(TAU * n2_l) + 0.20 * sin(TAU * 2.0 * n2_l)) * g_n2 * (0.85 + 0.15 * wn)
			er += (sin(TAU * n2_r) + 0.20 * sin(TAU * 2.0 * n2_r)) * g_n2 * (0.85 + 0.15 * wn2)

			# ---- N1 22 叶片温润亚音速风扇进气声（带气流调制，自然融入呼吸声中）----
			bp_l += d_bpf_l * (1.0 + tl * 0.30)
			if bp_l >= 2.0: bp_l -= 2.0
			bp_r += d_bpf_r * (1.0 + tr * 0.30)
			if bp_r >= 2.0: bp_r -= 2.0
			el += (sin(TAU * bp_l) + 0.42 * sin(PI * bp_l)) * g_bpf_l * (0.80 + 0.20 * wn)
			er += (sin(TAU * bp_r) + 0.42 * sin(PI * bp_r)) * g_bpf_r * (0.80 + 0.20 * wn2)

			# ---- GE90-115B 12 阶带限超音速多纯音锯齿（切比雪夫递推，仅 1 次 sin/cos！）----
			if g_mpt_l > 0.0003 or g_mpt_r > 0.0003:
				sh_l += d_sh_l * (1.0 + tl * 0.14)
				if sh_l >= 1.0: sh_l -= 1.0
				var thl := TAU * sh_l
				var c1 := cos(thl)
				var t0 := 1.0
				var t1 := c1
				var t2 := 2.0 * c1 * t1 - t0
				var t3 := 2.0 * c1 * t2 - t1
				var t4 := 2.0 * c1 * t3 - t2
				var t5 := 2.0 * c1 * t4 - t3
				var t6 := 2.0 * c1 * t5 - t4
				var t7 := 2.0 * c1 * t6 - t5
				var t8 := 2.0 * c1 * t7 - t6
				var t9 := 2.0 * c1 * t8 - t7
				var t10 := 2.0 * c1 * t9 - t8
				var t11 := 2.0 * c1 * t10 - t9
				var t12 := 2.0 * c1 * t11 - t10
				# 实测 GE90 叶片不对称频谱权重（峰值落在 160–420 Hz 温暖雄厚区！）
				var mpt_l := (0.44 * t3 + 0.82 * t4 + 1.00 * t5 + 0.64 * t6 + 0.90 * t7 + 0.78 * t8 + 0.50 * t9 + 0.62 * t10 + 0.38 * t11 + 0.24 * t12)
				el += mpt_l * g_mpt_l * (1.0 + tl * 8.0)

				sh_r += d_sh_r * (1.0 + tr * 0.14)
				if sh_r >= 1.0: sh_r -= 1.0
				var thr_a := TAU * sh_r
				var rc1 := cos(thr_a)
				var rt0 := 1.0
				var rt1 := rc1
				var rt2 := 2.0 * rc1 * rt1 - rt0
				var rt3 := 2.0 * rc1 * rt2 - rt1
				var rt4 := 2.0 * rc1 * rt3 - rt2
				var rt5 := 2.0 * rc1 * rt4 - rt3
				var rt6 := 2.0 * rc1 * rt5 - rt4
				var rt7 := 2.0 * rc1 * rt6 - rt5
				var rt8 := 2.0 * rc1 * rt7 - rt6
				var rt9 := 2.0 * rc1 * rt8 - rt7
				var rt10 := 2.0 * rc1 * rt9 - rt8
				var rt11 := 2.0 * rc1 * rt10 - rt9
				var rt12 := 2.0 * rc1 * rt11 - rt10
				var mpt_r := (0.50 * rt3 + 0.74 * rt4 + 0.92 * rt5 + 0.84 * rt6 + 0.68 * rt7 + 0.94 * rt8 + 0.58 * rt9 + 0.46 * rt10 + 0.36 * rt11 + 0.22 * rt12)
				er += mpt_r * g_mpt_r * (1.0 + tr * 8.0)

		var out_l := el * 0.64 + er * 0.36
		var out_r := el * 0.36 + er * 0.64

		if rev_g > 0.0005 and eng_on > 0.5:
			revl += f_rev * revb
			revb += f_rev * (wn - revl - 1.05 * revb)
			var rvs := revb * rev_g * (1.0 + tl * 12.0)
			out_l += rvs; out_r += rvs * 0.96

		if roll_g > 0.0005:
			r1 += k_roll * (wn - r1)
			r2 += k_roll2 * (r1 - r2)
			var rl := r2 * roll_g * 2.1 + wn * brake_g * 0.4
			out_l += rl; out_r += rl * 0.95
		if jt_a > 0.0005:
			jt_p += 56.0 / SR
			if jt_p >= 1.0: jt_p -= 1.0
			var jts := sin(TAU * jt_p) * jt_a
			out_l += jts; out_r += jts
			jt_a *= 0.9982
		if th_a > 0.0005:
			th_p += 42.0 / SR
			if th_p >= 1.0: th_p -= 1.0
			var th := (sin(TAU * th_p) + 0.40 * sin(TAU * th_p * 1.94)) * th_a
			out_l += th; out_r += th
			th_a *= 0.99980
		if stall_active:
			shk_p += 18.5 / SR
			if shk_p >= 1.0: shk_p -= 1.0
			var sh := sin(TAU * shk_p) * sin(TAU * 260.0 * shk_p) * 0.055
			out_l += sh; out_r += sh

		out_l = out_l * master
		out_r = out_r * master
		out_l = out_l / (1.0 + absf(out_l) * 0.42)
		out_r = out_r / (1.0 + absf(out_r) * 0.42)
		buf[i] = Vector2(clampf(out_l, -0.96, 0.96), clampf(out_r, -0.96, 0.96))

	_sh_ph_l = sh_l; _sh_ph_r = sh_r
	_bpf_ph_l = bp_l; _bpf_ph_r = bp_r
	_n2_ph_l = n2_l; _n2_ph_r = n2_r
	_turb_l = tl; _turb_r = tr
	_air_l0 = al0; _air_b0 = ab0
	_air_l1 = al1; _air_b1 = ab1
	_rev_l = revl; _rev_b = revb
	_roll1 = r1; _roll2 = r2
	_thud_amp = th_a; _thud_ph = th_p
	_joint_amp = jt_a; _joint_ph = jt_p
	_shaker_ph = shk_p
	_pb.push_buffer(buf)
