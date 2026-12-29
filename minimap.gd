class_name FlightMinimap
extends Control
## GTA 风格右下角实景卫星小地图 + 深港实时区域识别（香港 / 深圳 + 精确片区）
## ---------------------------------------------------------------------------
## - 实景 72km 粤港澳大湾区战术卫星图（含 3D 地形阴影、海岸线高光、深港分界虚线）
## - 默认 GTA 航向朝上模式（地图随飞机转弯丝滑旋转，支持点击/Tab 切换缩放与正北朝上）
## - 自动随高度/空速平滑缩放（起降近景清晰看 3 条跑道，巡航远景同时看香港+深圳全貌）
## - 顶部醒目「香港 / 深圳」双色徽章 + 实时片区名，越过深圳湾/深圳河瞬间自动切换
## - 实时航迹尾线 + 机场跑道矢量 + 重要地标与边缘吸附方向标 + 自动降落 ILS 进近航线

const TERRAIN_SIZE := 72000.0
const TERRAIN_OFFSET := Vector2(-14000.0, -12000.0)
const MIN_WORLD_X := -50000.0
const MIN_WORLD_Z := -48000.0

# 真实 GPS 转换的深港分界线（珠江口 → 后海湾/深圳湾大桥中点 → 落马洲 → 罗湖 → 沙头角 → 大鹏湾）
const HK_SZ_BORDER := [
	Vector2(-15070.2,   8372.2),
	Vector2(-17537.6,   -952.0),
	Vector2(-18492.4,  -8324.2),
	Vector2(-19050.4, -14290.0),
	Vector2(-18898.8, -20690.0),
	Vector2(-18845.1, -26367.2),
	Vector2(-19287.9, -31546.9),
	Vector2(-17367.4, -37637.8),
	Vector2(-13026.1, -43656.2),
	Vector2( -5583.5, -51119.0),
]

# 香港 / 深圳核心片区实时地理定位表
const DISTRICTS := [
	{"sz": false, "sub_zh": "赤鱲角 · 香港机场", "sub_en": "Chek Lap Kok · VHHH", "pos": Vector2(-712, -104)},
	{"sz": false, "sub_zh": "大屿山 · 东涌",     "sub_en": "Lantau · Tung Chung", "pos": Vector2(2139, -1891)},
	{"sz": false, "sub_zh": "大屿山",            "sub_en": "Lantau Island",       "pos": Vector2(4533, 215)},
	{"sz": false, "sub_zh": "青马大桥 · 青衣",   "sub_en": "Tsing Ma · Tsing Yi", "pos": Vector2(-696, -17017)},
	{"sz": false, "sub_zh": "屯门",              "sub_en": "Tuen Mun",            "pos": Vector2(-8009, -8012)},
	{"sz": false, "sub_zh": "元朗 · 天水围",     "sub_en": "Yuen Long",           "pos": Vector2(-12209, -14627)},
	{"sz": false, "sub_zh": "西九龙 · ICC",      "sub_en": "West Kowloon · ICC",  "pos": Vector2(5935, -24505)},
	{"sz": false, "sub_zh": "维多利亚港 · 中环", "sub_en": "Victoria Harbour",    "pos": Vector2(8671, -23158)},
	{"sz": false, "sub_zh": "太平山 · 香港岛",   "sub_en": "HK Island · Peak",    "pos": Vector2(10475, -22194)},
	{"sz": false, "sub_zh": "启德 · 东九龙",     "sub_en": "East Kowloon",        "pos": Vector2(6280, -28807)},
	{"sz": false, "sub_zh": "沙田 · 新界",       "sub_en": "Sha Tin · NT",        "pos": Vector2(-613, -29452)},
	{"sz": true,  "sub_zh": "宝安国际机场 ZGSZ", "sub_en": "Bao'an Airport ZGSZ", "pos": Vector2(-39271, 54)},
	{"sz": true,  "sub_zh": "前海 · 宝安中心",   "sub_en": "Qianhai · Bao'an",    "pos": Vector2(-27244, -4687)},
	{"sz": true,  "sub_zh": "蛇口 · 太子湾",     "sub_en": "Shekou",              "pos": Vector2(-19428, -5164)},
	{"sz": true,  "sub_zh": "深圳湾 · 南山",     "sub_en": "Shenzhen Bay",        "pos": Vector2(-22204, -9531)},
	{"sz": true,  "sub_zh": "福田中心 CBD",      "sub_en": "Futian CBD",          "pos": Vector2(-20833, -20833)},
	{"sz": true,  "sub_zh": "罗湖中心",          "sub_en": "Luohu",               "pos": Vector2(-20303, -27336)},
	{"sz": true,  "sub_zh": "龙华 · 坂田",       "sub_en": "Longhua",             "pos": Vector2(-31569, -22295)},
	{"sz": true,  "sub_zh": "盐田 · 大小梅沙",   "sub_en": "Yantian",             "pos": Vector2(-19300, -40144)},
]

# 重要航空与城市地标（机场带边缘吸附方向标）
const PINS := [
	{"zh": "香港机场", "en": "VHHH",  "pos": Vector2(0.0, 0.0),          "airport": true,  "col": Color(0.28, 0.96, 0.78)},
	{"zh": "深圳机场", "en": "ZGSZ",  "pos": Vector2(-39225.0, 73.0),    "airport": true,  "col": Color(1.00, 0.76, 0.28)},
	{"zh": "维港",     "en": "HKG",   "pos": Vector2(7800.0, -23500.0),  "airport": false, "col": Color(0.42, 0.88, 1.00)},
	{"zh": "青马",     "en": "TSING", "pos": Vector2(-790.0, -16810.0),  "airport": false, "col": Color(0.68, 0.88, 1.00)},
	{"zh": "深圳湾",   "en": "SZBAY", "pos": Vector2(-22247.0, -9243.0), "airport": false, "col": Color(1.00, 0.82, 0.44)},
	{"zh": "福田平安", "en": "FUTIAN","pos": Vector2(-20722.0, -20779.0),"airport": false, "col": Color(1.00, 0.72, 0.34)},
]

# 跑道矢量（中心点、半长m、航向角rad，用于清晰高亮香港+深圳全 6 条跑道）
const RUNWAYS := [
	{"c": Vector2(0.0, 0.0),         "hl": 1300.0, "yaw": 0.0},
	{"c": Vector2(-1730.0, -35.0),   "hl": 1900.0, "yaw": 0.0426},
	{"c": Vector2(-3303.0, 1313.0),  "hl": 1725.0, "yaw": 0.0426},
	{"c": Vector2(-39225.0, 73.0),   "hl": 1700.0, "yaw": -1.3895},
	{"c": Vector2(-39723.0, 1795.0), "hl": 1900.0, "yaw": -1.3895},
	{"c": Vector2(-40561.0, 2510.0), "hl": 1800.0, "yaw": -1.3895},
]

var plane: FlightPlane
var font: Font
var map_tex: Texture2D

var zoom_mode := 0          # 0=AUTO动态, 1=近景10km, 2=中景24km, 3=全景52km
var north_up := false       # false=GTA航向朝上, true=正北朝上
var _span_m := 12000.0      # 当前平滑视场宽度 (m)
var _trail: PackedVector2Array = PackedVector2Array()
var _last_trail_p := Vector2(1e9, 1e9)
var _redraw_t := 0.0
var _smooth_hdg := 0.0
var _hdg_init := false

var _canvas: Control
var _badge_bg: StyleBoxFlat
var _frame_sb: StyleBoxFlat
var _lbl_city: Label
var _lbl_dist: Label
var _lbl_mode: Label
var _is_sz := false


func setup(p_plane: FlightPlane, p_font: Font) -> void:
	plane = p_plane
	font = p_font
	if ResourceLoader.exists("res://assets/terrain/minimap_gba.png"):
		map_tex = load("res://assets/terrain/minimap_gba.png")
	elif ResourceLoader.exists("res://assets/terrain/satellite.jpg"):
		map_tex = load("res://assets/terrain/satellite.jpg")
	_build_ui()


func _build_ui() -> void:
	custom_minimum_size = Vector2(268, 232)
	mouse_filter = Control.MOUSE_FILTER_STOP
	tooltip_text = "左键点击切换缩放 / 右键切换航向朝上或正北朝上 (Tab)"

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	_frame_sb = StyleBoxFlat.new()
	_frame_sb.bg_color = Color(0.032, 0.055, 0.092, 0.86)
	_frame_sb.border_color = Color(0.24, 0.84, 0.78, 0.62)
	_frame_sb.set_border_width_all(2)
	_frame_sb.set_corner_radius_all(12)
	_frame_sb.set_content_margin_all(6)
	panel.add_theme_stylebox_override("panel", _frame_sb)
	add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 5)
	vb.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(vb)

	# 顶部深港位置状态条：[香港/深圳 亮色徽章] [片区名] ... [缩放/模式]
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 6)
	hdr.mouse_filter = Control.MOUSE_FILTER_PASS
	vb.add_child(hdr)

	var badge_p := PanelContainer.new()
	badge_p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge_bg = StyleBoxFlat.new()
	_badge_bg.bg_color = Color(0.06, 0.56, 0.50, 0.95)
	_badge_bg.set_corner_radius_all(5)
	_badge_bg.content_margin_left = 7
	_badge_bg.content_margin_right = 7
	_badge_bg.content_margin_top = 1
	_badge_bg.content_margin_bottom = 1
	badge_p.add_theme_stylebox_override("panel", _badge_bg)
	hdr.add_child(badge_p)

	_lbl_city = Label.new()
	_lbl_city.text = "香港"
	if font != null:
		_lbl_city.add_theme_font_override("font", font)
	_lbl_city.add_theme_font_size_override("font_size", 12)
	_lbl_city.add_theme_color_override("font_color", Color(0.98, 1.0, 1.0))
	_lbl_city.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge_p.add_child(_lbl_city)

	_lbl_dist = Label.new()
	_lbl_dist.text = "赤鱲角 · 香港机场"
	_lbl_dist.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lbl_dist.clip_text = true
	if font != null:
		_lbl_dist.add_theme_font_override("font", font)
	_lbl_dist.add_theme_font_size_override("font_size", 11)
	_lbl_dist.add_theme_color_override("font_color", Color(0.84, 0.92, 0.98))
	_lbl_dist.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hdr.add_child(_lbl_dist)

	_lbl_mode = Label.new()
	_lbl_mode.text = "AUTO"
	if font != null:
		_lbl_mode.add_theme_font_override("font", font)
	_lbl_mode.add_theme_font_size_override("font_size", 10)
	_lbl_mode.add_theme_color_override("font_color", Color(0.55, 0.78, 0.92))
	_lbl_mode.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hdr.add_child(_lbl_mode)

	# 裁切地图画布（纯 GPU 2D 绘制，零 SubViewport 开销！）
	_canvas = Control.new()
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.clip_contents = true
	_canvas.mouse_filter = Control.MOUSE_FILTER_PASS
	_canvas.draw.connect(_draw_map)
	vb.add_child(_canvas)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			cycle_zoom()
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			toggle_north_up()
			accept_event()


func cycle_zoom() -> void:
	zoom_mode = (zoom_mode + 1) % 4
	if is_instance_valid(_canvas):
		_canvas.queue_redraw()


func toggle_north_up() -> void:
	north_up = not north_up
	if is_instance_valid(_canvas):
		_canvas.queue_redraw()


## 根据真实深港分界折线判断任意坐标位于深圳（true）还是香港（false）
static func is_in_shenzhen(wp: Vector2) -> bool:
	var n := HK_SZ_BORDER.size()
	if wp.y >= HK_SZ_BORDER[0].y:
		return wp.x < HK_SZ_BORDER[0].x
	if wp.y <= HK_SZ_BORDER[n - 1].y:
		return wp.x < HK_SZ_BORDER[n - 1].x
	for i in n - 1:
		var a: Vector2 = HK_SZ_BORDER[i]
		var b: Vector2 = HK_SZ_BORDER[i + 1]
		if wp.y <= a.y and wp.y >= b.y:
			var t := clampf((a.y - wp.y) / maxf(a.y - b.y, 0.001), 0.0, 1.0)
			var bx := lerpf(a.x, b.x, t)
			return wp.x < bx
	return false


func _update_region_banner(wp: Vector2) -> void:
	_is_sz = is_in_shenzhen(wp)
	var best_d := 1e18
	var best_sub := ""
	var use_en := (Loc.lang == "en")
	for d in DISTRICTS:
		if bool(d["sz"]) != _is_sz:
			continue
		var dist := wp.distance_to(d["pos"] as Vector2)
		if dist < best_d:
			best_d = dist
			best_sub = String(d["sub_en"] if use_en else d["sub_zh"])
	# 远离陆地海域提示
	if best_d > 14500.0:
		best_sub = "Pearl River Estuary" if use_en else "珠江口海域"
	if _is_sz:
		_lbl_city.text = "SZ" if use_en else "深圳"
		_badge_bg.bg_color = Color(0.86, 0.50, 0.08, 0.96)
		_frame_sb.border_color = Color(0.98, 0.68, 0.24, 0.68)
	else:
		_lbl_city.text = "HK" if use_en else "香港"
		_badge_bg.bg_color = Color(0.05, 0.58, 0.52, 0.96)
		_frame_sb.border_color = Color(0.24, 0.86, 0.80, 0.64)
	_lbl_dist.text = best_sub
	var m_txt := ""
	match zoom_mode:
		0: m_txt = "%.0fkm" % (_span_m * 0.001)
		1: m_txt = "10km"
		2: m_txt = "24km"
		_: m_txt = "52km"
	_lbl_mode.text = ("%s·N" if north_up else "%s") % m_txt


func _process(delta: float) -> void:
	if plane == null or not is_instance_valid(_canvas):
		return
	var p3 := plane.global_position
	var wp := Vector2(p3.x, p3.z)
	# 动态 GTA 缩放：跑道/低空 9.5km 看清跑道与航站楼，爬升高速自动平滑拉远至 32km 同览深港！
	var target_span := 12000.0
	match zoom_mode:
		0:
			var alt_agl := maxf(0.0, p3.y - 12.0)
			var spd := plane.linear_velocity.length()
			target_span = clampf(9500.0 + alt_agl * 16.0 + maxf(0.0, spd - 40.0) * 140.0, 9500.0, 38000.0)
		1: target_span = 10000.0
		2: target_span = 24000.0
		_: target_span = 52000.0
	_span_m = lerpf(_span_m, target_span, clampf(delta * 3.5, 0.0, 1.0))

	# 平滑地图航向角（防短时抖动）
	var fwd := -plane.global_basis.z
	var raw_hdg := atan2(fwd.x, -fwd.z)  # 0 = -Z (07R 跑道正前方)，右转为正
	if not _hdg_init:
		_smooth_hdg = raw_hdg
		_hdg_init = true
	else:
		_smooth_hdg = lerp_angle(_smooth_hdg, raw_hdg, clampf(delta * 8.0, 0.0, 1.0))

	# 记录飞行航迹（重置/瞬移时自动清空）
	if _last_trail_p.distance_to(wp) > 1200.0:
		_trail.clear()
		_last_trail_p = wp
		_trail.append(wp)
	elif _last_trail_p.distance_to(wp) > 180.0:
		_trail.append(wp)
		_last_trail_p = wp
		if _trail.size() > 160:
			_trail.remove_at(0)

	# 15 Hz 流畅重绘（丝滑旋转且零座舱帧率影响）
	_redraw_t += delta
	if _redraw_t >= 0.066:
		_redraw_t = 0.0
		_update_region_banner(wp)
		_canvas.queue_redraw()


func _world_to_canvas(wp: Vector2, plane_wp: Vector2, pivot: Vector2, px_per_m: float, rot: float) -> Vector2:
	var d := (wp - plane_wp) * px_per_m
	return pivot + d.rotated(rot)


func _draw_map() -> void:
	if plane == null or not is_instance_valid(_canvas):
		return
	var sz := _canvas.size
	if sz.x < 10.0 or sz.y < 10.0:
		return
	var p3 := plane.global_position
	var plane_wp := Vector2(p3.x, p3.z)
	# GTA 经典焦点：航向朝上时飞机略偏下（58%），前方视野更大；正北朝上时居中
	var pivot := Vector2(sz.x * 0.5, sz.y * (0.50 if north_up else 0.58))
	var px_per_m := sz.x / maxf(_span_m, 2000.0)
	# Godot 2D 中 +Y 向下，对应世界 +Z；航向 raw_hdg = atan2(fwd.x, -fwd.z) 顺时针为正，
	# 因此将地图逆时针旋转 (-_smooth_hdg) 即可让机头方向始终正指屏幕上方的 -Y！
	# 注：正北朝上时旋转 +73.5°（地图原点 -Z 朝向真航向 073.5°，逆时针转 73.5° 让正北指向上方）
	var rot := deg_to_rad(73.5) if north_up else (-_smooth_hdg)

	# 1. 深海战术背景底色
	_canvas.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.042, 0.105, 0.180, 1.0), true)

	# 2. 旋转并绘制 72km 实景战术卫星图（单次 GPU 纹理调用，零卡顿！）
	if map_tex != null:
		var map_px := TERRAIN_SIZE * px_per_m
		var top_left_rel := (Vector2(MIN_WORLD_X, MIN_WORLD_Z) - plane_wp) * px_per_m
		_canvas.draw_set_transform(pivot, rot, Vector2.ONE)
		_canvas.draw_texture_rect(map_tex, Rect2(top_left_rel, Vector2(map_px, map_px)), false)
		_canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# 3. 柔和暗角渐变框，增强 GTA 雷达质感
	_canvas.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.02, 0.05, 0.09, 0.16), true)

	# 4. 香港 / 深圳 区域水印大字（一眼区分左右/上下哪边是香港哪边是深圳！）
	if font != null:
		var hk_lbl := "HONG KONG" if Loc.lang == "en" else "香  港"
		var sz_lbl := "SHENZHEN" if Loc.lang == "en" else "深  圳"
		var p_hk := _world_to_canvas(Vector2(1800.0, -14000.0), plane_wp, pivot, px_per_m, rot)
		var p_sz := _world_to_canvas(Vector2(-26500.0, -14500.0), plane_wp, pivot, px_per_m, rot)
		if p_hk.x > -40 and p_hk.x < sz.x + 40 and p_hk.y > -20 and p_hk.y < sz.y + 20:
			_canvas.draw_string(font, p_hk - Vector2(22, 0), hk_lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.45, 0.96, 0.88, 0.42))
		if p_sz.x > -40 and p_sz.x < sz.x + 40 and p_sz.y > -20 and p_sz.y < sz.y + 20:
			_canvas.draw_string(font, p_sz - Vector2(22, 0), sz_lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1.0, 0.80, 0.36, 0.44))

	# 5. 高亮全 6 条机场跑道矢量（香港 VHHH 3 条 + 深圳 ZGSZ 3 条）
	for rw in RUNWAYS:
		var rc: Vector2 = rw["c"]
		var hl: float = float(rw["hl"])
		var ry: float = float(rw["yaw"])
		var dir2 := Vector2(-sin(ry), -cos(ry))
		var p0 := _world_to_canvas(rc - dir2 * hl, plane_wp, pivot, px_per_m, rot)
		var p1 := _world_to_canvas(rc + dir2 * hl, plane_wp, pivot, px_per_m, rot)
		if (p0.x >= -20 and p0.x <= sz.x + 20 and p0.y >= -20 and p0.y <= sz.y + 20) or (p1.x >= -20 and p1.x <= sz.x + 20 and p1.y >= -20 and p1.y <= sz.y + 20):
			_canvas.draw_line(p0, p1, Color(0.10, 0.14, 0.18, 0.92), 4.2, true)
			_canvas.draw_line(p0, p1, Color(0.95, 0.98, 1.0, 0.92), 1.8, true)

	# 6. 自动降落激活时绘制品红色 ILS 延长中线航道
	if plane.autopilot and plane.ap_stage >= 10:
		var rc3 := plane.ap_rwy_center
		var rf3 := plane.ap_rwy_fwd
		var rc2 := Vector2(rc3.x, rc3.z)
		var rf2 := Vector2(rf3.x, rf3.z).normalized()
		var ils_a := _world_to_canvas(rc2 - rf2 * (plane.ap_rwy_half_len + 9000.0), plane_wp, pivot, px_per_m, rot)
		var ils_b := _world_to_canvas(rc2 + rf2 * plane.ap_rwy_half_len, plane_wp, pivot, px_per_m, rot)
		_canvas.draw_line(ils_a, ils_b, Color(1.0, 0.34, 0.84, 0.85), 2.0, true)

	# 7. 实时飞行航迹尾迹（青色渐变流光）
	if _trail.size() >= 2:
		var pts := PackedVector2Array()
		pts.resize(_trail.size() + 1)
		for i in _trail.size():
			pts[i] = _world_to_canvas(_trail[i], plane_wp, pivot, px_per_m, rot)
		pts[_trail.size()] = pivot
		_canvas.draw_polyline(pts, Color(0.24, 0.92, 1.0, 0.72), 2.0, true)

	# 8. 城市地标 + 机场边缘吸附方向标（GTA 雷达核心体验：飞再远也一眼知道香港/深圳机场在哪个方向！）
	var margin := 14.0
	for pin in PINS:
		var pw: Vector2 = pin["pos"]
		var col: Color = pin["col"]
		var is_ap: bool = bool(pin["airport"])
		var sp := _world_to_canvas(pw, plane_wp, pivot, px_per_m, rot)
		var inside := sp.x >= margin and sp.x <= sz.x - margin and sp.y >= margin and sp.y <= sz.y - margin
		var lbl := String(pin["en"] if Loc.lang == "en" else pin["zh"])
		if inside:
			if is_ap:
				# 菱形航空枢纽图标
				var dm := PackedVector2Array([
					sp + Vector2(0, -5.5), sp + Vector2(5.5, 0),
					sp + Vector2(0, 5.5),  sp + Vector2(-5.5, 0),
				])
				_canvas.draw_colored_polygon(dm, Color(0.05, 0.09, 0.14, 0.95))
				_canvas.draw_polyline(PackedVector2Array([dm[0], dm[1], dm[2], dm[3], dm[0]]), col, 1.8, true)
			else:
				_canvas.draw_circle(sp, 3.2, Color(0.05, 0.09, 0.14, 0.9))
				_canvas.draw_circle(sp, 2.2, col)
			if font != null:
				_canvas.draw_string(font, sp + Vector2(7, 4), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.02, 0.04, 0.07, 0.92))
				_canvas.draw_string(font, sp + Vector2(6, 3), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, col)
		elif is_ap:
			# 机场在视野外时，将其吸附到小地图内缘 + 指向箭头 + 距离公里数！
			var vdir := sp - pivot
			var sx := ((sz.x * 0.5 - margin) / maxf(absf(vdir.x), 0.001)) if absf(vdir.x) > 0.001 else 1e9
			var sy := ((sz.y * 0.5 - margin) / maxf(absf(vdir.y), 0.001)) if absf(vdir.y) > 0.001 else 1e9
			# 用 pivot 到四边的真实距离做精确边框交点
			var tx_p := (sz.x - margin - pivot.x) / vdir.x if vdir.x > 0.001 else ((margin - pivot.x) / vdir.x if vdir.x < -0.001 else 1e9)
			var ty_p := (sz.y - margin - pivot.y) / vdir.y if vdir.y > 0.001 else ((margin - pivot.y) / vdir.y if vdir.y < -0.001 else 1e9)
			var t_edge := minf(tx_p, ty_p)
			var ep := pivot + vdir * clampf(t_edge, 0.0, 1.0)
			var nd := vdir.normalized()
			var perp := Vector2(-nd.y, nd.x)
			var tri := PackedVector2Array([ep + nd * 5.0, ep - nd * 4.0 + perp * 4.0, ep - nd * 4.0 - perp * 4.0])
			_canvas.draw_colored_polygon(tri, col)
			if font != null:
				var km := plane_wp.distance_to(pw) * 0.001
				var tag := "%s %.0fkm" % [lbl, km]
				var tx := clampf(ep.x - 24.0, 6.0, sz.x - 68.0)
				var ty := clampf(ep.y + (13.0 if ep.y < sz.y * 0.5 else -6.0), 14.0, sz.y - 6.0)
				_canvas.draw_string(font, Vector2(tx + 1, ty + 1), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.02, 0.04, 0.07, 0.95))
				_canvas.draw_string(font, Vector2(tx, ty), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, col)

	# 9. 玩家波音 777 居中图标 + 前向扇形航向视锥
	var ac_rot := (deg_to_rad(73.5) + _smooth_hdg) if north_up else 0.0
	var cone_l := pivot + Vector2(0, -34).rotated(ac_rot - 0.36)
	var cone_r := pivot + Vector2(0, -34).rotated(ac_rot + 0.36)
	_canvas.draw_colored_polygon(PackedVector2Array([pivot, cone_l, cone_r]), Color(0.42, 0.90, 1.0, 0.16))

	# 精致白色客机剪影（机头 + 后掠双翼 + 平尾，带暗色外描边在任何卫星地景上都极清晰！）
	var jet_pts := [
		Vector2( 0.0, -9.5), Vector2( 1.5, -3.0), Vector2( 9.0,  2.5), Vector2( 9.0,  4.2),
		Vector2( 1.5,  1.2), Vector2( 1.2,  6.2), Vector2( 4.2,  8.2), Vector2( 4.2,  9.4),
		Vector2( 0.0,  8.2), Vector2(-4.2,  9.4), Vector2(-4.2,  8.2), Vector2(-1.2,  6.2),
		Vector2(-1.5,  1.2), Vector2(-9.0,  4.2), Vector2(-9.0,  2.5), Vector2(-1.5, -3.0),
	]
	var poly := PackedVector2Array()
	var poly_sh := PackedVector2Array()
	for jp in jet_pts:
		var rp: Vector2 = pivot + jp.rotated(ac_rot)
		poly.append(rp)
		poly_sh.append(rp + Vector2(1.0, 1.4))
	_canvas.draw_colored_polygon(poly_sh, Color(0.0, 0.0, 0.0, 0.72))
	_canvas.draw_colored_polygon(poly, Color(0.98, 1.0, 1.0, 0.98))

	# 10. GTA 边缘正北「N」指北徽标（始终沿小地图边缘精准指向真北！）
	var north_dir := Vector2(0.0, -1.0) if north_up else Vector2(0.0, -1.0).rotated(-_smooth_hdg - deg_to_rad(73.5))
	var tx_n := (sz.x - 11.0 - pivot.x) / north_dir.x if north_dir.x > 0.001 else ((11.0 - pivot.x) / north_dir.x if north_dir.x < -0.001 else 1e9)
	var ty_n := (sz.y - 11.0 - pivot.y) / north_dir.y if north_dir.y > 0.001 else ((11.0 - pivot.y) / north_dir.y if north_dir.y < -0.001 else 1e9)
	var np := pivot + north_dir * minf(tx_n, ty_n)
	_canvas.draw_circle(np, 7.5, Color(0.04, 0.07, 0.12, 0.92))
	_canvas.draw_arc(np, 7.5, 0.0, TAU, 16, Color(0.96, 0.34, 0.30, 0.92), 1.4, true)
	if font != null:
		_canvas.draw_string(font, np + Vector2(-4.0, 4.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.92, 0.90))

	# 11. 内框细描边
	_canvas.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.65, 0.85, 0.98, 0.18), false, 1.0)
