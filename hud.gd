extends CanvasLayer
## HUD / 菜单
## 读数与座舱 screens.gd 保持一致：IAS=kt / ALT=ft / VS=ft·min⁻¹ / HDG=°

const AIRPORT_Y := 12.0
const STALL_AOA := 0.26            # flight_model.ALPHA_STALL ≈ 15°，全襟翼约 17°
const VIEW_NAMES := ["追尾", "座舱", "翼下", "外部·前", "外部·后", "外部·左", "外部·右", "外部·上", "外部·下"]

var plane: FlightPlane
var on_start: Callable
var font: Font
var ui := {}
var menu: CenterContainer
var tick := 0.0
var help_visible := true
var minimap_visible := true
var minimap: FlightMinimap
var fps_tick := 0.0
var msg_t := 0.0
var _g_load := 1.0
var _prev_lv := Vector3.ZERO
var _lv_valid := false
var _was_crashed := false

# ---------- 容错读取 plane（物理重构后字段可能缺失） ----------
func _pv(name: String, default: float = 0.0) -> float:
	if plane == null:
		return default
	var v = plane.get(name)
	if v is float or v is int:
		return float(v)
	return default

func _pb(name: String, default: bool = false) -> bool:
	if plane == null:
		return default
	var v = plane.get(name)
	if v is bool:
		return v
	return default

func _pv3(name: String) -> Vector3:
	if plane == null:
		return Vector3.ZERO
	var v = plane.get(name)
	if v is Vector3:
		return v
	return Vector3.ZERO

func _basis() -> Basis:
	if plane == null:
		return Basis.IDENTITY
	var b = plane.get("basis")
	if b is Basis:
		return b
	var g = plane.get("global_basis")
	if g is Basis:
		return g
	return Basis.IDENTITY

func _vel() -> Vector3:
	var v := _pv3("vel")
	if v.length_squared() < 0.001:
		v = _pv3("linear_velocity")
	return v

func _pos() -> Vector3:
	var p := _pv3("global_position")
	if p.length_squared() > 0.001:
		return p
	return _pv3("position")

func _heading() -> float:
	var fwd := -_basis().z
	return fposmod(rad_to_deg(atan2(fwd.x, -fwd.z)), 360.0)

func _n2_pct() -> float:
	# plane.gd 真实 N2（_n2：慢车 60%、满油 100%），缺失时按油门近似
	if plane != null:
		var v = plane.get("_n2")
		if v is float or v is int:
			return clampf(float(v), 0.0, 100.0)
	return 60.0 + 40.0 * clampf(_pv("eng_n1"), 0.0, 1.0)

func _n1_disp() -> float:
	# 真实 GE90 慢车 N1≈30%，仿真 eng_n1 是 0..1 推力指令
	return 0.30 + 0.70 * clampf(_pv("eng_n1"), 0.0, 1.0)

func _egt_c() -> float:
	return 480.0 + 470.0 * clampf((_n2_pct() - 60.0) / 40.0, 0.0, 1.0)

func _stall_aoa() -> float:
	return STALL_AOA + clampf(_pv("flaps_deg") / 30.0, 0.0, 1.0) * 0.04

# ---------- UI 构造 ----------
func _label(text: String, size: int, color: Color, parent: Node) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _center_label(text: String, size: int, color: Color, parent: Node,
		l: float, t: float, r: float, b: float) -> Label:
	var lab := _label(text, size, color, parent)
	lab.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_set_offsets(lab, l, t, r, b)
	lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lab.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return lab

func _set_offsets(c: Control, l: float, t: float, r: float, b: float) -> void:
	# 锚定控件必须显式给出四边偏移，否则会出现负宽/负高导致整块面板不可见
	c.offset_left = l
	c.offset_top = t
	c.offset_right = r
	c.offset_bottom = b

func _panel(parent: Node) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.035, 0.062, 0.102, 0.70)
	sb.border_color = Color(0.45, 0.76, 0.98, 0.24)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(12)
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(p)
	return p

func _ready() -> void:
	if ResourceLoader.exists("res://fonts/HiraginoSansGB.ttf"):
		font = load("res://fonts/HiraginoSansGB.ttf")
	if font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", "Noto Sans CJK SC", "Arial", "sans-serif"])
		font = sf
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	# 顶部仪表（ aviation 制式，和 PFD 一致）
	var tl := HBoxContainer.new()
	tl.position = Vector2(20, 18)
	tl.add_theme_constant_override("separation", 14)
	root.add_child(tl)
	ui.tl = tl
	for spec in [
		[Loc.t("hdr_spd"), "000", " kt", "spd"],
		[Loc.t("hdr_alt"), "00000", " ft", "alt"],
		[Loc.t("hdr_vs"), "+0", " ft/min", "vs"],
		[Loc.t("hdr_hdg"), "000", " °", "hdg"]
	]:
		var p := _panel(tl)
		var vb := VBoxContainer.new()
		p.add_child(vb)
		_label(spec[0], 11, Color(0.55, 0.64, 0.72), vb)
		var hb := HBoxContainer.new()
		vb.add_child(hb)
		var v := _label(spec[1], 28, Color(0.5, 0.83, 1), hb)
		_label(spec[2], 12, Color(0.55, 0.64, 0.72), hb)
		ui[spec[3]] = v
	# 油门
	var tp := _panel(root)
	tp.position = Vector2(20, 116)
	ui.tp = tp
	var tvb := VBoxContainer.new()
	tvb.custom_minimum_size = Vector2(200, 0)
	tp.add_child(tvb)
	ui.thr_l = _label(Loc.t("thr_init"), 11, Color(0.55, 0.64, 0.72), tvb)
	var bar := ProgressBar.new()
	bar.max_value = 100
	bar.custom_minimum_size = Vector2(0, 10)
	bar.show_percentage = false
	tvb.add_child(bar)
	ui.thr = bar
	var sp := _panel(root)
	sp.position = Vector2(20, 162)
	ui.sp = sp
	var svb := VBoxContainer.new()
	sp.add_child(svb)
	ui.status = _label(Loc.t("status_init"), 12, Color(0.75, 0.86, 0.78), svb)
	var land_btn := Button.new()
	land_btn.text = Loc.t("btn_land")
	land_btn.add_theme_font_override("font", font)
	land_btn.add_theme_font_size_override("font_size", 13)
	land_btn.pressed.connect(func():
		if plane != null:
			plane.toggle_autoland())
	svb.add_child(land_btn)
	ui.land_btn = land_btn
	_label(Loc.t("sens_label"), 11, Color(0.55, 0.64, 0.72), svb)
	var sens := HSlider.new()
	sens.min_value = 0.4
	sens.max_value = 2.0
	sens.step = 0.05
	sens.value = 1.0
	sens.custom_minimum_size = Vector2(180, 18)
	sens.value_changed.connect(func(v: float):
		if plane != null:
			plane.mouse_sens_scale = v)
	svb.add_child(sens)
	ui.sens = sens
	ui.tip = _center_label("", 21, Color(1, 0.84, 0.35), root, -360, 250, 360, 292)
	ui.tip.visible = false
	# 警告 / 消息
	ui.warn = _center_label(Loc.t("warn_init"), 26, Color(1, 0.37, 0.34), root, -300, 120, 300, 168)
	ui.warn.visible = false
	ui.msg = _center_label("", 17, Color(1, 0.77, 0.37), root, -320, 196, 320, 238)
	ui.msg.visible = false
	# FPS（右上）
	ui.fps = _label("-- FPS", 12, Color(0.55, 0.64, 0.72), root)
	ui.fps.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_set_offsets(ui.fps, -180, 18, -20, 42)
	ui.fps.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	# 飞行数据：G 力 / 迎角 / 发动机 / 风 / 大湾区地标导航（右上）
	var fp := _panel(root)
	fp.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_set_offsets(fp, -365, 58, -20, 210)
	ui.fp = fp
	var fvb := VBoxContainer.new()
	fvb.add_theme_constant_override("separation", 3)
	fp.add_child(fvb)
	_label(Loc.t("fp_title"), 11, Color(0.5, 0.83, 1), fvb)
	ui.gload = _label("G  +1.0", 13, Color(0.75, 0.86, 0.78), fvb)
	ui.aoa2 = _label("AoA 0.0°   δe Trim +0.0°", 11, Color(0.62, 0.72, 0.80), fvb)
	ui.n2 = _label("N2 60.0%   EGT 480°C", 11, Color(0.62, 0.72, 0.80), fvb)
	ui.wind = _label("WIND 252° / 11 KT", 11, Color(0.62, 0.72, 0.80), fvb)
	ui.nav = _label("NAV · 维港 24km · 深圳机场 39km", 11, Color(0.52, 0.86, 0.96), fvb)
	# 操作提示（左下）
	var hp := _panel(root)
	hp.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	# 收窄到 PFD 屏左侧，避免遮住仪表
	_set_offsets(hp, 20, -250, 310, -20)
	ui.hp = hp
	var help := _label(Loc.t("help_panel"), 12, Color(0.62, 0.72, 0.80), hp)
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ui.cam = _label(Loc.t("cam_prefix") + Loc.t("view_0"), 12, Color(0.55, 0.64, 0.72), root)
	ui.cam.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_set_offsets(ui.cam, -260, -38, -20, -14)
	ui.cam.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	# GTA 风格右下角实景卫星小地图（自动识别香港 / 深圳 + 实时航迹 + 机场跑道 + Tab 缩放/转向）
	minimap = FlightMinimap.new()
	minimap.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_set_offsets(minimap, -288, -276, -20, -44)
	root.add_child(minimap)
	minimap.setup(plane, font)
	ui.minimap = minimap
	# 座舱交互中心准星点 + 悬停按钮标签（仅座舱视角显示，绝不遮挡仪表）
	var ret := Label.new()
	ret.text = "·"
	ret.add_theme_font_size_override("font_size", 24)
	ret.add_theme_color_override("font_color", Color(0.45, 0.88, 1.0, 0.65))
	ret.set_anchors_preset(Control.PRESET_CENTER)
	_set_offsets(ret, -10, -16, 10, 16)
	ret.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ret.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ret.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ret.visible = false
	root.add_child(ret)
	ui.reticle = ret
	var ctip_p := _panel(root)
	ctip_p.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_set_offsets(ctip_p, -220, -96, 220, -52)
	ctip_p.visible = false
	var ctip_l := _label("", 14, Color(0.55, 0.92, 1.0), ctip_p)
	ctip_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.ctip_p = ctip_p
	ui.ctip_l = ctip_l
	var chint := _label(Loc.t("chint"), 11, Color(0.70, 0.80, 0.88, 0.78), root)
	chint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_set_offsets(chint, 20, -34, 560, -12)
	chint.visible = false
	ui.chint = chint
	# 回放条（P 进入回放后显示）：播放/暂停 + 进度拖动 + 时间 + 倍速 + 退出
	var rp := _panel(root)
	rp.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_set_offsets(rp, -340, -86, 340, -40)
	rp.visible = false
	ui.replay_panel = rp
	var rh := HBoxContainer.new()
	rh.add_theme_constant_override("separation", 8)
	rp.add_child(rh)
	var rp_play := Button.new()
	rp_play.text = Loc.t("rp_pause")
	rp_play.custom_minimum_size = Vector2(56, 30)
	rp_play.add_theme_font_override("font", font)
	rp_play.add_theme_font_size_override("font_size", 13)
	rp_play.pressed.connect(func():
		if plane != null:
			plane.toggle_replay_play())
	rh.add_child(rp_play)
	ui.rp_play = rp_play
	ui.rp_cur = _label("0:00", 12, Color(0.75, 0.86, 0.92), rh)
	var rp_slider := HSlider.new()
	rp_slider.min_value = 0.0
	rp_slider.max_value = 100.0
	rp_slider.step = 0.01
	rp_slider.custom_minimum_size = Vector2(300, 24)
	rp_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rp_slider.drag_started.connect(func():
		if plane != null:
			plane.replay_scrubbing = true)
	rp_slider.drag_ended.connect(func(_v: bool):
		if plane != null:
			plane.replay_scrubbing = false
			plane.replay_time = rp_slider.value
			plane.replay_playing = false)
	rp_slider.value_changed.connect(func(v: float):
		if plane != null and plane.replay_scrubbing:
			plane.replay_time = v)
	rh.add_child(rp_slider)
	ui.rp_slider = rp_slider
	ui.rp_tot = _label("0:00", 12, Color(0.55, 0.64, 0.72), rh)
	var rp_speed := OptionButton.new()
	for sname in ["0.5x", "1x", "2x", "4x"]:
		rp_speed.add_item(sname)
	rp_speed.selected = 1
	rp_speed.add_theme_font_override("font", font)
	rp_speed.add_theme_font_size_override("font_size", 12)
	rp_speed.item_selected.connect(func(idx: int):
		if plane != null:
			plane.replay_speed = [0.5, 1.0, 2.0, 4.0][idx])
	rh.add_child(rp_speed)
	ui.rp_speed = rp_speed
	var rp_exit := Button.new()
	rp_exit.text = Loc.t("rp_exit")
	rp_exit.custom_minimum_size = Vector2(76, 30)
	rp_exit.add_theme_font_override("font", font)
	rp_exit.add_theme_font_size_override("font_size", 13)
	rp_exit.pressed.connect(func():
		if plane != null:
			plane.toggle_replay())
	rh.add_child(rp_exit)
	# 主菜单
	menu = CenterContainer.new()
	menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(menu)
	var card := _panel(menu)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	card.add_child(vb)
	# 语言选择（进入游戏时可选，中/英自适应命名按钮，选择会持久化）
	var lang_row := HBoxContainer.new()
	lang_row.add_theme_constant_override("separation", 10)
	vb.add_child(lang_row)
	var zh_btn := Button.new()
	zh_btn.text = "中文"
	zh_btn.custom_minimum_size = Vector2(110, 34)
	zh_btn.add_theme_font_override("font", font)
	zh_btn.add_theme_font_size_override("font_size", 15)
	zh_btn.disabled = Loc.lang == "zh"
	zh_btn.pressed.connect(func():
		Loc.set_lang("zh")
		get_tree().reload_current_scene())
	lang_row.add_child(zh_btn)
	var en_btn := Button.new()
	en_btn.text = "English"
	en_btn.custom_minimum_size = Vector2(110, 34)
	en_btn.add_theme_font_override("font", font)
	en_btn.add_theme_font_size_override("font_size", 15)
	en_btn.disabled = Loc.lang == "en"
	en_btn.pressed.connect(func():
		Loc.set_lang("en")
		get_tree().reload_current_scene())
	lang_row.add_child(en_btn)
	_label("FLIGHT SIMULATOR · GODOT ENGINE", 12, Color(0.5, 0.83, 1), vb)
	_label(Loc.t("menu_title"), 40, Color(0.86, 0.91, 0.95), vb)
	_label(Loc.t("menu_sub"), 14, Color(0.55, 0.64, 0.72), vb)
	_label(Loc.t("menu_help"), 14, Color(0.55, 0.64, 0.72), vb)
	_label(Loc.t("menu_tip"), 13, Color(1, 0.77, 0.37), vb)
	var btn := Button.new()
	btn.text = Loc.t("btn_start")
	btn.custom_minimum_size = Vector2(380, 52)
	btn.add_theme_font_override("font", font)
	btn.add_theme_font_size_override("font_size", 20)
	btn.pressed.connect(func():
		menu.visible = false
		if on_start.is_valid():
			on_start.call())
	vb.add_child(btn)
	menu.visible = true

func _fmt_time(sec: float) -> String:
	var s := int(sec)
	return "%d:%02d" % [s / 60, s % 60]

func flash(text: String) -> void:
	ui.msg.text = text
	ui.msg.visible = true
	msg_t = 2.6

func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.physical_keycode == KEY_H:
		help_visible = not help_visible
		if ui.has("hp"):
			ui.hp.visible = help_visible and int(_pv("cam_mode")) != 1
	elif k.physical_keycode == KEY_TAB:
		if is_instance_valid(minimap):
			if k.shift_pressed:
				minimap.toggle_north_up()
			else:
				minimap.cycle_zoom()
	elif k.physical_keycode == KEY_K:
		minimap_visible = not minimap_visible
		if is_instance_valid(minimap):
			minimap.visible = minimap_visible

# ---------- 自适应质量调节器（零重分配卡顿：严禁飞行中动态缩放渲染分辨率！） ----------
const GOV_DETAIL := [1.0, 0.72, 0.48, 0.30, 0.20, 0.14]
const GOV_RANGE := [1.0, 0.94, 0.86, 0.78, 0.70, 0.62]
const GOV_SHADOW := [520.0, 460.0, 380.0, 300.0, 220.0, 180.0]
const GOV_SIMPLE := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
const GOV_RES := [1.0, 1.0, 1.0, 1.0, 1.0, 1.0]  # 锁定 1.0 原生分辨率：彻底杜绝起飞/飞行中 Vulkan 帧缓冲重分配掉帧抖动！
var _gov_level := 0
var _gov_acc := 0.0
var _gov_frames := 0
var _gov_good_windows := 0
var _gov_checked := false
var _gov_off := false
var _gov_elapsed := 0.0
var _gov_big_checked := false
var _gov_last_change := -10.0

func _gov_apply() -> void:
	if plane != null and plane.world != null:
		plane.world.set_perf(GOV_DETAIL[_gov_level], GOV_RANGE[_gov_level], GOV_SHADOW[_gov_level], GOV_SIMPLE[_gov_level])

func _gov_update(delta: float) -> void:
	if not _gov_checked:
		_gov_checked = true
		_gov_off = OS.get_cmdline_user_args().has("--perf-off")
	if _gov_off:
		return
	_gov_elapsed += delta
	if _gov_elapsed < 3.0:
		return
	_gov_acc += delta
	_gov_frames += 1
	if _gov_acc < 1.0:
		return
	var avg := _gov_acc / float(maxi(_gov_frames, 1))
	_gov_acc = 0.0
	_gov_frames = 0
	# 仅持续跌破 46 FPS (>21.8ms) 时平滑微调阴影/细节距离，绝不在 55-60 FPS 区间来回跳档引起画面抖动！
	if avg > 0.0218 and _gov_level < GOV_DETAIL.size() - 1 and _gov_elapsed - _gov_last_change > 2.0:
		_gov_level += 1
		_gov_last_change = _gov_elapsed
		_gov_good_windows = 0
		_gov_apply()
	elif Engine.get_frames_per_second() >= 59 and _gov_level > 0:
		_gov_good_windows += 1
		if _gov_good_windows >= 4 and _gov_elapsed - _gov_last_change > 4.0:
			_gov_level -= 1
			_gov_last_change = _gov_elapsed
			_gov_good_windows = 0
			_gov_apply()
	else:
		_gov_good_windows = 0

func _process(delta: float) -> void:
	if plane == null:
		return
	# 每帧更新座舱悬停按钮提示（无延迟响应）
	if ui.has("ctip_p"):
		var in_ck := int(_pv("cam_mode")) == 1 and _pb("running")
		var hlabel := String(plane.get("hovered_ctrl_label")) if in_ck else ""
		ui.reticle.visible = in_ck and not _pb("mouse_freed")
		ui.chint.visible = in_ck and help_visible
		if not hlabel.is_empty():
			ui.ctip_l.text = Loc.t("click_prefix") + hlabel
			ui.ctip_p.visible = true
			ui.reticle.add_theme_color_override("font_color", Color(0.25, 1.0, 0.55, 0.95))
		else:
			ui.ctip_p.visible = false
			ui.reticle.add_theme_color_override("font_color", Color(0.45, 0.88, 1.0, 0.45))
	# 过载（法向过载 ny）：由速度变化在机体“上”轴的投影求比力，再除以 g
	var lv := _pv3("linear_velocity")
	if lv.length_squared() > 0.001:
		if _lv_valid and delta > 0.0001 and delta < 0.1:
			var acc := (lv - _prev_lv) / delta
			var up := _basis().y
			if up.length_squared() < 0.001:
				up = Vector3.UP
			up = up.normalized()
			var ny := (acc.dot(up) + 9.81 * up.y) / 9.81
			_g_load = lerpf(_g_load, clampf(ny, -3.0, 9.0), 0.12)
		_prev_lv = lv
		_lv_valid = true
	var t := float(Time.get_ticks_msec()) * 0.001
	tick += delta
	fps_tick += delta
	if msg_t > 0:
		msg_t -= delta
		if msg_t <= 0:
			ui.msg.visible = false
	if tick > 0.12:
		tick = 0
		var vel := _vel()
		var gs := vel.length()
		# 空速（IAS）：使用真实空气密度折算的指示空速（高空 IAS < TAS）
		var speed := _pv("airspeed", 0.0)
		if speed < 0.05:
			speed = gs
		var fm = plane.get("flight_model")
		var ias_ms := float(fm.ias) if (fm != null and float(fm.ias) > 0.5) else speed
		var spd_kt := ias_ms * 1.943844
		var alt_ft := maxf(0.0, _pos().y - AIRPORT_Y) * 3.28084
		var vs_fpm := vel.y * 196.8504
		ui.spd.text = "%03d" % roundi(spd_kt)
		ui.alt.text = "%05d" % roundi(alt_ft)
		ui.vs.text = ("+" if vs_fpm >= 0 else "") + "%d" % roundi(vs_fpm)
		ui.hdg.text = "%03d" % roundi(_heading())
		var thr := clampf(_pv("thr"), 0.0, 1.0)
		var rev := _pb("reverser")
		ui.thr.value = (72.0 if rev else thr * 100.0)
		ui.thr_l.text = (Loc.t("thr_rev_fmt") % roundi(_n1_disp() * 100)) if rev else (Loc.t("thr_fmt") % [roundi(thr * 100), roundi(_n1_disp() * 100)])
		# 视角名（常量可能无法通过 get() 读取，保留本地表兜底）
		var cam := int(_pv("cam_mode"))
		# 座舱视角：仪表都画在三块 PFD/ND/ENG 屏上，隐藏会遮挡仪表的平面 HUD 面板
		var cockpit := cam == 1
		for key in ["tl", "tp", "sp", "fp"]:
			if ui.has(key):
				ui[key].visible = not cockpit
		if ui.has("hp"):
			ui.hp.visible = help_visible and not cockpit
		if is_instance_valid(minimap):
			minimap.plane = plane
			minimap.visible = minimap_visible and not menu.visible
		ui.cam.text = Loc.t("cam_prefix") + Loc.t("view_%d" % clampi(cam, 0, 8))
		# 飞行数据
		var mach_v := float(fm.mach) if fm != null else 0.0
		var fuel_t := (float(fm.fuel_kg) / 1000.0) if fm != null else 48.0
		ui.gload.text = "G  %+.1f   M %.2f   FUEL %.1ft" % [_g_load, mach_v, fuel_t]
		ui.gload.add_theme_color_override("font_color", Color(1, 0.42, 0.36) if absf(_g_load) > 2.0 else Color(0.75, 0.86, 0.78))
		ui.aoa2.text = "AoA %.1f°   δe Trim %+.1f°" % [rad_to_deg(_pv("aoa")), rad_to_deg(_pv("pitch_trim"))]
		var n2v := _n2_pct()
		var egtv := _egt_c()
		var ffv := 900.0 + 11200.0 * pow(clampf((n2v - 60.0) / 40.0, 0.0, 1.0), 2.6)
		ui.n2.text = "N2 %.1f%%  EGT %.0f°C  FF %.0fkg/h" % [n2v, egtv, ffv]
		ui.n2.add_theme_color_override("font_color", Color(1, 0.42, 0.36) if egtv > 950.0 else Color(0.62, 0.72, 0.80))
		var wdir := fposmod(350.0 + 3.0 * sin(t * 0.13), 360.0)
		var wspd := _pv("wind_kn", 7.0)
		var tname := ""
		if plane != null and plane.world != null:
			tname = "  ·  " + plane.world.time_mode_name()
		ui.wind.text = "WIND %03d° / %.0f KT%s" % [roundi(wdir), wspd, tname]
		# 实时显示维多利亚港与深圳宝安机场的相对航向与距离，方便玩家随时巡航打卡两地
		if ui.has("nav"):
			var pp := _pos()
			var d_hk := Vector2(7800.0 - pp.x, -23500.0 - pp.z)
			var b_hk := roundi(fposmod(rad_to_deg(atan2(d_hk.x, -d_hk.y)), 360.0))
			var d_sz := Vector2(-39225.0 - pp.x, 73.0 - pp.z)
			var b_sz := roundi(fposmod(rad_to_deg(atan2(d_sz.x, -d_sz.y)), 360.0))
			if Loc.lang == "en":
				ui.nav.text = "HK %03d°/%.1fkm  ·  SZX %03d°/%.1fkm" % [b_hk, d_hk.length() * 0.001, b_sz, d_sz.length() * 0.001]
			else:
				ui.nav.text = "维港 %03d°/%.1fkm  ·  深圳机场 %03d°/%.1fkm" % [b_hk, d_hk.length() * 0.001, b_sz, d_sz.length() * 0.001]
		var gear_s := "DOWN" if _pb("gear_down", true) else "UP"
		var ap := _pb("autopilot")
		var ap_s := ""
		if ap:
			ap_s = Loc.t("ap_land") if int(_pv("ap_stage")) >= 10 else Loc.t("ap_takeoff")
		var rev_s := "  ·  REV" if _pb("reverser") else ""
		var sp_s := "  ·  SPD BRK" if _pv("spoiler_norm") > 0.2 else ""
		ui.status.text = Loc.t("status_fmt") % [
			roundi(_pv("flaps_deg")), gear_s, rad_to_deg(_pv("aoa")), sp_s, rev_s, ap_s]
		if _pv("landing_msg_t") > 0.0 and msg_t <= 0.0:
			var lgrade := String(plane.get("landing_grade"))
			ui.msg.text = "TOUCHDOWN -%d FPM  ·  %s" % [roundi(_pv("last_landing_fpm")), lgrade]
			ui.msg.visible = true
		var aoa := absf(_pv("aoa"))
		var stall := _pb("running") and speed > 8.0 and not _pb("on_ground") and aoa > _stall_aoa()
		ui.warn.visible = stall
		if stall:
			ui.warn.text = Loc.t("stall_fmt") % rad_to_deg(aoa)
		var spd_kmh := speed * 3.6
		if ap:
			ui.tip.visible = _pb("running") and not _pb("crashed")
			match int(_pv("ap_stage")):
				0:
					ui.tip.text = Loc.t("tip_to_0")
				1:
					ui.tip.text = Loc.t("tip_to_1")
				2:
					ui.tip.text = Loc.t("tip_to_2")
				10:
					ui.tip.text = Loc.t("tip_ld10")
				11:
					ui.tip.text = Loc.t("tip_ld11")
				12:
					ui.tip.text = Loc.t("tip_ld12")
				13:
					ui.tip.text = Loc.t("tip_ld13")
				_:
					ui.tip.text = Loc.t("tip_to_3")
		else:
			ui.tip.visible = _pb("running") and _pb("on_ground") and _pv("eng_n1") > 0.5 and spd_kmh > 250.0 and spd_kmh < 320.0
			ui.tip.text = Loc.t("tip_vr")
		var crashed := _pb("crashed")
		if crashed and not _was_crashed:
			flash(Loc.t("flash_crash"))
		_was_crashed = crashed
	if fps_tick > 0.5:
		fps_tick = 0
		ui.fps.text = "%d FPS" % Engine.get_frames_per_second()
	_gov_update(delta)
	# 回放条同步（状态在 plane，HUD 只显示并转发交互）
	if ui.has("replay_panel"):
		var rp: PanelContainer = ui.replay_panel
		rp.visible = plane.replay_active
		if plane.replay_active:
			var sl: HSlider = ui.rp_slider
			sl.max_value = maxf(plane.rec_clock, 0.01)
			if not plane.replay_scrubbing:
				sl.value = plane.replay_time
			ui.rp_cur.text = _fmt_time(plane.replay_time)
			ui.rp_tot.text = _fmt_time(plane.rec_clock)
			ui.rp_play.text = Loc.t("rp_pause") if plane.replay_playing else Loc.t("rp_play")
