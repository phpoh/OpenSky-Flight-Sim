extends Control
## 座舱仪表屏：波音 777 风格电子仪表（全部由代码绘制）
## PFD 主飞行显示 / ND 导航显示 / ENG 发动机显示
## 读数约定：IAS=kt，ALT=ft，VS=ft/min，HDG=°；与 hud.gd 完全一致。

var plane: FlightPlane
var mode := "PFD"
var font: Font

# ---------- 配色 ----------
const C_BG      := Color(0.018, 0.035, 0.052)
const C_SKY     := Color(0.17, 0.47, 0.76)
const C_GROUND  := Color(0.52, 0.36, 0.20)
const C_WHITE   := Color(0.93, 0.96, 0.99)
const C_CYAN    := Color(0.43, 0.83, 1.00)
const C_GREEN   := Color(0.28, 0.86, 0.50)
const C_AMBER   := Color(1.00, 0.76, 0.30)
const C_RED     := Color(1.00, 0.36, 0.32)
const C_MAGENTA := Color(0.92, 0.46, 0.92)
const C_DIM     := Color(0.40, 0.52, 0.62)
const C_PANEL   := Color(0.030, 0.062, 0.090, 0.94)
const C_GRID    := Color(0.12, 0.30, 0.36)
const C_ND_BG   := Color(0.015, 0.050, 0.045)

# 仪表比例系数
const PIX_RAD := 330.0   # 姿态：1 rad 对应像素
const PIX_KTS := 1.65    # 空速带：1 kt 对应像素
const PIX_FT  := 0.34    # 高度带：1 ft 对应像素
const PIX_HDG := 3.6     # 航向带：1 deg 对应像素

# 与 flight_model.ALPHA_STALL (0.26rad≈15°) 对应，全襟翼约 17°
const STALL_AOA := 0.26
# V 速度：与 plane.gd 的 AP_ROTATE_SPEED=78m/s≈152kt 对齐
const V1_KT := 142.0
const VR_KT := 152.0
const V2_KT := 162.0

func _ready() -> void:
	if ResourceLoader.exists("res://fonts/HiraginoSansGB.ttf"):
		font = load("res://fonts/HiraginoSansGB.ttf")
	if font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Menlo", "Consolas", "PingFang SC", "Noto Sans CJK SC", "monospace", "sans-serif"])
		font = sf
	mouse_filter = Control.MOUSE_FILTER_IGNORE

# ---------- 容错读取 plane（物理重构后字段可能缺失） ----------
func _num(name: String, default: float = 0.0) -> float:
	if plane == null:
		return default
	var v = plane.get(name)
	if v is float or v is int:
		return float(v)
	return default

func _bool(name: String, default: bool = false) -> bool:
	if plane == null:
		return default
	var v = plane.get(name)
	if v is bool:
		return v
	return default

func _vec(name: String) -> Vector3:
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

func _velocity() -> Vector3:
	var v := _vec("vel")
	if v.length_squared() < 0.001:
		v = _vec("linear_velocity")
	return v

func _pos() -> Vector3:
	var gp := _vec("global_position")
	if gp.length_squared() > 0.001:
		return gp
	return _vec("position")

func _speed_ms() -> float:
	return _velocity().length()

## 空速（相对空气，含风修正）；缺失时退回地速
func _airspeed_ms() -> float:
	if plane != null:
		var a = plane.get("airspeed")
		if (a is float or a is int) and float(a) > 0.01:
			return float(a)
	return _speed_ms()

func _alt_m() -> float:
	return maxf(0.0, _pos().y - 12.0)

func _n2_pct() -> float:
	# plane.gd 的真实 N2（_n2：慢车 60%、满油 100%），缺失时按油门近似
	if plane != null:
		var v = plane.get("_n2")
		if v is float or v is int:
			return clampf(float(v), 0.0, 100.0)
	return 60.0 + 40.0 * clampf(_num("eng_n1"), 0.0, 1.0)

func _n2_norm() -> float:
	return clampf((_n2_pct() - 60.0) / 40.0, 0.0, 1.0)

func _n1_disp() -> float:
	# 真实 GE90：慢车 N1≈30%、最大 100%；仿真的 eng_n1 是 0..1 推力指令
	return 0.30 + 0.70 * clampf(_num("eng_n1"), 0.0, 1.0)

func _egt_c() -> float:
	return 480.0 + 470.0 * _n2_norm()

func _stall_aoa() -> float:
	return STALL_AOA + clampf(_num("flaps_deg") / 30.0, 0.0, 1.0) * 0.04

func _heading() -> float:
	var fwd := -_basis().z
	return fposmod(rad_to_deg(atan2(fwd.x, -fwd.z)), 360.0)

func _wind() -> Array:
	# 与 plane.gd 的风场一致：地面风来向 350°、7 kt（带缓慢阵风）
	var spd := 7.0
	if plane != null:
		var w = plane.get("wind_kn")
		if w is float or w is int:
			spd = float(w)
	var t := float(Time.get_ticks_msec()) * 0.001
	return [fposmod(350.0 + 3.0 * sin(t * 0.13), 360.0), spd]

# ---------- 文本 / 基础图元 ----------
func _text(pos: Vector2, s: String, size: int, color: Color) -> void:
	draw_string(font, pos, s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)

func _textc(cx: float, y: float, s: String, size: int, color: Color) -> void:
	var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(font, Vector2(cx - w * 0.5, y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)

func _textr(rx: float, y: float, s: String, size: int, color: Color) -> void:
	var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(font, Vector2(rx - w, y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)

func _box(r: Rect2, fill: Color, border: Color, bw := 1.0) -> void:
	draw_rect(r, fill, true)
	if bw > 0.0:
		draw_rect(r, border, false, bw, true)

func _draw() -> void:
	if plane == null:
		return
	draw_rect(Rect2(0, 0, 512, 352), C_BG)
	match mode:
		"PFD":
			_draw_pfd()
		"ND":
			_draw_nd()
		"ENG":
			_draw_eng()

# =====================================================================
# PFD —— 主飞行显示器
# =====================================================================
func _draw_pfd() -> void:
	# 用机体轴直接求姿态，避免 get_euler() 在大航向角处的万向节简并
	var b := _basis()
	var fwd := -b.z
	var right := b.x
	var up := b.y
	var pitch := asin(clampf(fwd.y, -1.0, 1.0))          # + 抬头
	var bank := atan2(-right.y, up.y)                     # + 右压坡度
	# 座舱内的驾驶杆遮住屏幕中部偏右，姿态仪略左移保证关键信息可见
	var center := Vector2(224, 176)
	var spd_kt := maxf(0.0, _airspeed_ms() * 1.943844)
	var alt_ft := _alt_m() * 3.28084
	var vs_fpm := _velocity().y * 196.8504
	var hdg := _heading()
	var ap := _bool("autopilot")
	var stage := int(_num("ap_stage"))
	var aoa := absf(_num("aoa"))
	var stall := aoa > _stall_aoa()

	# ---- 姿态仪（随机体旋转的天空/地平线 + 俯仰梯 + 滚转刻度）----
	draw_set_transform(center, -bank)
	var off := pitch * PIX_RAD
	draw_rect(Rect2(-1400, -1400 + off, 2800, 1400), C_SKY)
	draw_rect(Rect2(-1400, off, 2800, 1400), C_GROUND)
	draw_line(Vector2(-1400, off), Vector2(1400, off), C_WHITE, 3.0, true)
	# 俯仰刻度：每 5° 一条，10° 带数字
	for d in range(-80, 81, 5):
		if d == 0:
			continue
		var y := off - deg_to_rad(float(d)) * PIX_RAD
		if absf(y - off) > 320.0:
			continue
		var major := (d % 10 == 0)
		var hw := 56.0 if major else 26.0
		var gap := 9.0 if major else 5.0
		draw_line(Vector2(-hw, y), Vector2(-gap, y), C_WHITE, 2.0 if major else 1.0, true)
		draw_line(Vector2(gap, y), Vector2(hw, y), C_WHITE, 2.0 if major else 1.0, true)
		if major:
			_text(Vector2(-50, y - 12), str(abs(d)), 14, C_WHITE)
			_text(Vector2(30, y - 12), str(abs(d)), 14, C_WHITE)
	# 滚转刻度环
	var rr := 96.0
	draw_arc(Vector2.ZERO, rr, deg_to_rad(-152.0), deg_to_rad(-28.0), 40, C_WHITE, 1.5, true)
	for a in [-60, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60]:
		var ang := -PI * 0.5 + deg_to_rad(float(a))
		var dir := Vector2(cos(ang), sin(ang))
		var tlen := 10.0 if (a == 0 or absf(a) == 30 or absf(a) == 60) else 5.0
		draw_line(dir * rr, dir * (rr + tlen), C_WHITE, 1.8, true)
	# 飞行路径矢量（FPV）
	var vv := _velocity()
	var sp := vv.length()
	if sp > 6.0:
		var gamma := asin(clampf(vv.y / sp, -1.0, 1.0))
		var fy := off - gamma * PIX_RAD
		if absf(fy - off) < 170.0:
			draw_arc(Vector2(0, fy), 8.0, 0.0, TAU, 20, C_GREEN, 2.0, true)
			draw_line(Vector2(-20, fy), Vector2(-9, fy), C_GREEN, 2.0, true)
			draw_line(Vector2(9, fy), Vector2(20, fy), C_GREEN, 2.0, true)
			draw_line(Vector2(0, fy - 16), Vector2(0, fy - 9), C_GREEN, 2.0, true)
	draw_set_transform(Vector2.ZERO)
	# 固定滚转指针
	draw_colored_polygon(PackedVector2Array([
		Vector2(center.x - 10, 60), Vector2(center.x + 10, 60), Vector2(center.x, 74)
	]), C_AMBER)

	# ---- 飞行指引仪引导杆（A/P 接通时；δe<0=抬头，故取负号）----
	if ap:
		var cmd_pitch := clampf(-_num("pitch_trim") * 320.0, -42.0, 42.0)
		var cy := center.y - cmd_pitch
		for s in [-1.0, 1.0]:
			var sv := float(s)
			var x0 := center.x + sv * 26.0
			draw_polyline(PackedVector2Array([
				Vector2(x0 + sv * 24.0, cy - 16.0),
				Vector2(x0 + sv * 8.0, cy + 4.0),
				Vector2(x0 - sv * 6.0, cy + 4.0)
			]), C_AMBER, 3.0, true)
		draw_line(Vector2(center.x - 10, center.y), Vector2(center.x + 10, center.y), C_AMBER, 1.0, true)

	_draw_pfd_modes(ap, stage, vs_fpm, stall)
	_draw_speed_tape(spd_kt, stall)
	_draw_alt_tape(alt_ft, vs_fpm)
	_draw_hdg_tape(hdg)

# ---- 顶部自动驾驶 / 飞行模式通告 ----
func _draw_pfd_modes(ap: bool, stage: int, vs_fpm: float, stall: bool) -> void:
	draw_rect(Rect2(0, 0, 512, 40), Color(0.02, 0.05, 0.07, 1.0), true)
	var items: Array = []
	items.append(["F/D", C_GREEN if ap else C_AMBER])
	items.append(["A/P", C_GREEN if ap else C_DIM])
	if ap:
		if stage >= 3:
			items.append(["ALT HOLD", C_GREEN])
			items.append(["HDG HOLD", C_CYAN])
		else:
			items.append(["HDG SEL", C_CYAN])
			items.append(["V/S %s" % ("+" if vs_fpm >= 0 else "-"), C_CYAN])
			if stage >= 2:
				items.append(["GEAR UP", C_AMBER])
	else:
		items.append(["HDG HOLD", C_DIM])
	var x := 12.0
	for it in items:
		var s: String = it[0]
		var col: Color = it[1]
		var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 16.0
		draw_rect(Rect2(x, 8, w, 24), Color(0.0, 0.0, 0.0, 0.40), true)
		draw_rect(Rect2(x, 8, w, 24), col, false, 1.0, true)
		_text(Vector2(x + 8, 26), s, 14, col)
		x += w + 8.0
	if stall:
		_box(Rect2(392, 6, 114, 28), Color(0.28, 0.0, 0.0, 0.92), C_RED, 2.0)
		_textc(449, 26, Loc.t("stall_short"), 16, C_RED)
	elif _bool("crashed"):
		_box(Rect2(432, 6, 74, 28), Color(0.28, 0.0, 0.0, 0.92), C_RED, 2.0)
		_textc(469, 26, "CRASH", 16, C_RED)

# ---- 左侧空速带 ----
func _draw_speed_tape(spd_kt: float, stall: bool) -> void:
	_box(Rect2(6, 52, 92, 250), C_PANEL, C_RED if stall else C_CYAN, 2.0 if stall else 1.0)
	_text(Vector2(14, 64), "IAS", 13, C_DIM)
	_textr(92, 64, "KT", 11, C_DIM)
	# 速度刻度（空速不显示负值）
	var s0 := maxi(0, int(floor((spd_kt - 80.0) / 10.0) * 10.0))
	for s in range(s0, int(spd_kt + 80.0), 10):
		var y := 176.0 - (float(s) - spd_kt) * PIX_KTS
		if y < 74.0 or y > 294.0:
			continue
		var major := (s % 20 == 0)
		draw_line(Vector2(76, y), Vector2(90 if major else 84, y), C_WHITE, 1.6 if major else 1.0, true)
		if major:
			_textr(72, y - 6, str(s), 13, C_WHITE)
	# V 速度标记（与 AP 抬轮速度 152kt 对齐）
	var vmarks: Array = [[V1_KT, "V1", C_WHITE], [VR_KT, "VR", C_GREEN], [V2_KT, "V2", C_GREEN]]
	for m in vmarks:
		var vy := 176.0 - (float(m[0]) - spd_kt) * PIX_KTS
		if vy > 74.0 and vy < 294.0:
			draw_line(Vector2(10, vy), Vector2(26, vy), m[2], 2.0, true)
			_text(Vector2(11, vy - 9), m[1], 11, m[2])
	# 当前值窗口
	_box(Rect2(14, 160, 76, 34), Color(0.02, 0.10, 0.14, 0.97), C_RED if stall else C_CYAN, 2.0)
	_textc(52, 186, "%03d" % roundi(spd_kt), 26, C_RED if stall else C_CYAN)

# ---- 右侧高度带 + 垂直速度 ----
func _draw_alt_tape(alt_ft: float, vs_fpm: float) -> void:
	_box(Rect2(414, 52, 92, 250), C_PANEL, C_CYAN)
	_text(Vector2(422, 64), "ALT", 13, C_DIM)
	_textr(502, 64, "FT", 11, C_DIM)
	# 高度刻度（每 100 ft）
	var a: float = floorf((alt_ft - 320.0) / 100.0) * 100.0
	while a < alt_ft + 320.0:
		var y := 176.0 - (a - alt_ft) * PIX_FT
		if y > 74.0 and y < 294.0:
			var major := (int(a) % 500 == 0)
			draw_line(Vector2(422, y), Vector2(438 if major else 431, y), C_WHITE, 1.6 if major else 1.0, true)
			if major:
				_text(Vector2(441, y - 6), str(maxi(0, roundi(a))), 12, C_WHITE)
		a += 100.0
	# 当前值窗口
	_box(Rect2(420, 160, 80, 34), Color(0.02, 0.10, 0.14, 0.97), C_CYAN, 2.0)
	_textc(460, 186, "%05d" % roundi(alt_ft), 25, C_CYAN)
	_textc(460, 278, "RA %d FT" % maxi(0, roundi(_num("agl"))), 10, C_GREEN)
	_textc(460, 294, "STD 1013", 11, C_DIM)
	# 垂直速度指示器 VSI
	_box(Rect2(402, 116, 12, 120), C_PANEL, C_DIM, 1.0)
	for k in [2, 1, 0, -1, -2]:
		var y := 176.0 - float(k) * 22.0
		draw_line(Vector2(406, y), Vector2(414, y), C_DIM, 1.0, true)
	var vy := clampf(vs_fpm / 1000.0, -2.5, 2.5) * 22.0
	draw_line(Vector2(399, 176.0 - vy), Vector2(417, 176.0 - vy), C_CYAN, 2.5, true)

# ---- 底部航向带 ----
func _draw_hdg_tape(hdg: float) -> void:
	_box(Rect2(96, 304, 320, 44), C_PANEL, C_CYAN)
	var h0 := int(floor((hdg - 48.0) / 5.0) * 5.0)
	for h in range(h0, int(hdg + 52.0), 5):
		var d := fposmod(float(h) - hdg + 180.0, 360.0) - 180.0
		var x := 256.0 + d * PIX_HDG
		if x < 102.0 or x > 410.0:
			continue
		var major := (h % 10 == 0)
		draw_line(Vector2(x, 335), Vector2(x, 346 if major else 341), C_WHITE, 1.4 if major else 1.0, true)
		if major:
			var hh := int(fposmod(float(h), 360.0))
			if hh == 0:
				hh = 360
			if hh % 90 == 0 and hh != 360:
				var letters := ["N", "E", "S", "W"]
				_textc(x, 329, letters[hh / 90], 14, C_CYAN)
			elif absf(x - 256.0) > 38.0:
				_textc(x, 329, "%03d" % hh, 11, C_WHITE)
	# 当前航向窗口
	_box(Rect2(226, 308, 60, 36), Color(0.02, 0.10, 0.14, 0.97), C_CYAN, 2.0)
	_textc(256, 335, "%03d" % roundi(hdg), 24, C_CYAN)
	# 航向选择游标（洋红）
	var sel := fposmod(float(roundi(hdg / 10.0) * 10), 360.0)
	var sd := fposmod(sel - hdg + 180.0, 360.0) - 180.0
	var bx := 256.0 + sd * PIX_HDG
	draw_colored_polygon(PackedVector2Array([
		Vector2(bx, 304), Vector2(bx - 6, 313), Vector2(bx + 6, 313)
	]), C_MAGENTA)

# =====================================================================
# ND —— 导航显示器（航向向上，气象/航点均为地理坐标）
# =====================================================================
func _nd_pos(center: Vector2, bearing: float, dist_nm: float, range_nm: float, radius: float) -> Vector2:
	var hdg := _heading()
	var rel := fposmod(bearing - hdg + 180.0, 360.0) - 180.0
	var a := -PI * 0.5 + deg_to_rad(rel)
	return center + Vector2(cos(a), sin(a)) * (clampf(dist_nm / range_nm, 0.0, 1.15) * radius)

func _nd_quad(p: Vector2, ang: float, w: float, h: float) -> PackedVector2Array:
	var f := Vector2(cos(ang), sin(ang))
	var s := Vector2(-f.y, f.x)
	return PackedVector2Array([
		p - f * (w * 0.5) - s * (h * 0.5),
		p + f * (w * 0.5) - s * (h * 0.5),
		p + f * (w * 0.5) + s * (h * 0.5),
		p - f * (w * 0.5) + s * (h * 0.5),
	])

func _draw_nd() -> void:
	var hdg := _heading()
	var spd_kt := maxf(0.0, _speed_ms() * 1.943844)
	var center := Vector2(256, 246)
	var radius := 164.0
	var range_nm := 40.0
	draw_rect(Rect2(0, 0, 512, 352), C_ND_BG, true)

	# 气象雷达 / 地形回波：按真方位/距离放置，随航向旋转
	var cells: Array = [
		[18.0, 17.0, 30.0, 16.0, Color(0.10, 0.55, 0.28, 0.30)],
		[27.0, 21.0, 16.0, 11.0, Color(1.00, 0.72, 0.20, 0.34)],
		[338.0, 29.0, 32.0, 18.0, Color(0.10, 0.55, 0.28, 0.26)],
		[329.0, 33.0, 14.0, 10.0, Color(1.00, 0.30, 0.26, 0.34)],
		[64.0, 34.0, 20.0, 12.0, Color(0.10, 0.55, 0.28, 0.22)],
	]
	for c in cells:
		var cp := _nd_pos(center, float(c[0]), float(c[1]), range_nm, radius)
		var rel := fposmod(float(c[0]) - hdg + 180.0, 360.0) - 180.0
		draw_colored_polygon(_nd_quad(cp, -PI * 0.5 + deg_to_rad(rel), float(c[2]), float(c[3])), c[4])

	# 距离圈
	for r in [41.0, 82.0, 123.0, 164.0]:
		draw_arc(center, r, 0.0, TAU, 64, Color(0.16, 0.42, 0.32, 0.9), 1.0, true)
		_text(Vector2(center.x + r + 4.0, center.y - 5.0), str(roundi(r / radius * range_nm)), 10, C_DIM)

	# 方位圈刻度（随航向旋转）
	for h in range(0, 360, 5):
		var rel := fposmod(float(h) - hdg + 180.0, 360.0) - 180.0
		if absf(rel) > 100.0:
			continue
		var ang := -PI * 0.5 + deg_to_rad(rel)
		var dir := Vector2(cos(ang), sin(ang))
		var major := (h % 10 == 0)
		var inner := radius - (12.0 if major else 6.0)
		draw_line(center + dir * inner, center + dir * radius, C_GREEN if major else C_DIM, 1.6 if major else 1.0, true)
		if h % 90 == 0:
			var letters := ["N", "E", "S", "W"]
			var lp := center + dir * (radius - 28.0)
			_textc(lp.x, lp.y + 6, letters[int(h / 90)], 16, C_CYAN)
		elif major and h % 30 == 0:
			var lp2 := center + dir * (radius - 27.0)
			_textc(lp2.x, lp2.y + 5, "%02d" % int(h / 10), 12, C_GREEN)
	draw_arc(center, radius, 0.0, TAU, 80, C_GREEN, 1.5, true)

	# 粤港澳大湾区实时航路点（根据飞机当前世界坐标实时换算方位与海里距离！）
	var ppos := Vector3.ZERO
	if plane != null:
		ppos = plane.global_position
	var dyn_pts: Array = []
	for wp_d in WorldGBA.WAYPOINTS:
		var tpos: Vector3 = wp_d["pos"]
		var dx := tpos.x - ppos.x
		var dz := tpos.z - ppos.z
		var dist_nm := sqrt(dx * dx + dz * dz) / 1852.0
		var brg := fposmod(rad_to_deg(atan2(dx, -dz)), 360.0)
		dyn_pts.append([brg, dist_nm, String(wp_d["id"])])
	var last := center
	for w in dyn_pts:
		var wp := _nd_pos(center, float(w[0]), float(w[1]), range_nm, radius)
		if String(w[2]) in ["VHHH", "VHARB", "SZBAY", "ZGSZ"]:
			draw_line(last, wp, Color(0.28, 0.86, 0.50, 0.68), 1.4, true)
			last = wp
	for w in dyn_pts:
		var wp := _nd_pos(center, float(w[0]), float(w[1]), range_nm, radius)
		if wp.y < 50.0 or wp.y > 320.0 or wp.x < 12.0 or wp.x > 500.0:
			continue
		var is_apt: bool = String(w[2]) in ["VHHH", "ZGSZ"]
		var col := C_MAGENTA if is_apt else C_CYAN
		draw_colored_polygon(PackedVector2Array([
			wp + Vector2(0, -5), wp + Vector2(5, 0), wp + Vector2(0, 5), wp + Vector2(-5, 0)
		]), col)
		_text(Vector2(wp.x + 8, wp.y - 9), String(w[2]), 11, col)
		_text(Vector2(wp.x + 8, wp.y + 3), "%.1fNM" % float(w[1]), 9, C_DIM)

	# 航向选择游标（洋红三角，位于方位圈上）
	var sel := fposmod(float(roundi(hdg / 10.0) * 10), 360.0)
	var srel := fposmod(sel - hdg + 180.0, 360.0) - 180.0
	var sang := -PI * 0.5 + deg_to_rad(srel)
	var sdir := Vector2(cos(sang), sin(sang))
	var sp := center + sdir * (radius - 8.0)
	draw_colored_polygon(PackedVector2Array([
		sp + sdir * 10.0,
		sp - sdir * 6.0 + Vector2(-6, -6),
		sp - sdir * 6.0 + Vector2(6, 6)
	]), C_MAGENTA)

	# 固定航向指针 + 本机符号
	draw_colored_polygon(PackedVector2Array([
		Vector2(248, 62), Vector2(264, 62), Vector2(256, 82)
	]), C_CYAN)
	draw_polyline(PackedVector2Array([
		Vector2(230, 260), Vector2(256, 242), Vector2(282, 260)
	]), C_WHITE, 3.0, true)
	draw_line(Vector2(240, 254), Vector2(272, 254), C_WHITE, 2.0, true)

	# 风向箭头（与 HUD 同一时间函数）
	var wind := _wind()
	var wrel := fposmod(float(wind[0]) - hdg + 180.0, 360.0) - 180.0
	var wa := -PI * 0.5 + deg_to_rad(wrel)
	var wp0 := Vector2(456, 62)
	draw_arc(wp0, 14.0, 0.0, TAU, 20, C_DIM, 1.0, true)
	draw_line(wp0, wp0 + Vector2(cos(wa), sin(wa)) * 18.0, C_CYAN, 2.0, true)
	_text(Vector2(410, 82), "WIND %03d/%02dKT" % [roundi(wind[0]), roundi(wind[1])], 10, C_CYAN)

	# 读数框
	draw_rect(Rect2(8, 8, 138, 24), Color(0, 0, 0, 0.42), true)
	_text(Vector2(14, 25), "HDG " + ("%03d" % roundi(hdg)), 16, C_CYAN)
	draw_rect(Rect2(366, 8, 138, 24), Color(0, 0, 0, 0.42), true)
	_textr(498, 25, "GS " + ("%03d KT" % roundi(spd_kt)), 15, C_GREEN)

	# 底部状态条
	draw_rect(Rect2(0, 326, 512, 26), Color(0.0, 0.04, 0.03, 0.88), true)
	_text(Vector2(12, 344), "RANGE %d NM" % roundi(range_nm), 13, C_GREEN)
	_text(Vector2(140, 344), "MAP MODE", 13, C_DIM)
	_text(Vector2(248, 344), "WX + TERRAIN", 13, C_AMBER)
	_text(Vector2(400, 344), "GS %d KT" % roundi(spd_kt), 13, C_CYAN)

# =====================================================================
# ENG —— 发动机显示（上 EICAS）
# =====================================================================
func _draw_eng() -> void:
	var n1 := _n1_disp()
	var n2 := _n2_pct()
	var n2n := _n2_norm()
	var egt := _egt_c()
	draw_rect(Rect2(0, 0, 512, 352), Color(0.015, 0.032, 0.045), true)
	draw_rect(Rect2(0, 0, 512, 32), Color(0.03, 0.07, 0.10), true)
	_text(Vector2(12, 23), "ENGINE  GE90-115B", 17, C_CYAN)
	if egt > 950.0:
		_textr(500, 23, "EGT HIGH", 16, C_RED)
	else:
		_textr(500, 23, "N1 SET AUTO", 12, C_DIM)

	_draw_n1_gauge(132.0, 116.0, n1, n2, "1")
	_draw_n1_gauge(380.0, 116.0, clampf(n1 * 0.99 + 0.004, 0.0, 1.0), clampf(n2 - 0.4, 0.0, 100.0), "2")

	draw_line(Vector2(12, 192), Vector2(500, 192), C_GRID, 1.0, true)
	_text(Vector2(12, 207), "SECONDARY ENGINE DATA", 12, C_DIM)
	_eng_params(14.0, 212.0, n1, n2, "ENG 1")
	_eng_params(262.0, 212.0, n1, n2 - 0.4, "ENG 2")

func _draw_n1_gauge(cx: float, cy: float, n1: float, n2: float, label: String) -> void:
	var r := 72.0
	var a0 := deg_to_rad(135.0)
	var span := deg_to_rad(270.0)
	# 底弧 + 当前 N1 弧
	draw_arc(Vector2(cx, cy), r, a0, a0 + span, 48, Color(0.10, 0.22, 0.28), 10.0, true)
	var col := C_GREEN if n1 <= 0.85 else (C_AMBER if n1 <= 0.95 else C_RED)
	draw_arc(Vector2(cx, cy), r, a0, a0 + span * n1, 48, col, 10.0, true)
	# 刻度 0 - 100（0/100 端点只留刻度线，避免与表内数字读数重叠）
	for i in range(0, 11):
		var a := a0 + span * float(i) / 10.0
		var d := Vector2(cos(a), sin(a))
		draw_line(Vector2(cx, cy) + d * (r - 13.0), Vector2(cx, cy) + d * (r - 5.0), C_WHITE, 1.5, true)
		if i % 2 == 0 and i != 0 and i != 10:
			var lp := Vector2(cx, cy) + d * (r - 27.0)
			_textc(lp.x, lp.y + 4, str(i * 10), 11, C_DIM)
	# N1 指针（白，粗）+ N2 指针（青，细短）；指针只画外圈，中心留给数字读数
	var pa := a0 + span * n1
	var pd := Vector2(cos(pa), sin(pa))
	draw_line(Vector2(cx, cy) + pd * 52.0, Vector2(cx, cy) + pd * (r - 16.0), C_WHITE, 2.5, true)
	var na := a0 + span * clampf(n2 / 100.0, 0.0, 1.0)
	var nd := Vector2(cos(na), sin(na))
	draw_line(Vector2(cx, cy) + nd * 52.0, Vector2(cx, cy) + nd * (r - 34.0), C_CYAN, 1.5, true)
	# 数字读数
	_textc(cx, cy - 18, "%02d" % roundi(n1 * 100.0), 30, col)
	_textc(cx, cy + 8, "N1 %", 10, C_DIM)
	_textc(cx, cy + 28, "N2 %.1f %%" % n2, 11, C_CYAN)
	_textc(cx, cy + 44, "ENG " + label, 11, C_CYAN)

func _eng_params(x: float, y: float, n1: float, n2: float, title: String) -> void:
	var n2n := clampf((n2 - 60.0) / 40.0, 0.0, 1.0)
	var egt := 480.0 + 470.0 * n2n
	var ff := 900.0 + 11200.0 * pow(n2n, 2.6)
	var oil := 42.0 + 18.0 * n2n
	var vib := 0.2 + 0.5 * n2n
	var egt_col := C_WHITE
	if egt > 950.0:
		egt_col = C_RED
	elif egt > 900.0:
		egt_col = C_AMBER
	_box(Rect2(x, y, 236, 134), Color(0.02, 0.05, 0.07, 0.92), C_GRID, 1.0)
	_text(Vector2(x + 8, y + 18), title, 14, C_CYAN)
	_param(x + 8, y + 42, "N2", "%.1f %%" % n2, C_GREEN)
	_param(x + 8, y + 64, "EGT", "%.0f C" % egt, egt_col)
	_param(x + 8, y + 86, "FF", "%.0f kg/h" % ff, C_CYAN)
	_param(x + 8, y + 108, "OIL P", "%.0f psi" % oil, C_WHITE)
	_param(x + 8, y + 128, "VIB", "%.2f ips" % vib, C_DIM)

func _param(x: float, y: float, label: String, value: String, col: Color) -> void:
	_text(Vector2(x, y), label, 12, C_DIM)
	_textr(x + 216, y, value, 13, col)
