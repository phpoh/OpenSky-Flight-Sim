class_name FlightAudio
extends Node
## ===========================================================================
## 重型宽体客机大涵道比涡扇发动机（GE90 / Trent 900 级）实时 DSP 合成音频
## ---------------------------------------------------------------------------
## 彻底杜绝任何音频循环/重复与窄体机高频尖啸：
##   1. 修正原版相位步进重复乘 TAU 导致的 6.28 倍超高频失真与周期性溢出杂音。
##   2. 采用 24 kHz + 0.40 s 充裕环形缓冲 + 标量内联循环，CPU 开销极低、永不欠载卡顿。
##   3. 三尺度独立随机游走湍流调制（0.12 Hz / 0.8 Hz / 5 Hz），声音连续呼吸、永不重复。
##   4. 真实重型宽体机声学频谱：
##        ① 超低频核心轰鸣 (28–88 Hz) —— 宽体巨型喷口厚重低音
##        ② 大涵道比喷流宽带咆哮 (85–440 Hz) —— 浓郁湍流呼啸
##        ③ 标志性大直径风扇低沉咆哮 / Buzzsaw (62–182 Hz 基频 + 柔和 2/3 次谐波，双发微失谐拍频)
##        ④ 柔和高压转子低啸 (260–880 Hz，仅加速时轻度浮现，绝无 A320 刺耳高频尖叫)
##        ⑤ 地面反推狂暴气流声（reverser_anim 驱动）
##        ⑥ 气动风噪 + 真实接地/襟翼液压机械一次性音效（不循环）
## ===========================================================================

signal stall_warning_active(active: bool)

const SR := 24000.0
const MAX_FILL := 2400
const STALL_WAV := "res://assets/audio/stall_warning.wav"
const TOUCHDOWN_WAV := "res://assets/audio/touchdown.wav"
const FLAPS_WAV := "res://assets/audio/flaps_motor.wav"
const STALL_INTERVAL := 2.6

var plane: FlightPlane = null
var muted := false
var enable_ambient := true

var _player: AudioStreamPlayer
var _gen: AudioStreamGenerator
var _pb: AudioStreamGeneratorPlayback
var _stall_player: AudioStreamPlayer
var _td_player: AudioStreamPlayer
var _flap_player: AudioStreamPlayer
var _rng := RandomNumberGenerator.new()

# 平滑控制状态
var _spool := 0.0
var _rev := 0.0
var _master := 0.0
var _cab := 0.35
var _time := 0.0
var _prev_ground := true
var _prev_vy := 0.0
var _prev_flaps := 15.0
var _thud_amp := 0.0
var _thud_ph := 0.0
var _stall_t := 0.0
var _stall_was := false
var _shaker_ph := 0.0

# 引擎 1 / 2 独立状态（标量存储避免热循环数组寻址）
var _c1_0 := 0.0; var _c2_0 := 0.0; var _c1_1 := 0.0; var _c2_1 := 0.0
var _rl_0 := 0.0; var _rb_0 := 0.0; var _rl_1 := 0.0; var _rb_1 := 0.0
var _hl_0 := 0.0; var _hb_0 := 0.0; var _hl_1 := 0.0; var _hb_1 := 0.0
var _pf_0 := 0.0; var _pf_1 := 0.37
var _pw_0 := 0.13; var _pw_1 := 0.69
var _m_slow0 := 0.0; var _m_mid0 := 0.0; var _m_fast0 := 0.0
var _m_slow1 := 0.0; var _m_mid1 := 0.0; var _m_fast1 := 0.0

# 风噪 / 滑跑 / 舱内低通状态
var _wl := 0.0; var _wb := 0.0
var _w2l := 0.0; var _w2b := 0.0
var _roll1 := 0.0; var _roll2 := 0.0
var _cab_l := 0.0; var _cab_r := 0.0
var _wind_drift := 0.0


func setup(p: FlightPlane) -> void:
	plane = p
	_rng.randomize()
	_gen = AudioStreamGenerator.new()
	_gen.mix_rate = SR
	_gen.buffer_length = 0.40
	_player = AudioStreamPlayer.new()
	_player.stream = _gen
	_player.bus = "Master"
	add_child(_player)
	_player.play()
	_pb = _player.get_stream_playback()

	_stall_player = _make_oneshot(STALL_WAV, -6.0)
	_td_player = _make_oneshot(TOUCHDOWN_WAV, -4.0)
	_flap_player = _make_oneshot(FLAPS_WAV, -12.0)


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


func _process(delta: float) -> void:
	if plane == null:
		return
	if _pb == null:
		_pb = _player.get_stream_playback()
		if _pb == null:
			return
	delta = clampf(delta, 0.0005, 0.05)
	_time += delta

	var n1 := clampf(float(_p("eng_n1", 0.0)), 0.0, 1.0)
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

	# 连续功率比：慢车=0.0 也有沉稳宽体低频怠速；油门推满=1.0；反推自动顶升到 0.78
	var s_tgt := maxf(n1, rev_a * 0.78) if running else 0.0
	var tau := 0.85 if s_tgt > _spool else 1.45   # 重型大转子惯性更沉稳厚重
	_spool += (s_tgt - _spool) * (1.0 - exp(-delta / tau))
	_rev += (rev_a - _rev) * (1.0 - exp(-delta / 0.25))
	var dspool := clampf((s_tgt - _spool) * 2.2, 0.0, 1.0)

	var m_tgt := 0.0 if (is_muted or not running) else 0.90
	_master += (m_tgt - _master) * (1.0 - exp(-delta / 0.12))
	var cab_tgt := 0.72 if cam == 1 else (0.34 if cam == 0 else 0.12)
	_cab += (cab_tgt - _cab) * (1.0 - exp(-delta * 5.0))

	# 一次性真实机械音效：接地轮胎/悬挂冲击 + 襟翼液压作动
	if on_ground and not _prev_ground and _prev_vy < -0.6 and running and not is_muted:
		_thud_amp = clampf(-_prev_vy / 6.5, 0.14, 0.65)
		if _td_player.stream != null:
			_td_player.volume_db = clampf(-12.0 + (-_prev_vy) * 2.2, -12.0, -1.0)
			_td_player.play()
	_prev_ground = on_ground
	_prev_vy = v3.y

	if absf(flaps - _prev_flaps) > 0.5 and running and not is_muted:
		if _flap_player.stream != null and not _flap_player.playing:
			_flap_player.play()
	_prev_flaps = flaps

	# 失速告警（一次性触发）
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

	# ======================= 重型宽体涡扇频谱参数 =======================
	var sr := SR
	var sp := _spool
	var rv := _rev
	# ① 超低频核心轰鸣 (28–86 Hz)：双极点低通白噪声
	var k_core := 1.0 - exp(-TAU * (28.0 + 58.0 * sp + 24.0 * rv) / sr)
	# ② 大涵道比喷流宽带咆哮 (95–420 Hz，反推时增厚到 560 Hz)
	var f_roar := 2.0 * sin(PI * (95.0 + 315.0 * sp + 150.0 * rv) / sr)
	# ③ 中高频喷口空气湍流 (420–1350 Hz，柔和自然、绝不刺耳)
	var f_hiss := 2.0 * sin(PI * (420.0 + 920.0 * sp + 400.0 * rv) / sr)
	# ④ 标志性宽体大直径风扇低沉 Buzzsaw 基频：62 Hz (慢车) → 184 Hz (TOGA)
	# 注意：相位增量严格为 freq / sr（绝对不再重复乘 TAU！）
	var d_fan := (62.0 + 122.0 * pow(sp, 0.88)) / sr
	# ⑤ 柔和高压转子低啸：265 Hz → 880 Hz（沉稳宽体音色，远离 A320 的 2–3 kHz 尖啸）
	var d_whine := (265.0 + 615.0 * pow(sp, 1.15)) / sr

	# 声层增益（大推力以深沉低频核心+喷流咆哮+大风扇低鸣为主导）
	var g_core := (0.28 + 0.56 * sp + 0.28 * rv) * (1.0 / maxf(k_core, 0.015)) * 0.022
	var g_roar := (0.055 + 0.34 * pow(sp, 1.10) + 0.32 * rv) * 1.15
	var g_hiss := (0.014 + 0.11 * pow(sp, 1.45) + 0.14 * rv) * 0.72
	# 风扇低鸣在 45%~100% 推力段最具标志性（宽体机起飞特有的厚重“嗡——隆”声）
	var g_fan := 0.020 + 0.145 * smoothstep(0.18, 0.92, sp)
	var g_whine := 0.008 + 0.022 * pow(sp, 1.6) + 0.032 * dspool

	# 气动风噪 / 地面滑跑
	var spn := clampf(speed / 250.0, 0.0, 1.0)
	var wind_gain := pow(spn, 1.85) * 0.48 * (1.0 - 0.38 * _cab)
	var f_wind := 2.0 * sin(PI * minf(160.0 + 2.4 * speed, 3200.0) / sr)
	var f_wind2 := 2.0 * sin(PI * minf(480.0 + 4.2 * speed, 4200.0) / sr)
	var roll_on := 1.0 if (on_ground and speed > 0.8) else 0.0
	var roll_gain := pow(clampf(speed / 85.0, 0.0, 1.0), 1.30) * 3.8 * roll_on
	var k_roll := 1.0 - exp(-TAU * (52.0 + 2.8 * speed) / sr)
	var k_roll2 := 1.0 - exp(-TAU * 13.0 / sr)
	var brake_gain := (clampf(speed / 45.0, 0.0, 1.0) * 0.08) if (on_ground and brakes and speed > 1.0) else 0.0

	var k_cab := 1.0 - exp(-TAU * 1150.0 / sr)
	var cab_mix := _cab
	var master := _master
	var eng_on := 1.0 if running else 0.0

	var frames := mini(_pb.get_frames_available(), MAX_FILL)
	if frames <= 0:
		return
	var buf := PackedVector2Array()
	buf.resize(frames)
	var rng := _rng

	# 局部拷贝状态以提速
	var c1_0 := _c1_0; var c2_0 := _c2_0; var c1_1 := _c1_1; var c2_1 := _c2_1
	var rl_0 := _rl_0; var rb_0 := _rb_0; var rl_1 := _rl_1; var rb_1 := _rb_1
	var hl_0 := _hl_0; var hb_0 := _hb_0; var hl_1 := _hl_1; var hb_1 := _hb_1
	var pf_0 := _pf_0; var pf_1 := _pf_1
	var pw_0 := _pw_0; var pw_1 := _pw_1
	var ms0 := _m_slow0; var mm0 := _m_mid0; var mf0 := _m_fast0
	var ms1 := _m_slow1; var mm1 := _m_mid1; var mf1 := _m_fast1
	var wl := _wl; var wb := _wb; var w2l := _w2l; var w2b := _w2b
	var r1 := _roll1; var r2 := _roll2
	var cab_l := _cab_l; var cab_r := _cab_r
	var wd := _wind_drift
	var thud_a := _thud_amp; var thud_p := _thud_ph
	var shk_p := _shaker_ph

	for i in frames:
		# ---- 左发 (GE90 #1) ----
		var n0 := rng.randf() * 2.0 - 1.0
		ms0 += 0.000045 * (n0 - ms0)
		mm0 += 0.00035 * (n0 - mm0)
		mf0 += 0.0022 * (n0 - mf0)
		var t0 := clampf(1.0 + ms0 * 28.0 + mm0 * 14.0 + mf0 * 5.0, 0.52, 1.48)
		c1_0 += k_core * (n0 - c1_0)
		c2_0 += k_core * (c1_0 - c2_0)
		rl_0 += f_roar * rb_0
		rb_0 += f_roar * (n0 - rl_0 - 1.38 * rb_0)
		hl_0 += f_hiss * hb_0
		hb_0 += f_hiss * (n0 - hl_0 - 1.15 * hb_0)
		pf_0 += d_fan * (1.0 + ms0 * 0.25)
		if pf_0 >= 1.0:
			pf_0 -= 1.0
		var ph0 := TAU * pf_0
		# 柔和厚重的宽体大风扇低鸣（基频+温暖2/3次谐波，经软饱和形成真实 buzzsaw 质感）
		var buzz0 := sin(ph0) + 0.55 * sin(ph0 * 2.0 + 0.4) + 0.25 * sin(ph0 * 3.0 + 1.2)
		buzz0 = buzz0 / (1.0 + 0.35 * absf(buzz0))
		pw_0 += d_whine * (1.0 + ms0 * 0.30)
		if pw_0 >= 1.0:
			pw_0 -= 1.0
		var wh0 := sin(TAU * pw_0)
		var e0 := (c2_0 * g_core + (rb_0 * g_roar + hb_0 * g_hiss) * t0 + buzz0 * g_fan * (0.85 + 0.15 * t0) + wh0 * g_whine) * eng_on

		# ---- 右发 (GE90 #2，独立噪声源 + 1.1% 失谐形成自然立体声拍频) ----
		var n1s := rng.randf() * 2.0 - 1.0
		ms1 += 0.000048 * (n1s - ms1)
		mm1 += 0.00038 * (n1s - mm1)
		mf1 += 0.0024 * (n1s - mf1)
		var t1 := clampf(1.0 + ms1 * 28.0 + mm1 * 14.0 + mf1 * 5.0, 0.52, 1.48)
		c1_1 += k_core * (n1s - c1_1)
		c2_1 += k_core * (c1_1 - c2_1)
		rl_1 += f_roar * rb_1
		rb_1 += f_roar * (n1s - rl_1 - 1.38 * rb_1)
		hl_1 += f_hiss * hb_1
		hb_1 += f_hiss * (n1s - hl_1 - 1.15 * hb_1)
		pf_1 += d_fan * 1.011 * (1.0 - ms1 * 0.25)
		if pf_1 >= 1.0:
			pf_1 -= 1.0
		var ph1 := TAU * pf_1
		var buzz1 := sin(ph1) + 0.55 * sin(ph1 * 2.0 + 0.7) + 0.25 * sin(ph1 * 3.0 + 1.9)
		buzz1 = buzz1 / (1.0 + 0.35 * absf(buzz1))
		pw_1 += d_whine * 1.013 * (1.0 - ms1 * 0.30)
		if pw_1 >= 1.0:
			pw_1 -= 1.0
		var wh1 := sin(TAU * pw_1)
		var e1 := (c2_1 * g_core + (rb_1 * g_roar + hb_1 * g_hiss) * t1 + buzz1 * g_fan * (0.85 + 0.15 * t1) + wh1 * g_whine) * eng_on

		var mix_l := e0 * 0.62 + e1 * 0.38
		var mix_r := e0 * 0.38 + e1 * 0.62

		# ---- 气动风噪（非周期缓变湍流）----
		var nw := rng.randf() * 2.0 - 1.0
		wd += 0.00018 * (nw - wd)
		wl += f_wind * wb
		wb += f_wind * (nw - wl - 1.30 * wb)
		w2l += f_wind2 * w2b
		w2b += f_wind2 * (nw - w2l - 1.55 * w2b)
		var ws := (wb + 0.38 * w2b) * wind_gain * clampf(1.0 + wd * 18.0, 0.6, 1.45)
		mix_l += ws
		mix_r += ws * 0.95

		# ---- 地面道面滚动 / 刹车 / 接地低频顿挫 ----
		if roll_gain > 0.0001:
			var nr := rng.randf() * 2.0 - 1.0
			r1 += k_roll * (nr - r1)
			r2 += k_roll2 * (r1 - r2)
			var roll := r2 * roll_gain * (1.0 - 0.40 * cab_mix) * 2.8 + nr * brake_gain * 0.5
			mix_l += roll
			mix_r += roll * 0.94
		if thud_a > 0.0005:
			thud_p += 46.0 / sr
			if thud_p >= 1.0:
				thud_p -= 1.0
			var th := (sin(TAU * thud_p) + 0.4 * sin(TAU * thud_p * 1.97)) * thud_a
			mix_l += th
			mix_r += th
			thud_a *= 0.99982

		# ---- 失速抖杆器低频机械震动 ----
		if stall_active:
			shk_p += 18.5 / sr
			if shk_p >= 1.0:
				shk_p -= 1.0
			var sh := sin(TAU * shk_p) * sin(TAU * 260.0 * shk_p) * 0.05
			mix_l += sh
			mix_r += sh

		# ---- 座舱隔音低通 ----
		cab_l += (mix_l - cab_l) * k_cab
		cab_r += (mix_r - cab_r) * k_cab
		var out_l := lerpf(mix_l, cab_l, cab_mix) * master
		var out_r := lerpf(mix_r, cab_r, cab_mix) * master
		# 柔和软限幅
		out_l = out_l / (1.0 + absf(out_l) * 0.45)
		out_r = out_r / (1.0 + absf(out_r) * 0.45)
		buf[i] = Vector2(clampf(out_l, -0.98, 0.98), clampf(out_r, -0.98, 0.98))

	_c1_0 = c1_0; _c2_0 = c2_0; _c1_1 = c1_1; _c2_1 = c2_1
	_rl_0 = rl_0; _rb_0 = rb_0; _rl_1 = rl_1; _rb_1 = rb_1
	_hl_0 = hl_0; _hb_0 = hb_0; _hl_1 = hl_1; _hb_1 = hb_1
	_pf_0 = pf_0; _pf_1 = pf_1; _pw_0 = pw_0; _pw_1 = pw_1
	_m_slow0 = ms0; _m_mid0 = mm0; _m_fast0 = mf0
	_m_slow1 = ms1; _m_mid1 = mm1; _m_fast1 = mf1
	_wl = wl; _wb = wb; _w2l = w2l; _w2b = w2b
	_roll1 = r1; _roll2 = r2; _cab_l = cab_l; _cab_r = cab_r
	_wind_drift = wd; _thud_amp = thud_a; _thud_ph = thud_p; _shaker_ph = shk_p

	_pb.push_buffer(buf)
