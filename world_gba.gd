class_name WorldGBA
extends RefCounted
## ===========================================================================
## 粤港澳大湾区实景建筑 & 标志性地标 & 深圳宝安国际机场 (ZGSZ) 构建模块
## ---------------------------------------------------------------------------
## 1. 二进制加载 ~20,000+ 栋真实 OpenStreetMap 香港+深圳 3D 建筑（<25ms），
##    采用“立面+屋顶一体 UV 图集”的 4 种定制低面建筑模型（零额外屋顶 MultiMesh 批），
##    配合 2 级距离分块 MultiMesh（天际线高楼 30km 可见 / 城区街区 9km 可见），
##    在 Intel Iris Plus 上以极低开销展现密密麻麻的真实香港+深圳城市天际线！
## 2. 精准 GPS 坐标放置标志性手造地标：
##    - 香港：VHHH 真实 Y 形 T1 / 中场客运廊 / 港珠澳大桥口岸 / 青马大桥 /
##            汲水门大桥 / 昂船洲大桥 / 环球贸易广场 ICC(484m) / 国际金融中心 2IFC(415m) /
##            中银大厦(367m) / 中环广场(374m) / 中环中心(346m) / 香港会展中心 HKCEC /
##            太平山凌霄阁 / 葵涌货柜码头（彩色货柜+龙门吊）
##    - 深圳：深圳湾公路大桥 / 华润大厦·春笋(392m) / 平安金融中心(599m) /
##            京基100(442m) / 地王大厦(384m)
## 3. 完整可起降的深圳宝安国际机场 (ZGSZ / SZX)：
##    - 三条真实跑道（15/33, 16L/34R, 16R/34L）带完整物理碰撞与灯光标线
##    - 标志性“大飞鱼”T3 航站楼 + X 形卫星厅 + 空管塔台 + 停场客机
## ===========================================================================

const ZGSZ_Y := 6.0
const BUILDINGS_BIN := "res://assets/terrain/buildings_gba.bin"

# 关键航点（供 HUD / 座舱 ND 导航雷达 / 视角参考实时读取）
const WAYPOINTS := [
	{"id": "VHHH",   "zh": "香港机场 VHHH",   "en": "Hong Kong VHHH",     "pos": Vector3(0.0, 12.0, 0.0)},
	{"id": "TSINGM", "zh": "青马大桥",        "en": "Tsing Ma Bridge",    "pos": Vector3(-790.0, 65.0, -16810.0)},
	{"id": "VHARB",  "zh": "香港维多利亚港",  "en": "Victoria Harbour",   "pos": Vector3(7800.0, 20.0, -23500.0)},
	{"id": "SZBAY",  "zh": "深圳湾·春笋",     "en": "Shenzhen Bay CBD",   "pos": Vector3(-22247.0, 20.0, -9243.0)},
	{"id": "SZFT",   "zh": "深圳福田·平安",   "en": "Shenzhen Futian",    "pos": Vector3(-20722.0, 20.0, -20779.0)},
	{"id": "ZGSZ",   "zh": "深圳宝安机场",    "en": "Shenzhen SZX/ZGSZ",  "pos": Vector3(-39225.0, 6.0, 73.0)},
]


static func build_all(w: FlightWorld) -> void:
	build_osm_buildings(w)
	build_vhhh_extra_runways(w)
	build_vhhh_real_terminals(w)
	build_hk_bridges(w)
	build_hk_victoria_harbour(w)
	build_kwai_chung_port(w)
	build_sz_bridge_and_skyline(w)
	build_szx_airport(w)
	build_airport_fleet(w)


## ===========================================================================
## 建筑级写实 PBR 贴图材质（诺曼·福斯特肋状银顶 / 蓝玻幕墙 / 机库瓦楞钢板）
## ===========================================================================
static func make_terminal_roof_mat(w: FlightWorld) -> StandardMaterial3D:
	const N := 256
	var img := Image.create(N, N, false, Image.FORMAT_RGB8)
	for py in N:
		for px in N:
			# 标志性赤鱲角机场弧形肋状铝合金屋顶面板 + 采光天窗条 + 接缝阴影
			var bay := px % 32
			var panel_v := py % 16
			var n := (_h2(float(px) * 0.35, float(py) * 0.35) - 0.5) * 0.035
			var v := 0.84 + 0.05 * sin(float(bay) / 32.0 * PI) + n
			var col := Color(v * 0.96, v * 0.98, minf(1.0, v * 1.01))
			if bay < 2 or bay >= 30:
				col = Color(0.54, 0.58, 0.62)
			elif bay >= 13 and bay <= 18:
				# 顶部狭长采光玻璃天窗带
				col = Color(0.52, 0.66, 0.78)
			elif panel_v == 0:
				col *= 0.90
			img.set_pixel(px, py, col)
	img.generate_mipmaps()
	var m := StandardMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(img)
	m.albedo_color = Color.WHITE
	m.roughness = 0.34
	m.metallic = 0.34
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(0.025, 0.025, 0.025)
	m.texture_repeat = true
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


static func make_terminal_glass_mat(w: FlightWorld, tint := Color(0.84, 0.92, 0.98)) -> Material:
	const N := 256
	var img := Image.create(N, N, false, Image.FORMAT_RGB8)
	var emis := Image.create(N, N, false, Image.FORMAT_RGB8)
	for py in N:
		for px in N:
			var gx := px % 16
			var gy := py % 32
			var is_mullion := (gx < 2 or gy < 3)
			var is_slab := (py % 64) < 7
			if is_slab:
				img.set_pixel(px, py, Color(0.68, 0.72, 0.76))
			elif is_mullion:
				img.set_pixel(px, py, Color(0.52, 0.57, 0.62))
			else:
				var sky_grad := 0.78 + 0.22 * (1.0 - float(gy) / 32.0)
				var jitter := (_h2(float(px / 16), float(py / 32)) - 0.5) * 0.12
				var gcol := Color(
					clampf((0.22 + jitter * 0.4) * sky_grad, 0.08, 0.65),
					clampf((0.40 + jitter * 0.5) * sky_grad, 0.16, 0.78),
					clampf((0.58 + jitter * 0.5) * sky_grad, 0.26, 0.92)
				)
				img.set_pixel(px, py, gcol)
				# 候机厅内部暖白灯光（日落/暮色自动亮起）
				var warm := 0.72 + 0.28 * _h2(float(px / 16) + 7.0, float(py / 32) + 3.0)
				emis.set_pixel(px, py, Color(1.0 * warm, 0.88 * warm, 0.66 * warm))
	img.generate_mipmaps()
	emis.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	var etex := ImageTexture.create_from_image(emis)
	var bshader := load("res://shaders/building.gdshader") as Shader
	if bshader != null:
		var sm := ShaderMaterial.new()
		sm.shader = bshader
		sm.set_shader_parameter("albedo_tex", tex)
		sm.set_shader_parameter("emission_tex", etex)
		sm.set_shader_parameter("tint_color", tint)
		sm.set_shader_parameter("use_vertex_color", 0.0)
		sm.set_shader_parameter("roughness_wall", 0.42)
		sm.set_shader_parameter("roughness_glass", 0.12)
		sm.set_shader_parameter("metallic_glass", 0.44)
		sm.set_shader_parameter("glass_bias", 0.06)
		sm.set_shader_parameter("ao_strength", 0.10)
		sm.set_shader_parameter("has_roof_band", 0.0)
		sm.set_shader_parameter("world_facade_uv", 1.0)
		sm.set_shader_parameter("emission_energy", 0.0)
		w._building_smats.append(sm)
		return sm
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.albedo_color = tint
	m.roughness = 0.16
	m.metallic = 0.38
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(0.05, 0.05, 0.05)
	m.emission_enabled = true
	m.emission_texture = etex
	m.emission_energy_multiplier = 0.0
	w._facade_mats.append(m)
	return m


static func make_hangar_wall_mat(w: FlightWorld) -> StandardMaterial3D:
	const N := 128
	var img := Image.create(N, N, false, Image.FORMAT_RGB8)
	for py in N:
		for px in N:
			var rib := sin(float(px) * PI * 0.5) * 0.045
			var band := 0.90 if (py % 32) < 2 else 1.0
			var v := clampf((0.76 + rib) * band, 0.52, 0.90)
			img.set_pixel(px, py, Color(v * 0.97, v * 0.99, minf(1.0, v * 1.02)))
	img.generate_mipmaps()
	var m := StandardMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(img)
	m.albedo_color = Color.WHITE
	m.roughness = 0.48
	m.metallic = 0.28
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(0.08, 0.08, 0.08)
	m.texture_repeat = true
	return m


# ===========================================================================
# 1. 一体化“立面+屋顶图集”低面建筑模型 + 真实 OSM 大湾区城市建筑群
# ===========================================================================

## 生成带屋顶图集区的现代玻璃/混凝土立面贴图：
##   V in [0.00, 0.18]: 真实深灰砾石屋顶 + 女儿墙 + 空调冷却机组（绝不发光！）
##   V in [0.18, 1.00]: 精细玻璃幕墙 / 香港高层住宅窗格（配对齐黄昏暖光亮窗图）
static func _make_building_atlas(cols: int, rows: int, vseed: int, glass_style: bool) -> Array:
	const W := 256
	const H := 320
	const ROOF_H := 56
	var img := Image.create(W, H, false, Image.FORMAT_RGB8)
	var emis := Image.create(W, H, false, Image.FORMAT_RGB8)

	# 上部 0..ROOF_H: 逼真深灰水泥/碎石屋顶 + 女儿墙边线 + 中央机电箱阴影
	for py in ROOF_H:
		var edge_y := mini(py, ROOF_H - 1 - py)
		for px in W:
			var edge_x := mini(px, W - 1 - px)
			var parapet := (edge_x < 6 or edge_y < 4)
			var n := _h2(px * 0.25 + vseed, py * 0.25)
			var rv := (0.48 if parapet else 0.29) + (n - 0.5) * 0.07
			# 屋顶中央机电房/水箱阴影块，俯视不再是一马平川的纯色块
			if px > 72 and px < 148 and py > 14 and py < 38:
				rv = 0.42 + (n - 0.5) * 0.05
			elif px > 148 and px < 164 and py > 18 and py < 44:
				rv = 0.18
			elif px > 176 and px < 218 and py > 16 and py < 32:
				rv = 0.38
			img.set_pixel(px, py, Color(rv, rv * 0.99, rv * 0.97))

	# 下部 ROOF_H..H: 建筑立面窗格
	var fh := H - ROOF_H
	var bw := maxi(4, W / cols)
	var bh := maxi(4, fh / rows)
	for by in rows:
		var floor_band := (by % 5 == 0)
		for bx in cols:
			var base := (0.70 if glass_style else 0.84) + 0.09 * _h2(bx + vseed, by + vseed * 3)
			var wall := base * (0.86 if floor_band else 1.0)
			var wr := _h2(bx + 19 + vseed, by + 31)
			var lit := _h2(bx * 3 + 11 + vseed, by * 5 + 17) > (0.44 if glass_style else 0.52)
			var warm_lit := _h2(bx * 7 + vseed, by * 11) > 0.35
			var glass: Color
			if glass_style:
				if wr > 0.72:
					glass = Color(0.46, 0.62, 0.78)
				elif wr > 0.35:
					glass = Color(0.28, 0.42, 0.58)
				else:
					glass = Color(0.20, 0.32, 0.46)
			else:
				if wr > 0.76:
					glass = Color(0.50, 0.64, 0.76)
				elif wr > 0.38:
					glass = Color(0.36, 0.48, 0.60)
				else:
					glass = Color(0.44, 0.46, 0.49)
			var y0 := ROOF_H + by * bh
			var y1 := mini(H, y0 + bh)
			var x0 := bx * bw
			var x1 := mini(W, x0 + bw)
			var mw := maxi(1, bw / (7 if glass_style else 5))
			var mh := maxi(1, bh / (6 if glass_style else 4))
			for py in range(y0, y1):
				var ly := py - y0
				var my := mini(ly, (y1 - y0) - 1 - ly)
				for px in range(x0, x1):
					var lx := px - x0
					var mx := mini(lx, (x1 - x0) - 1 - lx)
					var is_win := (mx >= mw and my >= mh)
					if is_win:
						img.set_pixel(px, py, glass)
						if lit:
							var lc := Color(1.0, 0.84, 0.56) if warm_lit else Color(0.86, 0.93, 1.0)
							emis.set_pixel(px, py, lc)
					else:
						img.set_pixel(px, py, Color(wall, wall, wall * 0.98))

	img.generate_mipmaps()
	emis.generate_mipmaps()
	return [ImageTexture.create_from_image(img), ImageTexture.create_from_image(emis)]


static func _atlas_material(w: FlightWorld, cols: int, rows: int, vseed: int, glass_style: bool, rough: float, metal: float) -> Material:
	var pair := _make_building_atlas(cols, rows, vseed, glass_style)
	var bshader := load("res://shaders/building.gdshader") as Shader
	if bshader != null:
		var sm := ShaderMaterial.new()
		sm.shader = bshader
		sm.set_shader_parameter("albedo_tex", pair[0])
		sm.set_shader_parameter("emission_tex", pair[1])
		sm.set_shader_parameter("tint_color", Color.WHITE)
		sm.set_shader_parameter("use_vertex_color", 1.0)
		sm.set_shader_parameter("roughness_wall", rough)
		sm.set_shader_parameter("roughness_glass", 0.14 if glass_style else 0.24)
		sm.set_shader_parameter("metallic_glass", maxf(metal, 0.34) if glass_style else 0.20)
		sm.set_shader_parameter("glass_bias", 0.05 if glass_style else 0.0)
		sm.set_shader_parameter("ao_strength", 0.30)
		sm.set_shader_parameter("emission_energy", 0.0)
		w._building_smats.append(sm)
		return sm
	var m := StandardMaterial3D.new()
	m.albedo_texture = pair[0]
	m.albedo_color = Color.WHITE
	m.roughness = rough
	m.metallic = metal
	m.vertex_color_use_as_albedo = true
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	m.emission_enabled = true
	m.emission_texture = pair[1]
	m.emission_energy_multiplier = 0.0
	w._facade_mats.append(m)
	return m


## 辅助：向 SurfaceTool 添加一个底面在 y0、顶面在 y1 的矩形体（四壁映射立面 UV，顶面映射屋顶 UV，省底面！）
static func _st_add_prism(st: SurfaceTool, cx: float, cz: float, sx: float, sz: float, y0: float, y1: float, v_top := 0.19, v_bot := 1.0) -> void:
	var x0 := cx - sx * 0.5; var x1 := cx + sx * 0.5
	var z0 := cz - sz * 0.5; var z1 := cz + sz * 0.5
	# Godot 正面顺时针绕序（从外部看）：4 个立面 + 1 个顶面（共 10 个三角形，无底面！）
	var sides := [
		[Vector3(x0, y0, z1), Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y0, z1), Vector3(0, 0, 1)],
		[Vector3(x1, y0, z0), Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(x0, y0, z0), Vector3(0, 0, -1)],
		[Vector3(x1, y0, z1), Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x1, y0, z0), Vector3(1, 0, 0)],
		[Vector3(x0, y0, z0), Vector3(x0, y1, z0), Vector3(x0, y1, z1), Vector3(x0, y0, z1), Vector3(-1, 0, 0)],
	]
	for s in sides:
		var n: Vector3 = s[4]
		var q := [s[0], s[1], s[2], s[3]]
		var uvs := [Vector2(0, v_bot), Vector2(0, v_top), Vector2(1, v_top), Vector2(1, v_bot)]
		for idx in [0, 1, 2, 0, 2, 3]:
			st.set_normal(n)
			st.set_uv(uvs[idx])
			st.add_vertex(q[idx])
	# 顶面映射到图集屋顶区域 V in [0.01, 0.16]
	var rq := [Vector3(x0, y1, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1), Vector3(x0, y1, z1)]
	var ruv := [Vector2(0.02, 0.01), Vector2(0.98, 0.01), Vector2(0.98, 0.16), Vector2(0.02, 0.16)]
	for idx in [0, 1, 2, 0, 2, 3]:
		st.set_normal(Vector3.UP)
		st.set_uv(ruv[idx])
		st.add_vertex(rq[idx])


## 建筑原型 0：香港经典十字形 / 和谐式高层住宅塔楼（20 三角形，极高辨识度！）
static func _mesh_hk_cruciform() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_st_add_prism(st, 0.0, 0.0, 1.0, 0.48, 0.0, 1.0)
	_st_add_prism(st, 0.0, 0.0, 0.48, 1.0, 0.0, 1.0)
	# 顶部小型电梯机房核
	_st_add_prism(st, 0.0, 0.0, 0.34, 0.34, 1.0, 1.06, 0.02, 0.15)
	return st.commit()


## 建筑原型 1：现代退台玻璃幕墙写字楼（主塔 + 顶部收分退台，仅 20 三角形）
static func _mesh_glass_tower() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_st_add_prism(st, 0.0, 0.0, 1.0, 1.0, 0.0, 0.84)
	_st_add_prism(st, 0.0, 0.0, 0.72, 0.72, 0.84, 1.0, 0.22, 0.55)
	return st.commit()


## 建筑原型 2/3：高效一体化屋顶城市建筑体（仅 10 三角形，零额外屋顶实例！）
static func _mesh_roof_box() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_st_add_prism(st, 0.0, 0.0, 1.0, 1.0, 0.0, 1.0)
	return st.commit()


static func build_osm_buildings(w: FlightWorld) -> void:
	if not FileAccess.file_exists(BUILDINGS_BIN):
		return
	var f := FileAccess.open(BUILDINGS_BIN, FileAccess.READ)
	if f == null:
		return
	var magic := f.get_32()
	if magic != 0x47424142:
		f.close()
		return
	var count := f.get_32()
	if count <= 0:
		f.close()
		return

	# 16 色真实粤港澳城市色调（前 5 现代玻璃蓝银金 / 中 6 香港暖白象牙粉米 / 后 5 工业浅灰）
	var pal := [
		Color(0.76, 0.88, 0.98), Color(0.84, 0.90, 0.96), Color(0.70, 0.84, 0.92),
		Color(0.92, 0.88, 0.78), Color(0.78, 0.82, 0.88),
		Color(0.96, 0.94, 0.89), Color(0.98, 0.91, 0.83), Color(0.92, 0.86, 0.80),
		Color(0.88, 0.91, 0.90), Color(0.95, 0.89, 0.85), Color(0.90, 0.90, 0.88),
		Color(0.86, 0.88, 0.90), Color(0.82, 0.84, 0.86), Color(0.90, 0.88, 0.84),
		Color(0.80, 0.84, 0.88), Color(0.88, 0.86, 0.82),
	]

	# 按 [tier (0=urban 9km, 1=skyline 30km)][archetype 0..3] 分组收集，再按网格分块合批
	var trans_g: Array = []
	var cols_g: Array = []
	for k in 8:
		trans_g.append([])
		cols_g.append([])

	for _i in count:
		var bx := f.get_float()
		var bz := f.get_float()
		var by := f.get_float()
		var bw := f.get_float()
		var bh := f.get_float()
		var bd := f.get_float()
		var yaw := f.get_float()
		var arch := f.get_8() & 3
		var pidx := f.get_8() % pal.size()
		var tier := 1 if f.get_8() > 0 else 0
		var _flags := f.get_8()

		var bucket := tier * 4 + arch
		# 稍微埋入地形 3.5 m 防止斜坡建筑悬空
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(bw, bh + 3.5, bd))
		trans_g[bucket].append(Transform3D(basis, Vector3(bx, by - 3.5, bz)))
		cols_g[bucket].append(pal[pidx])
	f.close()

	var m_hk := _mesh_hk_cruciform()
	var m_glass := _mesh_glass_tower()
	var m_box := _mesh_roof_box()
	var meshes := [m_hk, m_glass, m_box, m_box]

	var mat_hk := _atlas_material(w, 8, 26, 17, false, 0.46, 0.08)
	var mat_glass := _atlas_material(w, 12, 32, 31, true, 0.24, 0.28)
	var mat_urban := _atlas_material(w, 8, 16, 47, false, 0.52, 0.08)
	var mat_ind := _atlas_material(w, 6, 8, 63, false, 0.65, 0.06)
	var mats := [mat_hk, mat_glass, mat_urban, mat_ind]

	# Tier 0 (中低层街区): 2400m 网格分块（合并碎块，场景树 MultiMesh 减少 ~60%，CPU 剔除开销大降！），9.5km 可视距离
	# Tier 1 (天际线高楼 >=58m): 4600m 网格分块，30km 超远视距（起飞就能眺望维港/深圳天际线！）
	for tier in 2:
		var csize := 2400.0 if tier == 0 else 4600.0
		var vrange := 9500.0 if tier == 0 else 30000.0
		for arch in 4:
			var b := tier * 4 + arch
			if trans_g[b].size() > 0:
				w._build_multi(trans_g[b], meshes[arch], mats[arch], cols_g[b], false, csize, vrange)


# ===========================================================================
# 1B. 香港国际机场 (VHHH) 中跑道 07C/25C + 北三跑道 07L/25R + 真实 3D 平行滑行道
#     （彻底告别“除了 07R 其他都是糊贴图”！三条跑道全部真实 3D 航空沥青+标线+灯光+可降落碰撞！）
# ===========================================================================
static func build_vhhh_extra_runways(w: FlightWorld) -> void:
	var root := Node3D.new()
	root.name = "VHHH_ExtraRunways"
	w.add_child(root)
	var y := FlightWorld.AIRPORT_Y
	var vhhh_yaw := deg_to_rad(2.44)
	var rwy_shader := load("res://shaders/runway.gdshader") as Shader
	var white_m := w._mat(Color(0.92, 0.93, 0.91), 0.82)
	var yellow_m := w._mat(Color(0.88, 0.72, 0.16), 0.82)
	var edge_em := w._emissive(Color(1.0, 0.93, 0.78), 3.0)
	var thr_g_em := w._emissive(Color(0.20, 1.0, 0.42), 2.8)
	var end_r_em := w._emissive(Color(1.0, 0.16, 0.10), 2.8)

	# 扩展平坦物理碰撞垫覆盖中跑道 07C/25C 与三跑道 07L/25R（玩家也可直接降落中跑道/北跑道！）
	for cspec in [[Vector3(-1730.0, y - 0.35, -35.0), Vector3(140.0, 1.0, 3900.0)], [Vector3(-3303.0, y - 0.35, 1313.0), Vector3(140.0, 1.0, 3600.0)]]:
		var cb := StaticBody3D.new()
		cb.position = cspec[0]
		cb.rotation.y = vhhh_yaw
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = cspec[1]
		cs.shape = bs
		cb.add_child(cs)
		root.add_child(cb)

	# [中心位置, 长度m, 宽度m, 北端号, 南端号]
	var specs := [
		[Vector3(-1730.0, y, -35.0),   3800.0, 60.0, "07", "25"],   # 中跑道 07C/25C
		[Vector3(-3303.0, y, 1313.0),  3450.0, 60.0, "07", "25"],   # 北三跑道 07L/25R
	]
	for sp in specs:
		var rpos: Vector3 = sp[0]
		var rlen: float = sp[1]
		var rwid: float = sp[2]
		var rnode := Node3D.new()
		rnode.position = rpos
		rnode.rotation.y = vhhh_yaw
		root.add_child(rnode)

		var rmat: Material
		if rwy_shader != null:
			var rsm := ShaderMaterial.new()
			rsm.shader = rwy_shader
			rsm.set_shader_parameter("asphalt_albedo", w.runway_albedo)
			rsm.set_shader_parameter("asphalt_normal", w.runway_normal)
			rsm.set_shader_parameter("runway_length", rlen)
			rsm.set_shader_parameter("runway_width", rwid)
			rmat = rsm
		else:
			rmat = w._paved_material(2.0, 110.0, Color(0.45, 0.47, 0.50))

		var slab := w._pmesh(w._unit_box(), Vector3(0, 0.13, 0), rmat, rnode, Vector3.ZERO, Vector3(rwid, 0.22, rlen))
		slab.visibility_range_end = 36000.0

		var hl := rlen * 0.5
		var hw := rwid * 0.42
		var ym := 0.265
		var wt: Array[Transform3D] = []
		var zc := -hl + 125.0
		while zc <= hl - 125.0:
			wt.append(Transform3D(Basis.from_scale(Vector3(1.5, 0.04, 28.0)), Vector3(0, ym, zc)))
			zc += 64.0
		for es: float in [-1.0, 1.0]:
			for k in range(-5, 6):
				if k == 0:
					continue
				wt.append(Transform3D(Basis.from_scale(Vector3(2.2, 0.04, 34.0)), Vector3(float(k) * 4.2, ym, es * (hl - 50.0))))
			for side: float in [-1.0, 1.0]:
				wt.append(Transform3D(Basis.from_scale(Vector3(6.5, 0.04, 42.0)), Vector3(side * 10.5, ym, es * (hl - 350.0))))
		for side: float in [-1.0, 1.0]:
			wt.append(Transform3D(Basis.from_scale(Vector3(0.95, 0.04, rlen - 40.0)), Vector3(side * hw, ym, 0)))
		w._add_number(wt, String(sp[3]), 0.0, -hl + 150.0, ym, 4.6, false)
		w._add_number(wt, String(sp[4]), 0.0,  hl - 150.0, ym, 4.6, true)
		_add_local_multi(rnode, wt, w._unit_box(), white_m, 22000.0)

		var el: Array[Transform3D] = []
		var gl: Array[Transform3D] = []
		var rl: Array[Transform3D] = []
		var zl := -hl + 65.0
		while zl <= hl - 65.0:
			for side: float in [-1.0, 1.0]:
				el.append(Transform3D(Basis.from_scale(Vector3(0.65, 0.48, 0.65)), Vector3(side * (rwid * 0.48), 0.40, zl)))
			zl += 90.0
		for es: float in [-1.0, 1.0]:
			for k in 11:
				var lx := -20.0 + float(k) * 4.0
				gl.append(Transform3D(Basis.from_scale(Vector3(0.70, 0.48, 0.70)), Vector3(lx, 0.42, es * (hl - 14.0))))
				rl.append(Transform3D(Basis.from_scale(Vector3(0.70, 0.48, 0.70)), Vector3(lx, 0.42, es * (hl + 8.0))))
		_add_local_multi(rnode, el, w._unit_box(), edge_em, 18000.0)
		_add_local_multi(rnode, gl, w._unit_box(), thr_g_em, 18000.0)
		_add_local_multi(rnode, rl, w._unit_box(), end_r_em, 18000.0)

	# 两条主平行 3D 沥青滑行道（南跑道西侧平行滑行道 H/J + 中跑道东侧平行滑行道 A/B）
	var tw_mat := w._paved_material(1.2, 130.0, Color(0.42, 0.44, 0.47))
	for twspec in [[Vector3(-255.0, y + 0.11, 160.0), 28.0, 3550.0], [Vector3(-1560.0, y + 0.11, -35.0), 28.0, 3600.0]]:
		var tn := Node3D.new()
		tn.position = twspec[0]
		tn.rotation.y = vhhh_yaw
		root.add_child(tn)
		var tw_w: float = twspec[1]
		var tw_l: float = twspec[2]
		var tm := w._pmesh(w._unit_box(), Vector3.ZERO, tw_mat, tn, Vector3.ZERO, Vector3(tw_w, 0.16, tw_l))
		tm.visibility_range_end = 22000.0
		var ycl: Array[Transform3D] = [Transform3D(Basis.from_scale(Vector3(0.75, 0.04, tw_l - 40.0)), Vector3(0, 0.11, 0))]
		_add_local_multi(tn, ycl, w._unit_box(), yellow_m, 14000.0)


# ===========================================================================
# 2. VHHH 真实卫星对齐航站楼（诺曼·福斯特弧形肋状银顶 + 通透蓝玻幕墙 + HAECO 机库）
# ===========================================================================
static func _add_vaulted_wing(w: FlightWorld, parent: Node3D, pos: Vector3, rot_y: float,
		wid: float, hgt: float, length: float, glass_mat: Material, roof_mat: Material, vis := 36000.0) -> void:
	var n := Node3D.new()
	n.position = pos
	n.rotation.y = rot_y
	parent.add_child(n)
	# 下部通透幕墙大厅
	var body := w._pmesh(w._unit_box(), Vector3(0, hgt * 0.5, 0), glass_mat, n, Vector3.ZERO, Vector3(wid, hgt, length))
	body.visibility_range_end = vis
	# 上部诺曼·福斯特经典浅拱曲面银色悬挑屋顶（椭圆弧面 + 金属檐口）
	var arch := CylinderMesh.new()
	arch.top_radius = wid * 0.58
	arch.bottom_radius = wid * 0.58
	arch.height = length + 16.0
	arch.radial_segments = 14
	var am := w._pmesh(arch, Vector3(0, hgt + 0.5, 0), roof_mat, n, Vector3(PI * 0.5, 0, 0), Vector3(1.0, 1.0, 0.11))
	am.visibility_range_end = vis


static func build_vhhh_real_terminals(w: FlightWorld) -> void:
	var roof_silver := make_terminal_roof_mat(w)
	var glass_blue := make_terminal_glass_mat(w, Color(0.84, 0.92, 0.99))
	var hangar_wall := make_hangar_wall_mat(w)
	var haeco_roof := w._mat(Color(0.22, 0.36, 0.54), 0.42, 0.30)
	var y := FlightWorld.AIRPORT_Y

	var root := Node3D.new()
	root.name = "VHHH_RealTerminals"
	w.add_child(root)

	# 真实 Y 形一号客运大楼（T1，严格贴合赤鱲角卫星正射脚印 (-1018, -1428)）
	var t1 := Node3D.new()
	t1.position = Vector3(-1018.0, y, -1428.0)
	t1.rotation.y = deg_to_rad(2.44)
	root.add_child(t1)
	# 东大堂主楼（宽阔波浪弧形银顶，3 跨并行桶拱）
	w._pmesh(w._unit_box(), Vector3(0, 12.0, -560.0), glass_blue, t1, Vector3.ZERO, Vector3(440.0, 24.0, 210.0)).visibility_range_end = 42000.0
	for bi in range(-1, 2):
		var eh := CylinderMesh.new()
		eh.top_radius = 78.0; eh.bottom_radius = 78.0; eh.height = 232.0; eh.radial_segments = 14
		w._pmesh(eh, Vector3(float(bi) * 142.0, 24.5, -560.0), roof_silver, t1, Vector3(PI * 0.5, 0, 0), Vector3(1.0, 1.0, 0.14)).visibility_range_end = 42000.0
	# 中央主干指廊（长 760m，桶拱银顶）
	_add_vaulted_wing(w, t1, Vector3(0, 0, -110.0), 0.0, 74.0, 20.5, 760.0, glass_blue, roof_silver, 40000.0)
	# 西端 Y 形双翼指廊（精准贴合卫星 Y 形双翼：西南翼 -42°，东南翼 +42°，弧形银顶！）
	_add_vaulted_wing(w, t1, Vector3(-175.0, 0, 425.0), deg_to_rad(-42.0), 58.0, 19.0, 470.0, glass_blue, roof_silver, 38000.0)
	_add_vaulted_wing(w, t1, Vector3( 175.0, 0, 425.0), deg_to_rad( 42.0), 58.0, 19.0, 470.0, glass_blue, roof_silver, 38000.0)
	# 天际走廊（Sky Bridge，全球最长机场跨滑行道高空玻璃天桥！）+ 北卫星客运廊
	w._pmesh(w._unit_box(), Vector3(-200.0, 26.0, -210.0), glass_blue, t1, Vector3.ZERO, Vector3(210.0, 8.5, 18.0)).visibility_range_end = 30000.0
	w._pmesh(w._unit_box(), Vector3(-200.0, 31.0, -210.0), roof_silver, t1, Vector3.ZERO, Vector3(214.0, 2.0, 21.0)).visibility_range_end = 30000.0
	_add_vaulted_wing(w, t1, Vector3(-335.0, 0, -210.0), 0.0, 84.0, 20.0, 165.0, glass_blue, roof_silver, 34000.0)

	# 中场客运廊（Midfield Concourse，精准位于 (-960, -85)，714m x 95m 弧形银顶 + 中央菱形天窗）
	_add_vaulted_wing(w, root, Vector3(-960.0, y, -85.0), deg_to_rad(92.44), 86.0, 21.0, 715.0, glass_blue, roof_silver, 38000.0)
	w._pmesh(w._unit_box(), Vector3(-960.0, y + 25.0, -85.0), roof_silver, root, Vector3(0, deg_to_rad(47.44), 0), Vector3(95.0, 4.5, 95.0)).visibility_range_end = 36000.0

	# 二号客运大楼 T2 (-1040, -2410)
	_add_vaulted_wing(w, root, Vector3(-1040.0, y, -2410.0), deg_to_rad(2.44), 330.0, 22.0, 210.0, glass_blue, roof_silver, 38000.0)

	# 香港飞机工程 HAECO 维修大机库群（南停机坪，真实深蓝拱顶宽体维修库！）
	for hz: float in [1455.0, 1685.0, 1915.0]:
		w._pmesh(w._unit_box(), Vector3(-755.0, y + 14.0, hz), hangar_wall, root, Vector3(0, deg_to_rad(2.44), 0), Vector3(148.0, 28.0, 175.0)).visibility_range_end = 28000.0
		var ha := CylinderMesh.new()
		ha.top_radius = 84.0; ha.bottom_radius = 84.0; ha.height = 180.0; ha.radial_segments = 14
		w._pmesh(ha, Vector3(-755.0, y + 28.5, hz), haeco_roof, root, Vector3(PI * 0.5, deg_to_rad(2.44), 0), Vector3(1.0, 1.0, 0.14)).visibility_range_end = 28000.0

	# 港珠澳大桥香港口岸旅检大楼 (-654, -3631)：标志性海浪曲面银顶
	var hzmb := Node3D.new()
	hzmb.position = Vector3(-654.0, y, -3631.0)
	hzmb.rotation.y = deg_to_rad(-18.0)
	root.add_child(hzmb)
	w._pmesh(w._unit_box(), Vector3(0, 11.0, 0), glass_blue, hzmb, Vector3.ZERO, Vector3(260.0, 22.0, 145.0))
	for wi in range(-3, 4):
		var wy := 23.5 + sin(float(wi) * 1.1) * 2.8
		w._pmesh(w._unit_box(), Vector3(float(wi) * 38.0, wy, 0), roof_silver, hzmb, Vector3(0, 0, cos(float(wi) * 1.1) * 0.12), Vector3(44.0, 2.5, 168.0))


# ===========================================================================
# 3. 香港三大世界级跨海大桥（青马大桥 / 汲水门大桥 / 昂船洲大桥）
# ===========================================================================
static func _build_suspension_bridge(w: FlightWorld, p_end0: Vector3, p_end1: Vector3,
		t_frac0: float, t_frac1: float, tower_h: float, deck_y: float, deck_w: float,
		is_cable_stayed: bool, single_leg := false) -> void:
	var span_v := p_end1 - p_end0
	var total_len := span_v.length()
	var mid := (p_end0 + p_end1) * 0.5
	mid.y = deck_y
	var yaw := atan2(span_v.x, span_v.z)

	var bnode := Node3D.new()
	bnode.position = mid
	bnode.rotation.y = yaw
	w.add_child(bnode)

	var deck_mat := w._mat(Color(0.56, 0.60, 0.64), 0.72, 0.25)
	var road_mat := w._mat(Color(0.22, 0.23, 0.25), 0.90)
	var tower_mat := w._mat(Color(0.86, 0.88, 0.90), 0.52, 0.18)
	var cable_mat := w._mat(Color(0.80, 0.84, 0.88), 0.42, 0.42)
	var beacon_r := w._emissive(Color(1.0, 0.16, 0.10), 3.6)
	w.bridge_beacons.append(beacon_r)

	# 桥面主梁 + 沥青路面
	var dm := w._pmesh(w._unit_box(), Vector3(0, 0, 0), deck_mat, bnode, Vector3.ZERO, Vector3(deck_w, 6.2, total_len))
	dm.visibility_range_end = 42000.0
	var rm := w._pmesh(w._unit_box(), Vector3(0, 3.3, 0), road_mat, bnode, Vector3.ZERO, Vector3(deck_w * 0.86, 0.5, total_len))
	rm.visibility_range_end = 36000.0

	var tz0 := (t_frac0 - 0.5) * total_len
	var tz1 := (t_frac1 - 0.5) * total_len
	var main_span := absf(tz1 - tz0)
	var tower_top_y := tower_h - deck_y

	# 两座主桥塔
	for tz: float in [tz0, tz1]:
		if single_leg:
			# 昂船洲大桥：标志性 298m 独柱锥形钢混主塔（双幅分离桥面）
			var cyl := CylinderMesh.new()
			cyl.top_radius = 4.2
			cyl.bottom_radius = 9.5
			cyl.height = tower_h
			cyl.radial_segments = 10
			var tm := w._pmesh(cyl, Vector3(0, tower_h * 0.5 - deck_y, tz), tower_mat, bnode)
			tm.visibility_range_end = 45000.0
			w._pmesh(SphereMesh.new(), Vector3(0, tower_top_y + 2.0, tz), beacon_r, bnode, Vector3.ZERO, Vector3(2.8, 2.8, 2.8))
		else:
			# 青马大桥 / 汲水门大桥：经典 H 形门式双柱高塔 + 多道横梁
			var lx_off := deck_w * 0.56
			for lx: float in [-lx_off, lx_off]:
				var col := w._pmesh(w._unit_box(), Vector3(lx, tower_h * 0.5 - deck_y, tz), tower_mat, bnode, Vector3.ZERO, Vector3(7.0, tower_h, 9.0))
				col.visibility_range_end = 45000.0
				w._pmesh(SphereMesh.new(), Vector3(lx, tower_top_y + 2.0, tz), beacon_r, bnode, Vector3.ZERO, Vector3(2.4, 2.4, 2.4))
			for frac: float in [0.42, 0.72, 0.94]:
				var by := tower_h * frac - deck_y
				var beam := w._pmesh(w._unit_box(), Vector3(0, by, tz), tower_mat, bnode, Vector3.ZERO, Vector3(lx_off * 2.0 + 4.0, 6.5, 7.2))
				beam.visibility_range_end = 42000.0

	# 悬索主缆+吊杆 或 斜拉索（全部合批为 1 个 MultiMesh）
	var cables: Array[Transform3D] = []
	var add_seg := func(a: Vector3, b: Vector3, rad: float):
		var dv := b - a
		var cl := dv.length()
		if cl < 0.5:
			return
		var up_d := dv / cl
		var right_d := up_d.cross(Vector3.RIGHT)
		if right_d.length_squared() < 0.01:
			right_d = up_d.cross(Vector3.FORWARD)
		right_d = right_d.normalized()
		var fwd_d := right_d.cross(up_d).normalized()
		cables.append(Transform3D(Basis(right_d * rad, up_d * cl, fwd_d * rad), (a + b) * 0.5))

	if not is_cable_stayed:
		# 真实悬索桥抛物线主缆（青马大桥）
		var cx_off := deck_w * 0.52
		var sag := (tower_top_y - 10.0) * 0.88
		const NSEG := 18
		for side: float in [-1.0, 1.0]:
			# 主跨悬链线
			for i in NSEG:
				var u0 := float(i) / float(NSEG)
				var u1 := float(i + 1) / float(NSEG)
				var z_a := lerpf(tz0, tz1, u0)
				var z_b := lerpf(tz0, tz1, u1)
				var y_a := tower_top_y - 4.0 * sag * u0 * (1.0 - u0)
				var y_b := tower_top_y - 4.0 * sag * u1 * (1.0 - u1)
				add_seg.call(Vector3(side * cx_off, y_a, z_a), Vector3(side * cx_off, y_b, z_b), 1.65)
				# 竖直吊索（隔段绘制省面数）
				if i > 0 and i % 2 == 0:
					add_seg.call(Vector3(side * cx_off, 3.0, z_a), Vector3(side * cx_off, y_a, z_a), 0.55)
			# 两侧边跨主缆
			add_seg.call(Vector3(side * cx_off, 4.0, -total_len * 0.5), Vector3(side * cx_off, tower_top_y, tz0), 1.6)
			add_seg.call(Vector3(side * cx_off, tower_top_y, tz1), Vector3(side * cx_off, 4.0, total_len * 0.5), 1.6)
	else:
		# 斜拉桥扇形钢索（昂船洲大桥 / 汲水门大桥）
		var anchor_x := 0.0 if single_leg else deck_w * 0.52
		var deck_x := deck_w * 0.48
		for tz: float in [tz0, tz1]:
			for sz_dir: float in [-1.0, 1.0]:
				for ci in range(1, 9):
					var f_c := float(ci) / 9.0
					var p_top := Vector3(0.0, tower_top_y * (0.58 + 0.39 * f_c), tz)
					var z_bot := tz + sz_dir * f_c * (main_span * 0.46)
					for side: float in [-1.0, 1.0]:
						add_seg.call(Vector3(side * anchor_x, p_top.y, p_top.z), Vector3(side * deck_x, 3.5, z_bot), 0.65)

	if cables.size() > 0:
		var cmm := MultiMesh.new()
		cmm.transform_format = MultiMesh.TRANSFORM_3D
		cmm.mesh = w._unit_box()
		cmm.instance_count = cables.size()
		for i in cables.size():
			cmm.set_instance_transform(i, cables[i])
		var cinst := MultiMeshInstance3D.new()
		cinst.multimesh = cmm
		cinst.material_override = cable_mat
		cinst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cinst.visibility_range_end = 36000.0
		bnode.add_child(cinst)


static func build_hk_bridges(w: FlightWorld) -> void:
	# 1. 青马大桥（Tsing Ma Bridge，1377m 主跨，206m 双塔，香港最著名航空地标！）
	_build_suspension_bridge(w, Vector3(-965.6, 0, -15592.8), Vector3(-623.7, 0, -17962.1),
		0.226, 0.804, 206.0, 62.0, 41.0, false, false)
	# 2. 汲水门大桥（Kap Shui Mun Bridge，150m 斜拉双塔）
	_build_suspension_bridge(w, Vector3(-444.2, 0, -14256.8), Vector3(-720.5, 0, -15283.9),
		0.26, 0.74, 150.0, 52.0, 34.0, true, false)
	# 3. 昂船洲大桥（Stonecutters Bridge，298m 独柱锥形双塔！）
	_build_suspension_bridge(w, Vector3(2612.8, 0, -19559.9), Vector3(3735.3, 0, -21311.3),
		0.24, 0.76, 298.0, 73.0, 48.0, true, true)


# ===========================================================================
# 4. 香港维多利亚港世界级天际线地标（ICC / 2IFC / 中银 / 中环广场 / HKCEC / 凌霄阁）
# ===========================================================================
static func _landmark_glass(w: FlightWorld, col: Color, rough := 0.16, metal := 0.42, vseed := 71) -> Material:
	var pair := _make_building_atlas(12, 36, vseed, true)
	var bshader := load("res://shaders/building.gdshader") as Shader
	if bshader != null:
		var sm := ShaderMaterial.new()
		sm.shader = bshader
		sm.set_shader_parameter("albedo_tex", pair[0])
		sm.set_shader_parameter("emission_tex", pair[1])
		sm.set_shader_parameter("tint_color", col)
		sm.set_shader_parameter("use_vertex_color", 0.0)
		sm.set_shader_parameter("roughness_wall", rough + 0.14)
		sm.set_shader_parameter("roughness_glass", rough)
		sm.set_shader_parameter("metallic_glass", metal)
		sm.set_shader_parameter("glass_bias", 0.08)
		sm.set_shader_parameter("ao_strength", 0.14)
		sm.set_shader_parameter("has_roof_band", 0.0)
		sm.set_shader_parameter("world_facade_uv", 0.0)
		sm.set_shader_parameter("emission_energy", 0.0)
		w._building_smats.append(sm)
		return sm
	var m := StandardMaterial3D.new()
	m.albedo_texture = pair[0]
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	m.emission_enabled = true
	m.emission_texture = pair[1]
	m.emission_energy_multiplier = 0.0
	w._facade_mats.append(m)
	return m


static func build_hk_victoria_harbour(w: FlightWorld) -> void:
	var root := Node3D.new()
	root.name = "HK_VictoriaHarbour_Landmarks"
	w.add_child(root)

	var g_silver := _landmark_glass(w, Color(0.84, 0.90, 0.96), 0.16, 0.48, 71)
	var g_blue := _landmark_glass(w, Color(0.56, 0.74, 0.92), 0.14, 0.46, 73)
	var g_cyan := _landmark_glass(w, Color(0.62, 0.80, 0.88), 0.15, 0.44, 79)
	var g_gold := _landmark_glass(w, Color(0.95, 0.84, 0.62), 0.18, 0.46, 83)
	var steel := w._mat(Color(0.84, 0.87, 0.90), 0.30, 0.62)
	var roof_w := w._mat(Color(0.90, 0.92, 0.94), 0.34, 0.25)
	var beacon := w._emissive(Color(1.0, 0.18, 0.12), 4.0)
	w.bridge_beacons.append(beacon)
	var crown_glow := w._emissive(Color(0.88, 0.94, 1.0), 1.6)

	var place := func(mesh: Mesh, pos: Vector3, mat: Material, scl := Vector3.ONE, rot := Vector3.ZERO) -> MeshInstance3D:
		var mi := w._pmesh(mesh, pos, mat, root, rot, scl)
		mi.visibility_range_end = 46000.0
		return mi

	# ---- 1. 环球贸易广场 ICC（484m，西九龙，香港最高摩天楼！）----
	var icc_p := Vector3(6849.0, maxf(3.0, w.height_at(6849.0, -23826.0)), -23826.0)
	# 标志性喇叭口龙尾裙座 + 逐级微收分玻璃巨塔 + 顶部发光环
	place.call(w._unit_box(), icc_p + Vector3(0, 26.0, 0), g_blue, Vector3(96.0, 56.0, 96.0))
	place.call(w._unit_box(), icc_p + Vector3(0, 140.0, 0), g_blue, Vector3(74.0, 185.0, 74.0))
	place.call(w._unit_box(), icc_p + Vector3(0, 310.0, 0), g_blue, Vector3(66.0, 165.0, 66.0))
	place.call(w._unit_box(), icc_p + Vector3(0, 434.0, 0), g_silver, Vector3(58.0, 96.0, 58.0))
	place.call(w._unit_box(), icc_p + Vector3(0, 483.0, 0), crown_glow, Vector3(60.0, 5.0, 60.0))
	place.call(SphereMesh.new(), icc_p + Vector3(0, 489.0, 0), beacon, Vector3(3.2, 3.2, 3.2))
	# 天玺双子塔（ICC 旁标志性 270m 棕色/蓝玻双子豪宅）
	for ox: float in [-125.0, 125.0]:
		place.call(w._unit_box(), icc_p + Vector3(ox, 132.0, 105.0), g_gold, Vector3(44.0, 265.0, 40.0))

	# ---- 2. 国际金融中心二期 2 IFC（415m，中环维港海滨核心！）----
	var ifc_p := Vector3(8733.0, maxf(3.0, w.height_at(8733.0, -23053.0)), -23053.0)
	place.call(w._unit_box(), ifc_p + Vector3(0, 165.0, 0), g_silver, Vector3(62.0, 330.0, 62.0))
	place.call(w._unit_box(), ifc_p + Vector3(0, 358.0, 0), g_silver, Vector3(50.0, 62.0, 50.0))
	place.call(w._unit_box(), ifc_p + Vector3(0, 398.0, 0), steel, Vector3(38.0, 28.0, 38.0))
	# 标志性四向竖直银色鳍状冠顶
	for ang_d: float in [0.0, 90.0]:
		place.call(w._unit_box(), ifc_p + Vector3(0, 408.0, 0), steel, Vector3(48.0, 18.0, 6.0), Vector3(0, deg_to_rad(ang_d), 0))
	place.call(SphereMesh.new(), ifc_p + Vector3(0, 420.0, 0), beacon, Vector3(3.0, 3.0, 3.0))

	# ---- 3. 中银大厦 Bank of China Tower（367m，贝聿铭经典四段斜切棱镜+双天线！）----
	var boc_p := Vector3(9459.0, maxf(8.0, w.height_at(9459.0, -23193.0)), -23193.0)
	var boc_r := Vector3(0, deg_to_rad(32.0), 0)
	# 四个高低错落的方形象限柱体，呈现极易辨认的节节高升竹节剪影
	place.call(w._unit_box(), boc_p + Vector3(-13.0, 82.0, -13.0), g_cyan, Vector3(26.0, 164.0, 26.0), boc_r)
	place.call(w._unit_box(), boc_p + Vector3( 13.0, 114.0, -13.0), g_cyan, Vector3(26.0, 228.0, 26.0), boc_r)
	place.call(w._unit_box(), boc_p + Vector3(-13.0, 146.0,  13.0), g_cyan, Vector3(26.0, 292.0, 26.0), boc_r)
	place.call(w._unit_box(), boc_p + Vector3( 13.0, 158.0,  13.0), g_silver, Vector3(26.0, 316.0, 26.0), boc_r)
	# 顶部斜切晶体顶帽 + 双白银天线（总高 367m）
	var pri := CylinderMesh.new()
	pri.top_radius = 2.0; pri.bottom_radius = 22.0; pri.height = 42.0; pri.radial_segments = 4
	place.call(pri, boc_p + Vector3(8.0, 324.0, 8.0), g_silver, Vector3.ONE, Vector3(0, deg_to_rad(77.0), 0))
	for ax: float in [2.0, 15.0]:
		place.call(w._unit_box(), boc_p + Vector3(ax, 348.0, 8.0), steel, Vector3(1.8, 52.0, 1.8))

	# ---- 4. 中环广场 Central Plaza（374m，湾仔金色三棱柱摩天楼！）----
	var cp_p := Vector3(9522.0, maxf(3.0, w.height_at(9522.0, -24463.0)), -24463.0)
	var tri := CylinderMesh.new()
	tri.top_radius = 30.0; tri.bottom_radius = 33.0; tri.height = 295.0; tri.radial_segments = 3
	place.call(tri, cp_p + Vector3(0, 148.0, 0), g_gold)
	var tri_cap := CylinderMesh.new()
	tri_cap.top_radius = 1.5; tri_cap.bottom_radius = 24.0; tri_cap.height = 42.0; tri_cap.radial_segments = 3
	place.call(tri_cap, cp_p + Vector3(0, 316.0, 0), g_gold)
	place.call(w._unit_box(), cp_p + Vector3(0, 354.0, 0), steel, Vector3(2.2, 46.0, 2.2))

	# ---- 5. 中环中心 The Center（346m，八角形高塔+天线）----
	var tc_p := Vector3(8810.0, maxf(5.0, w.height_at(8810.0, -22720.0)), -22720.0)
	var oct := CylinderMesh.new()
	oct.top_radius = 24.0; oct.bottom_radius = 28.0; oct.height = 292.0; oct.radial_segments = 8
	place.call(oct, tc_p + Vector3(0, 146.0, 0), g_blue)
	place.call(w._unit_box(), tc_p + Vector3(0, 318.0, 0), steel, Vector3(2.4, 56.0, 2.4))

	# ---- 6. 香港会展中心 HKCEC（湾仔海滨标志性展翅海鸥曲线屋顶！）----
	var cec_p := Vector3(9371.0, maxf(2.5, w.height_at(9371.0, -24465.0)), -24465.0)
	var cec := Node3D.new()
	cec.position = cec_p
	cec.rotation.y = deg_to_rad(-16.0)
	root.add_child(cec)
	w._pmesh(w._unit_box(), Vector3(0, 15.0, 0), g_silver, cec, Vector3.ZERO, Vector3(240.0, 30.0, 155.0))
	# 五层由小到大叠浪式银白展翅弧顶
	for si in 5:
		var t_s := float(si) / 4.0
		var arch := CylinderMesh.new()
		arch.top_radius = 38.0 + t_s * 18.0
		arch.bottom_radius = 38.0 + t_s * 18.0
		arch.height = 170.0 + t_s * 80.0
		arch.radial_segments = 14
		var mi := w._pmesh(arch, Vector3(0, 26.0 + t_s * 14.0, -68.0 + float(si) * 34.0), roof_w, cec, Vector3(0, 0, PI * 0.5), Vector3(0.28, 1.0, 0.55))
		mi.visibility_range_end = 36000.0

	# ---- 7. 太平山凌霄阁 Peak Tower（矗立于太平山脊之巅！）----
	var pk_h := maxf(390.0, w.height_at(9984.0, -21791.0))
	var pk_p := Vector3(9984.0, pk_h, -21791.0)
	place.call(w._unit_box(), pk_p + Vector3(0, 14.0, 0), g_silver, Vector3(56.0, 28.0, 42.0))
	# 标志性“大铁锅”向上微翘的碗形观景悬挑顶
	var wok := CylinderMesh.new()
	wok.top_radius = 48.0; wok.bottom_radius = 30.0; wok.height = 14.0; wok.radial_segments = 12
	place.call(wok, pk_p + Vector3(0, 34.0, 0), roof_w)


# ===========================================================================
# 5. 葵涌国际货柜码头（彩色集装箱阵 + 标志性红白岸桥龙门吊，仅 3 个 MultiMesh）
# ===========================================================================
static func build_kwai_chung_port(w: FlightWorld) -> void:
	var origin := Vector3(1921.0, 3.5, -20753.0)
	var yaw := deg_to_rad(-22.0)
	var rot_b := Basis(Vector3.UP, yaw)
	var cont_t: Array[Transform3D] = []
	var cont_c: Array[Color] = []
	var crane_t: Array[Transform3D] = []
	var crane_c: Array[Color] = []
	var cpal := [
		Color(0.76, 0.22, 0.16), Color(0.18, 0.44, 0.72), Color(0.22, 0.56, 0.34),
		Color(0.84, 0.60, 0.18), Color(0.82, 0.84, 0.86), Color(0.60, 0.26, 0.22),
	]
	# 6 排彩色集装箱堆场 + 18 台红白巨型岸桥吊机
	for row in 6:
		for col in 16:
			var lx := -520.0 + float(row) * 165.0
			var lz := -980.0 + float(col) * 125.0
			var wp := origin + rot_b * Vector3(lx, 0.0, lz)
			var h := w.height_at(wp.x, wp.z)
			if h < 0.8 or h > 25.0:
				continue
			var ch := 10.0 + _h2(row * 7, col * 11) * 12.0
			var tf := Transform3D(rot_b.scaled(Vector3(38.0, ch, 84.0)), Vector3(wp.x, h + ch * 0.5, wp.z))
			cont_t.append(tf)
			cont_c.append(cpal[(row * 5 + col * 3) % cpal.size()])
	for ci in 18:
		var lz := -1020.0 + float(ci) * 118.0
		var wp := origin + rot_b * Vector3(-620.0, 0.0, lz)
		var h := maxf(3.0, w.height_at(wp.x, wp.z))
		# 红色门架 + 白色斜伸吊臂
		crane_t.append(Transform3D(rot_b.scaled(Vector3(24.0, 52.0, 12.0)), Vector3(wp.x, h + 26.0, wp.z)))
		crane_c.append(Color(0.84, 0.20, 0.15))
		crane_t.append(Transform3D(rot_b.scaled(Vector3(96.0, 5.5, 6.0)), Vector3(wp.x, h + 46.0, wp.z)))
		crane_c.append(Color(0.92, 0.92, 0.94))

	var tmat := w._mat(Color.WHITE, 0.72, 0.18)
	tmat.vertex_color_use_as_albedo = true
	if cont_t.size() > 0:
		w._build_multi(cont_t, w._unit_box(), tmat, cont_c, false, 2000.0, 18000.0)
	if crane_t.size() > 0:
		w._build_multi(crane_t, w._unit_box(), tmat, crane_c, false, 2000.0, 22000.0)


# ===========================================================================
# 6. 深圳湾大桥 & 深圳城市天际线（平安金融中心 599m / 春笋 392m / 京基100 / 地王）
# ===========================================================================
static func build_sz_bridge_and_skyline(w: FlightWorld) -> void:
	# 深圳湾公路大桥（两段平滑折线呈现 5.5km 优美 S 形跨海长虹，双斜拉主塔）
	_build_suspension_bridge(w, Vector3(-14734.3, 0, -10970.6), Vector3(-17740.7, 0, -9444.3),
		0.35, 0.65, 139.0, 28.0, 36.0, true, true)
	_build_suspension_bridge(w, Vector3(-17740.7, 0, -9444.3), Vector3(-20464.0, 0, -9069.4),
		0.35, 0.65, 139.0, 28.0, 36.0, true, true)

	var root := Node3D.new()
	root.name = "SZ_Skyline_Landmarks"
	w.add_child(root)

	var g_silver := _landmark_glass(w, Color(0.86, 0.91, 0.96), 0.14, 0.50, 89)
	var g_blue := _landmark_glass(w, Color(0.58, 0.78, 0.96), 0.14, 0.48, 97)
	var g_ice := _landmark_glass(w, Color(0.76, 0.88, 0.98), 0.16, 0.45, 103)
	var steel := w._mat(Color(0.86, 0.89, 0.92), 0.26, 0.66)
	var beacon := w._emissive(Color(1.0, 0.18, 0.12), 4.2)
	w.bridge_beacons.append(beacon)
	var crown_glow := w._emissive(Color(0.82, 0.92, 1.0), 1.8)

	var place := func(mesh: Mesh, pos: Vector3, mat: Material, scl := Vector3.ONE, rot := Vector3.ZERO) -> MeshInstance3D:
		var mi := w._pmesh(mesh, pos, mat, root, rot, scl)
		mi.visibility_range_end = 48000.0
		return mi

	# ---- 1. 平安金融中心 Ping An Finance Centre（599m，深圳福田最高地标，世界第 5 高楼！）----
	var pa_p := Vector3(-20722.0, maxf(6.0, w.height_at(-20722.0, -20779.0)), -20779.0)
	# 下粗上细的 8 棱不锈钢巨柱体 + 标志性锐利结晶金字塔尖顶
	var pa_base := CylinderMesh.new()
	pa_base.top_radius = 30.0; pa_base.bottom_radius = 40.0; pa_base.height = 465.0; pa_base.radial_segments = 8
	place.call(pa_base, pa_p + Vector3(0, 232.0, 0), g_silver)
	var pa_crown := CylinderMesh.new()
	pa_crown.top_radius = 2.0; pa_crown.bottom_radius = 30.0; pa_crown.height = 134.0; pa_crown.radial_segments = 8
	place.call(pa_crown, pa_p + Vector3(0, 532.0, 0), steel)
	place.call(SphereMesh.new(), pa_p + Vector3(0, 601.0, 0), beacon, Vector3(3.8, 3.8, 3.8))
	# 福田平安旁现代超高层集群（卓悦/汉京/市民中心天际线烘托）
	for spec in [[Vector3(-140, 0, -90), 295.0, 44.0], [Vector3(155, 0, 110), 268.0, 42.0], [Vector3(-180, 0, 140), 240.0, 40.0]]:
		var off: Vector3 = spec[0]
		var th: float = spec[1]
		var tw: float = spec[2]
		place.call(w._unit_box(), pa_p + off + Vector3(0, th * 0.5, 0), g_blue, Vector3(tw, th, tw))

	# ---- 2. 中国华润大厦“春笋” China Resources Tower（392.5m，深圳湾后海实陆海滨！）----
	var sb_p := Vector3(-22880.0, maxf(2.5, w.height_at(-22880.0, -8300.0)), -8300.0)
	# 标志性圆弧收腰春笋流线轮廓（四段圆台完美还原竹笋尖塔！）
	var s1 := CylinderMesh.new(); s1.top_radius = 33.0; s1.bottom_radius = 29.0; s1.height = 120.0; s1.radial_segments = 16
	var s2 := CylinderMesh.new(); s2.top_radius = 27.0; s2.bottom_radius = 33.0; s2.height = 125.0; s2.radial_segments = 16
	var s3 := CylinderMesh.new(); s3.top_radius = 15.0; s3.bottom_radius = 27.0; s3.height = 92.0; s3.radial_segments = 16
	var s4 := CylinderMesh.new(); s4.top_radius = 0.8;  s4.bottom_radius = 15.0; s4.height = 56.0; s4.radial_segments = 16
	place.call(s1, sb_p + Vector3(0, 60.0, 0), g_ice)
	place.call(s2, sb_p + Vector3(0, 182.0, 0), g_ice)
	place.call(s3, sb_p + Vector3(0, 290.0, 0), g_silver)
	place.call(s4, sb_p + Vector3(0, 364.0, 0), steel)
	place.call(SphereMesh.new(), sb_p + Vector3(0, 395.0, 0), beacon, Vector3(3.0, 3.0, 3.0))
	# 深圳湾 1 号 / 腾讯滨海双塔烘托（严格坐落在实陆街区）
	place.call(w._unit_box(), sb_p + Vector3(-180.0, 170.0, 140.0), g_blue, Vector3(48.0, 340.0, 44.0))
	place.call(w._unit_box(), sb_p + Vector3(-240.0, 125.0, -180.0), g_silver, Vector3(44.0, 250.0, 40.0))

	# ---- 3. 京基 100 KK100（442m，罗湖标志性曲面弧形穹顶超高层）----
	var kk_p := Vector3(-20147.0, maxf(8.0, w.height_at(-20147.0, -26130.0)), -26130.0)
	place.call(w._unit_box(), kk_p + Vector3(0, 195.0, 0), g_blue, Vector3(58.0, 390.0, 42.0))
	var kk_top := CylinderMesh.new(); kk_top.top_radius = 21.0; kk_top.bottom_radius = 29.0; kk_top.height = 54.0; kk_top.radial_segments = 12
	place.call(kk_top, kk_p + Vector3(0, 415.0, 0), g_silver)
	place.call(w._unit_box(), kk_p + Vector3(0, 442.0, 0), crown_glow, Vector3(36.0, 4.0, 28.0))
	place.call(SphereMesh.new(), kk_p + Vector3(0, 447.0, 0), beacon, Vector3(3.2, 3.2, 3.2))

	# ---- 4. 地王大厦 Shun Hing Square（384m，经典双白尖塔）----
	var dw_p := Vector3(-20030.0, maxf(8.0, w.height_at(-20030.0, -25940.0)), -25940.0)
	place.call(w._unit_box(), dw_p + Vector3(0, 162.0, 0), g_ice, Vector3(54.0, 325.0, 34.0))
	for ox: float in [-15.0, 15.0]:
		place.call(w._unit_box(), dw_p + Vector3(ox, 355.0, 0), steel, Vector3(2.2, 60.0, 2.2))


# ===========================================================================
# 7. 深圳宝安国际机场 ZGSZ / SZX（完整可起降 3 跑道 + “大飞鱼”T3 + 卫星厅 + 塔台）
# ===========================================================================
static func build_szx_airport(w: FlightWorld) -> void:
	var root := Node3D.new()
	root.name = "ZGSZ_ShenzhenAirport"
	w.add_child(root)

	var y := ZGSZ_Y
	var szx_yaw := deg_to_rad(-79.61)

	# 整个机场平坦刚体碰撞垫（覆盖 3 条跑道 + 滑行道 + 停机坪，确保在深圳机场丝滑降落滑行！）
	var col_body := StaticBody3D.new()
	col_body.position = Vector3(-39600.0, y - 0.35, 1150.0)
	col_body.rotation.y = szx_yaw
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(3600.0, 1.0, 5200.0)
	cs.shape = bs
	col_body.add_child(cs)
	root.add_child(col_body)

	# 复用航空细沥青着色器构建 3 条精准 GPS 对齐跑道
	var rwy_shader := load("res://shaders/runway.gdshader") as Shader
	var white_m := w._mat(Color(0.92, 0.93, 0.91), 0.82)
	var edge_em := w._emissive(Color(1.0, 0.93, 0.78), 3.0)
	var thr_g_em := w._emissive(Color(0.20, 1.0, 0.42), 2.8)
	var end_r_em := w._emissive(Color(1.0, 0.16, 0.10), 2.8)

	# [中心坐标, 长度m, 宽度m, 北端编号, 南端编号]
	var runways := [
		[Vector3(-39224.9, y,   73.0), 3400.0, 48.0, "15", "33"],
		[Vector3(-39723.0, y, 1794.8), 3800.0, 60.0, "16", "34"],
		[Vector3(-40561.1, y, 2509.5), 3600.0, 56.0, "16", "34"],
	]
	for rspec in runways:
		var rpos: Vector3 = rspec[0]
		var rlen: float = rspec[1]
		var rwid: float = rspec[2]
		var num_a: String = rspec[3]
		var num_b: String = rspec[4]
		var rnode := Node3D.new()
		rnode.position = rpos
		rnode.rotation.y = szx_yaw
		root.add_child(rnode)

		var rmat: Material
		if rwy_shader != null:
			var rsm := ShaderMaterial.new()
			rsm.shader = rwy_shader
			rsm.set_shader_parameter("asphalt_albedo", w.runway_albedo)
			rsm.set_shader_parameter("asphalt_normal", w.runway_normal)
			rsm.set_shader_parameter("runway_length", rlen)
			rsm.set_shader_parameter("runway_width", rwid)
			rmat = rsm
		else:
			rmat = w._mat(Color(0.18, 0.19, 0.21), 0.88)

		var slab := w._pmesh(w._unit_box(), Vector3(0, 0.13, 0), rmat, rnode, Vector3.ZERO, Vector3(rwid, 0.22, rlen))
		slab.visibility_range_end = 36000.0

		# 跑道标线（中线虚线 / 斑马线 / 瞄准点 / 边线 / 跑道号）合批为一个 MultiMesh
		var hl := rlen * 0.5
		var hw := rwid * 0.42
		var ym := 0.26
		var wt: Array[Transform3D] = []
		var z_cur := -hl + 120.0
		while z_cur <= hl - 120.0:
			wt.append(Transform3D(Basis.from_scale(Vector3(1.4, 0.04, 28.0)), Vector3(0, ym, z_cur)))
			z_cur += 64.0
		for es: float in [-1.0, 1.0]:
			for k in range(-5, 6):
				if k == 0:
					continue
				wt.append(Transform3D(Basis.from_scale(Vector3(2.0, 0.04, 34.0)), Vector3(float(k) * 3.8, ym, es * (hl - 48.0))))
			for side: float in [-1.0, 1.0]:
				wt.append(Transform3D(Basis.from_scale(Vector3(6.0, 0.04, 42.0)), Vector3(side * 10.0, ym, es * (hl - 340.0))))
		for side: float in [-1.0, 1.0]:
			wt.append(Transform3D(Basis.from_scale(Vector3(0.9, 0.04, rlen - 40.0)), Vector3(side * hw, ym, 0)))
		w._add_number(wt, num_a, 0.0, -hl + 145.0, ym, 4.4, false)
		w._add_number(wt, num_b, 0.0,  hl - 145.0, ym, 4.4, true)
		_add_local_multi(rnode, wt, w._unit_box(), white_m, 22000.0)

		# 跑道边灯 + 入口绿灯 + 末端红灯（合批，黄昏/进近极清晰！）
		var el: Array[Transform3D] = []
		var gl: Array[Transform3D] = []
		var rl: Array[Transform3D] = []
		var zl := -hl + 60.0
		while zl <= hl - 60.0:
			for side: float in [-1.0, 1.0]:
				el.append(Transform3D(Basis.from_scale(Vector3(0.65, 0.50, 0.65)), Vector3(side * (rwid * 0.48), 0.40, zl)))
			zl += 90.0
		for es: float in [-1.0, 1.0]:
			for k in 9:
				var lx := -16.0 + float(k) * 4.0
				gl.append(Transform3D(Basis.from_scale(Vector3(0.7, 0.48, 0.7)), Vector3(lx, 0.42, es * (hl - 14.0))))
				rl.append(Transform3D(Basis.from_scale(Vector3(0.7, 0.48, 0.7)), Vector3(lx, 0.42, es * (hl + 6.0))))
		_add_local_multi(rnode, el, w._unit_box(), edge_em, 18000.0)
		_add_local_multi(rnode, gl, w._unit_box(), thr_g_em, 18000.0)
		_add_local_multi(rnode, rl, w._unit_box(), end_r_em, 18000.0)

	# ---- 标志性深圳宝安机场 T3 航站楼（“大飞鱼” Manta Ray，精确校准到卫星正射中心 (-38680, 730)！）----
	var t3_shell := make_terminal_roof_mat(w)
	var t3_rib := w._mat(Color(0.76, 0.81, 0.86), 0.38, 0.30)
	var t3_glass := make_terminal_glass_mat(w, Color(0.84, 0.92, 0.99))

	var t3 := Node3D.new()
	t3.position = Vector3(-38680.0, y, 730.0)
	t3.rotation.y = szx_yaw
	root.add_child(t3)

	# 1.5km 贯穿“大飞鱼”流线主脊（双层结构：下层通透蓝玻幕墙 + 上层银白蜂巢弧顶）
	w._pmesh(w._unit_box(), Vector3(0, 9.5, 0), t3_glass, t3, Vector3.ZERO, Vector3(82.0, 19.0, 1180.0)).visibility_range_end = 42000.0
	var spine := CapsuleMesh.new()
	spine.radius = 48.0; spine.height = 1320.0; spine.radial_segments = 16; spine.rings = 4
	var sp_mi := w._pmesh(spine, Vector3(0, 21.5, 0), t3_shell, t3, Vector3(PI * 0.5, 0, 0), Vector3(1.08, 1.0, 0.24))
	sp_mi.visibility_range_end = 42000.0
	# 宽大值机大厅双翼（“大飞鱼”展翅弧顶 + 落地玻璃幕墙）
	w._pmesh(w._unit_box(), Vector3(0, 10.5, -420.0), t3_glass, t3, Vector3.ZERO, Vector3(540.0, 21.0, 128.0)).visibility_range_end = 42000.0
	var wing_m := CapsuleMesh.new()
	wing_m.radius = 68.0; wing_m.height = 660.0; wing_m.radial_segments = 16; wing_m.rings = 4
	var wg_mi := w._pmesh(wing_m, Vector3(0, 23.0, -420.0), t3_shell, t3, Vector3(0, 0, PI * 0.5), Vector3(0.22, 1.0, 1.28))
	wg_mi.visibility_range_end = 42000.0
	# 十字中段南北侧指廊
	w._pmesh(w._unit_box(), Vector3(0, 9.0, 45.0), t3_glass, t3, Vector3.ZERO, Vector3(510.0, 18.0, 56.0)).visibility_range_end = 36000.0
	w._pmesh(w._unit_box(), Vector3(0, 19.5, 45.0), t3_shell, t3, Vector3.ZERO, Vector3(540.0, 4.2, 70.0)).visibility_range_end = 36000.0
	for s: float in [-1.0, 1.0]:
		w._pmesh(w._unit_box(), Vector3(s * 125.0, 9.0, 470.0), t3_glass, t3, Vector3(0, s * deg_to_rad(28.0), 0), Vector3(210.0, 18.0, 42.0)).visibility_range_end = 36000.0
		w._pmesh(w._unit_box(), Vector3(s * 125.0, 19.5, 470.0), t3_shell, t3, Vector3(0, s * deg_to_rad(28.0), 0), Vector3(230.0, 4.0, 54.0)).visibility_range_end = 36000.0
	# 蜂巢纹理横向银灰结构肋
	for ri in range(-10, 11, 2):
		w._pmesh(w._unit_box(), Vector3(0, 32.8, float(ri) * 52.0), t3_rib, t3, Vector3.ZERO, Vector3(76.0, 1.6, 5.5)).visibility_range_end = 24000.0

	# ---- 深圳机场 X 形卫星厅（Satellite Hall，精准坐标 (-39951, +1021)）----
	var sat := Node3D.new()
	sat.position = Vector3(-39950.6, y, 1021.1)
	sat.rotation.y = szx_yaw
	root.add_child(sat)
	for ang_d: float in [42.0, -42.0]:
		w._pmesh(w._unit_box(), Vector3(0, 11.5, 0), t3_glass, sat, Vector3(0, deg_to_rad(ang_d), 0), Vector3(610.0, 21.0, 62.0)).visibility_range_end = 36000.0
		w._pmesh(w._unit_box(), Vector3(0, 23.0, 0), t3_shell, sat, Vector3(0, deg_to_rad(ang_d), 0), Vector3(630.0, 3.2, 74.0)).visibility_range_end = 36000.0
	var sat_hub := CylinderMesh.new(); sat_hub.top_radius = 64.0; sat_hub.bottom_radius = 68.0; sat_hub.height = 26.0; sat_hub.radial_segments = 16
	w._pmesh(sat_hub, Vector3(0, 14.0, 0), t3_shell, sat).visibility_range_end = 36000.0

	# ---- 深圳机场空管塔台 (-38599, +221) ----
	var twr_p := Vector3(-38599.2, y, 221.0)
	var sh := CylinderMesh.new(); sh.top_radius = 6.5; sh.bottom_radius = 10.5; sh.height = 82.0; sh.radial_segments = 14
	w._pmesh(sh, twr_p + Vector3(0, 41.0, 0), t3_shell, root).visibility_range_end = 32000.0
	var cab := CylinderMesh.new(); cab.top_radius = 15.0; cab.bottom_radius = 10.0; cab.height = 12.0; cab.radial_segments = 14
	w._pmesh(cab, twr_p + Vector3(0, 88.0, 0), t3_glass, root).visibility_range_end = 32000.0
	var cap := CylinderMesh.new(); cap.top_radius = 12.0; cap.bottom_radius = 16.5; cap.height = 3.5; cap.radial_segments = 14
	w._pmesh(cap, twr_p + Vector3(0, 95.5, 0), t3_shell, root).visibility_range_end = 32000.0
	var t_bcn := w._emissive(Color(1.0, 0.18, 0.10), 3.6)
	w.bridge_beacons.append(t_bcn)
	w._pmesh(SphereMesh.new(), twr_p + Vector3(0, 102.0, 0), t_bcn, root, Vector3.ZERO, Vector3(2.2, 2.2, 2.2))


# ===========================================================================
# 8. 全大湾区真实 3D 多航司停场宽体客机机队（~56 架）+ 廊桥 + 软接触阴影（仅 4+2 DrawCall！）
#    彻底替代卫星图上的“平面白贴纸飞机”，近看滑行与空中俯瞰皆如真实机场实拍！
# ===========================================================================
static func _st_lathe(st: SurfaceTool, profile: Array, seg: int, x_off := 0.0, y_off := 0.0, z_off := 0.0) -> void:
	for i in profile.size() - 1:
		var p0: Vector2 = profile[i]
		var p1: Vector2 = profile[i + 1]
		for j in seg:
			var a0 := TAU * float(j) / float(seg)
			var a1 := TAU * float(j + 1) / float(seg)
			var n0 := Vector3(sin(a0), cos(a0), 0.0)
			var n1 := Vector3(sin(a1), cos(a1), 0.0)
			var A := Vector3(x_off + p0.y * n0.x, y_off + p0.y * n0.y, z_off + p0.x)
			var B := Vector3(x_off + p0.y * n1.x, y_off + p0.y * n1.y, z_off + p0.x)
			var C := Vector3(x_off + p1.y * n1.x, y_off + p1.y * n1.y, z_off + p1.x)
			var D := Vector3(x_off + p1.y * n0.x, y_off + p1.y * n0.y, z_off + p1.x)
			# 外向顺时针绕序
			st.set_normal(n0); st.add_vertex(A)
			st.set_normal(n1); st.add_vertex(B)
			st.set_normal(n1); st.add_vertex(C)
			st.set_normal(n0); st.add_vertex(A)
			st.set_normal(n1); st.add_vertex(C)
			st.set_normal(n0); st.add_vertex(D)


static func _st_wing(st: SurfaceTool, s: float, r: Vector3, le_r: float, te_r: float,
		tip_x: float, tip_y: float, le_t: float, te_t: float, th_r: float, th_t: float) -> void:
	var a := Vector3(r.x * s, r.y + th_r, le_r)
	var b := Vector3(r.x * s, r.y + th_r, te_r)
	var c := Vector3(tip_x * s, tip_y + th_t, te_t)
	var d := Vector3(tip_x * s, tip_y + th_t, le_t)
	var a2 := Vector3(r.x * s, r.y - th_r, le_r)
	var b2 := Vector3(r.x * s, r.y - th_r, te_r)
	var c2 := Vector3(tip_x * s, tip_y - th_t, te_t)
	var d2 := Vector3(tip_x * s, tip_y - th_t, le_t)
	var faces := [
		[[a, b, c, d], Vector3.UP, s < 0.0],
		[[a2, d2, c2, b2], Vector3.DOWN, s < 0.0],
		[[a, d, d2, a2], Vector3(0, 0, -1), s < 0.0],
		[[b, b2, c2, c], Vector3(0, 0, 1), s < 0.0],
		[[d, c, c2, d2], Vector3(s, 0, 0), s < 0.0],
	]
	for f in faces:
		var q: Array = f[0]
		var n: Vector3 = f[1]
		var flip: bool = f[2]
		var verts := [q[0], q[1], q[2], q[0], q[2], q[3]] if not flip else [q[0], q[2], q[1], q[0], q[3], q[2]]
		for v in verts:
			st.set_normal(n)
			st.add_vertex(v)


static func _st_box(st: SurfaceTool, center: Vector3, sz: Vector3) -> void:
	var hx := sz.x * 0.5; var hy := sz.y * 0.5; var hz := sz.z * 0.5
	var x0 := center.x - hx; var x1 := center.x + hx
	var y0 := center.y - hy; var y1 := center.y + hy
	var z0 := center.z - hz; var z1 := center.z + hz
	var quads := [
		[[Vector3(x0, y0, z1), Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y0, z1)], Vector3(0, 0, 1)],
		[[Vector3(x1, y0, z0), Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(x0, y0, z0)], Vector3(0, 0, -1)],
		[[Vector3(x1, y0, z1), Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x1, y0, z0)], Vector3(1, 0, 0)],
		[[Vector3(x0, y0, z0), Vector3(x0, y1, z0), Vector3(x0, y1, z1), Vector3(x0, y0, z1)], Vector3(-1, 0, 0)],
		[[Vector3(x0, y1, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1), Vector3(x0, y1, z1)], Vector3(0, 1, 0)],
		[[Vector3(x0, y0, z1), Vector3(x1, y0, z1), Vector3(x1, y0, z0), Vector3(x0, y0, z0)], Vector3(0, -1, 0)],
	]
	for qd in quads:
		var q: Array = qd[0]
		var n: Vector3 = qd[1]
		for idx in [0, 1, 2, 0, 2, 3]:
			st.set_normal(n)
			st.add_vertex(q[idx])


## 构建 3 层合批宽体客机原型（y=0 为轮胎接地平面，机头朝 -Z，翼展 62m，总面数仅 ~620 三角形）
static func _build_airliner_meshes() -> Array:
	const FY := 5.5  # 机身中轴离地高度

	# ---- 1. 洁白清漆机体：流线型圆截面机身 + 后掠主翼/翼尖小翼 + 平尾 + 双大涵道发短舱 ----
	var st_body := SurfaceTool.new()
	st_body.begin(Mesh.PRIMITIVE_TRIANGLES)
	var f_prof := [
		Vector2(-31.2, 0.08), Vector2(-30.0, 1.35), Vector2(-28.0, 2.38),
		Vector2(-25.0, 2.95), Vector2(-21.0, 3.10), Vector2( 16.5, 3.10),
		Vector2( 22.5, 2.75), Vector2( 27.5, 1.75), Vector2( 31.6, 0.45),
	]
	_st_lathe(st_body, f_prof, 12, 0.0, FY, 0.0)
	# 后掠主翼 + 翼尖斜翘小翼 + 水平尾翼
	for s: float in [-1.0, 1.0]:
		_st_wing(st_body, s, Vector3(2.4, FY - 1.1, 0.0), -7.6, 5.2, 30.8, FY + 0.65, 8.2, 11.4, 0.56, 0.16)
		_st_wing(st_body, s, Vector3(30.4, FY + 0.65, 0.0), 8.2, 11.2, 32.2, FY + 3.1, 9.6, 11.6, 0.14, 0.08)
		_st_wing(st_body, s, Vector3(0.9, FY + 0.4, 0.0), 24.5, 31.0, 11.2, FY + 1.45, 29.8, 32.4, 0.28, 0.10)
		# GE90/Trent 大涵道涡扇发动机短舱 + 吊架
		var e_prof := [
			Vector2(-7.1, 1.55), Vector2(-6.5, 1.88), Vector2(-2.2, 1.86),
			Vector2(-0.1, 1.48), Vector2( 1.2, 0.96),
		]
		_st_lathe(st_body, e_prof, 10, s * 10.2, FY - 2.45, 0.0)
		_st_box(st_body, Vector3(s * 10.2, FY - 0.85, -2.5), Vector3(0.75, 2.0, 5.2))
	var m_body := st_body.commit()

	# ---- 2. 多航司涂装区（逐实例 MultiMesh 上色！）：高耸后掠垂尾 + 发动机涂装环 + 机腹涂装腰线 ----
	var st_liv := SurfaceTool.new()
	st_liv.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 后掠梯形垂直尾翼（双侧厚楔形 + 前后封边）
	var fv := [
		Vector3(0.0, FY + 2.1, 19.5), Vector3(0.0, FY + 2.1, 31.2),
		Vector3(0.0, FY + 13.4, 32.0), Vector3(0.0, FY + 13.4, 27.6),
	]
	for sd: float in [-1.0, 1.0]:
		var n := Vector3(sd, 0.0, 0.0)
		var xo := sd * 0.42
		var vs := [fv[0], fv[1], fv[2], fv[0], fv[2], fv[3]] if sd > 0.0 else [fv[0], fv[2], fv[1], fv[0], fv[3], fv[2]]
		for p in vs:
			st_liv.set_normal(n)
			st_liv.add_vertex(Vector3(xo, p.y, p.z))
	# 垂尾顶部封口
	_st_box(st_liv, Vector3(0.0, FY + 13.35, 29.8), Vector3(0.84, 0.25, 4.4))
	# 机身腰线涂装彩条（左右两侧贴合机身外壁）+ 发动机外罩彩环
	for s: float in [-1.0, 1.0]:
		_st_box(st_liv, Vector3(s * 3.12, FY - 0.55, -2.0), Vector3(0.14, 0.95, 44.0))
		var r_prof := [Vector2(-6.2, 1.93), Vector2(-3.0, 1.92)]
		_st_lathe(st_liv, r_prof, 10, s * 10.2, FY - 2.45, 0.0)
	var m_liv := st_liv.commit()

	# ---- 3. 深色细节：驾驶舱环绕风挡 + 客舱舷窗带 + 发动机黑进气口 + 前/主起落架与轮胎（触地 y=0）----
	var st_dark := SurfaceTool.new()
	st_dark.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 驾驶舱深色风挡玻璃罩
	_st_box(st_dark, Vector3(0.0, FY + 1.05, -27.2), Vector3(3.7, 0.95, 2.2))
	# 客舱舷窗带
	for s: float in [-1.0, 1.0]:
		_st_box(st_dark, Vector3(s * 3.08, FY + 0.80, -3.0), Vector3(0.12, 0.55, 42.0))
		# 发动机进气道黑芯
		_st_box(st_dark, Vector3(s * 10.2, FY - 2.45, -7.05), Vector3(2.8, 2.8, 0.25))
		# 主起落架支柱 + 6 轮小车橡胶轮胎（触地 y=0.05..1.55）
		_st_box(st_dark, Vector3(s * 5.2, 2.2, 2.0), Vector3(0.55, 3.2, 0.55))
		_st_box(st_dark, Vector3(s * 5.2, 0.78, 2.0), Vector3(2.0, 1.5, 4.4))
	# 前起落架支柱 + 双轮胎
	_st_box(st_dark, Vector3(0.0, 2.1, -24.5), Vector3(0.45, 3.0, 0.45))
	_st_box(st_dark, Vector3(0.0, 0.65, -24.5), Vector3(1.5, 1.25, 1.3))
	var m_dark := st_dark.commit()

	return [m_body, m_liv, m_dark]


## 生成十字形软边缘接触阴影贴图（零阴影贴图开销，让每架停场客机都稳稳“压”在停机坪水泥面上！）
static func _make_aircraft_shadow_mat() -> StandardMaterial3D:
	const N := 128
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	for py in N:
		var vz := (float(py) / float(N - 1) - 0.5) * 2.0   # -1=nose, +1=tail
		for px in N:
			var vx := (float(px) / float(N - 1) - 0.5) * 2.0  # -1..+1=wingspan
			# 机身椭圆阴影
			var d_fuse := sqrt((vx / 0.14) * (vx / 0.14) + (vz / 0.88) * (vz / 0.88))
			var s_fuse := 1.0 - smoothstep(0.45, 1.25, d_fuse)
			# 后掠机翼阴影（随 |vx| 向后掠）
			var wing_zc := -0.04 + absf(vx) * 0.28
			var wing_half_c := lerpf(0.20, 0.08, clampf(absf(vx), 0.0, 1.0))
			var d_wing := maxf(absf(vx) / 0.92, absf(vz - wing_zc) / wing_half_c)
			var s_wing := (1.0 - smoothstep(0.42, 1.08, d_wing)) * 0.85
			# 平尾阴影
			var tail_zc := 0.78 + absf(vx) * 0.18
			var d_tail := maxf(absf(vx) / 0.36, absf(vz - tail_zc) / 0.12)
			var s_tail := (1.0 - smoothstep(0.40, 1.05, d_tail)) * 0.72
			var a := clampf(maxf(s_fuse, maxf(s_wing, s_tail)) * 0.56, 0.0, 0.56)
			img.set_pixel(px, py, Color(0.03, 0.04, 0.06, a))
	img.generate_mipmaps()
	var m := StandardMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(img)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	return m


static func build_airport_fleet(w: FlightWorld) -> void:
	var y_hk := FlightWorld.AIRPORT_Y + 0.16
	var y_sz := ZGSZ_Y + 0.16

	# 真实大湾区常见航司涂装色板（国泰玉绿 / 港航深红 / 南航天蓝 / 深圳航空红 / 新航藏蓝 / 快运紫 / 长荣翠绿 / 全日空蓝 / 货运 DHL 金黄 / UPS 棕）
	var pax_liv := [
		Color(0.00, 0.42, 0.40), # Cathay Pacific Jade
		Color(0.00, 0.42, 0.40), # Cathay Pacific (home hub dominant!)
		Color(0.02, 0.56, 0.82), # China Southern Sky Blue
		Color(0.76, 0.12, 0.18), # Hong Kong Airlines / Air China Crimson
		Color(0.36, 0.18, 0.56), # HK Express Purple
		Color(0.09, 0.22, 0.44), # Singapore Airlines Navy
		Color(0.00, 0.48, 0.30), # EVA Air Emerald
		Color(0.10, 0.34, 0.68), # ANA / Korean Air Blue
		Color(0.74, 0.14, 0.16), # Shenzhen Airlines Red
		Color(0.82, 0.62, 0.14), # Hainan / Emirates Gold
	]
	var cargo_liv := [
		Color(0.00, 0.42, 0.40), # Cathay Cargo Jade
		Color(0.90, 0.72, 0.08), # DHL Express Yellow-Gold
		Color(0.28, 0.16, 0.09), # UPS Brown
		Color(0.32, 0.16, 0.54), # FedEx Purple
		Color(0.76, 0.14, 0.16), # Air Hong Kong Crimson
		Color(0.12, 0.26, 0.52), # Atlas / Polar Cargo Blue
	]

	var ac_t: Array[Transform3D] = []
	var ac_c: Array[Color] = []
	var sh_t: Array[Transform3D] = []
	var jb_body: Array[Transform3D] = []
	var jb_pier: Array[Transform3D] = []

	var add_plane := func(pos: Vector3, yaw_rad: float, scl: float, col: Color, with_jb := false):
		var b := Basis(Vector3.UP, yaw_rad)
		ac_t.append(Transform3D(b.scaled(Vector3(scl, scl, scl)), pos))
		ac_c.append(col)
		# 紧贴地面软阴影（+0.15m 避开 Z-fighting）
		sh_t.append(Transform3D(b.scaled(Vector3(66.0 * scl, 1.0, 68.0 * scl)), Vector3(pos.x, pos.y + 0.15, pos.z)))
		if with_jb:
			# 自动在飞机左前舱门（local (-10, 6.2, -32)）向航站楼方向延伸一座 3D 廊桥！
			var jb_p := pos + b * Vector3(-4.5 * scl, 6.2, -38.0 * scl)
			jb_body.append(Transform3D(b.scaled(Vector3(4.2, 3.6, 36.0)), jb_p))
			var col_p := pos + b * Vector3(-4.5 * scl, 2.9, -29.0 * scl)
			jb_pier.append(Transform3D(b.scaled(Vector3(1.5, 5.8, 1.5)), col_p))

	# ---- 1. VHHH 东侧航站楼近机位（玩家在 07R 跑道右侧抬眼即见！严格对齐 3 座廊桥）----
	add_plane.call(Vector3(362.0, y_hk,  42.0), -PI * 0.5, 1.00, pax_liv[0], false) # Cathay 777
	add_plane.call(Vector3(362.0, y_hk, 120.0), -PI * 0.5, 1.02, pax_liv[5], false) # Singapore 777
	add_plane.call(Vector3(362.0, y_hk, 198.0), -PI * 0.5, 0.96, pax_liv[3], false) # HK Airlines A330

	# ---- 2. VHHH 东侧货运停机坪（紧邻 07R/25L 跑道东侧！停满宽体全货机，彻底替换旧贴纸！）----
	var cargo_zs := [-960.0, -825.0, -685.0, -545.0, -405.0, -265.0, -125.0, 325.0]
	for ci in cargo_zs.size():
		add_plane.call(Vector3(368.0, y_hk, cargo_zs[ci]), -PI * 0.5, 0.96 + float(ci % 3) * 0.04, cargo_liv[ci % cargo_liv.size()], false)
	# 外排货运机位（紧靠 07R 滑行道旁）
	add_plane.call(Vector3(205.0, y_hk, -825.0),  PI * 0.5, 0.98, cargo_liv[1], false)
	add_plane.call(Vector3(205.0, y_hk, -185.0),  PI * 0.5, 1.00, cargo_liv[0], false)

	# ---- 3. VHHH 一号客运大楼 T1 Y 形指廊（18 架真实多航司宽体机 + 18 座 3D 廊桥！）----
	var t1_o := Vector3(-1018.0, y_hk, -1428.0)
	var t1_yaw := deg_to_rad(2.44)
	var t1_b := Basis(Vector3.UP, t1_yaw)
	# 中央主干指廊东/西两侧机位
	for ti in 4:
		var lz := -370.0 + float(ti) * 145.0
		# 东侧机位：机头朝 -X (yaw = +PI/2) 面向 T1 主干
		add_plane.call(t1_o + t1_b * Vector3(95.0, 0.0, lz), t1_yaw + PI * 0.5, 0.96 + float(ti % 2) * 0.06, pax_liv[ti % pax_liv.size()], true)
		# 西侧机位：机头朝 +X (yaw = -PI/2) 面向 T1 主干
		add_plane.call(t1_o + t1_b * Vector3(-95.0, 0.0, lz), t1_yaw - PI * 0.5, 0.94 + float((ti + 1) % 2) * 0.07, pax_liv[(ti + 3) % pax_liv.size()], true)
	# 东大堂南侧宽体机位（机头朝 -Z）
	for ex: float in [-180.0, 170.0, 290.0]:
		add_plane.call(t1_o + t1_b * Vector3(ex, 0.0, -395.0), t1_yaw, 1.02, pax_liv[int(abs(ex)) % pax_liv.size()], true)
	# 西南 & 东南 Y 形双翼指廊（精准垂直于 Y 翼停靠：西南翼 -42°，东南翼 +42°！）
	var sw_b := Basis(Vector3.UP, t1_yaw + deg_to_rad(-42.0))
	var se_b := Basis(Vector3.UP, t1_yaw + deg_to_rad( 42.0))
	var sw_c := t1_o + t1_b * Vector3(-175.0, 0.0, 425.0)
	var se_c := t1_o + t1_b * Vector3( 175.0, 0.0, 425.0)
	for yi in 3:
		var ly := -115.0 + float(yi) * 118.0
		add_plane.call(sw_c + sw_b * Vector3(-86.0, 0.0, ly), t1_yaw + deg_to_rad(-42.0) - PI * 0.5, 0.96, pax_liv[(yi + 1) % pax_liv.size()], true)
		add_plane.call(se_c + se_b * Vector3( 86.0, 0.0, ly), t1_yaw + deg_to_rad( 42.0) + PI * 0.5, 0.98, pax_liv[(yi + 4) % pax_liv.size()], true)
	# 北卫星客运廊
	add_plane.call(t1_o + t1_b * Vector3(-340.0, 0.0, -345.0), t1_yaw + PI, 0.84, pax_liv[4], true)

	# ---- 4. VHHH 中场客运廊（Midfield Concourse，8 架宽体机 + 8 座 3D 廊桥！）----
	var mf_o := Vector3(-960.0, y_hk, -85.0)
	for mi in 4:
		var mx := -255.0 + float(mi) * 170.0
		# 北侧机位（机头朝 +Z 面向中场廊）
		add_plane.call(mf_o + t1_b * Vector3(mx, 0.0, -108.0), t1_yaw + PI, 0.96, pax_liv[(mi * 2) % pax_liv.size()], true)
		# 南侧机位（机头朝 -Z 面向中场廊）
		add_plane.call(mf_o + t1_b * Vector3(mx, 0.0,  108.0), t1_yaw,      0.98, pax_liv[(mi * 2 + 1) % pax_liv.size()], true)

	# ---- 5. VHHH 远机位停机坪（Remote Apron Islands，8 架真实 3D 宽体停场机）----
	for rx_i in 4:
		var rx := -1240.0 + float(rx_i) * 175.0
		add_plane.call(Vector3(rx, y_hk,  615.0), t1_yaw + PI, 0.94, pax_liv[(rx_i + 2) % pax_liv.size()], false)
		add_plane.call(Vector3(rx, y_hk, 1020.0), t1_yaw,      0.98, pax_liv[(rx_i + 5) % pax_liv.size()], false)

	# ---- 6. 深圳宝安国际机场 ZGSZ（T3 大飞鱼 + X 卫星厅，16 架真实 3D 宽体客机 + 16 座廊桥！）----
	var sz_yaw := deg_to_rad(-79.61)
	var sz_b := Basis(Vector3.UP, sz_yaw)
	var t3_o := Vector3(-38680.0, y_sz, 730.0)
	var sat_o := Vector3(-39950.6, y_sz, 1021.1)
	# T3 主脊南北两侧停机位（6 架）+ 十字指廊停机位（4 架）
	for si in 3:
		var sz_l := -220.0 + float(si) * 165.0
		add_plane.call(t3_o + sz_b * Vector3(-96.0, 0.0, sz_l), sz_yaw - PI * 0.5, 0.96, pax_liv[(si + 2) % pax_liv.size()], true)
		add_plane.call(t3_o + sz_b * Vector3( 96.0, 0.0, sz_l), sz_yaw + PI * 0.5, 0.94, pax_liv[(si + 8) % pax_liv.size()], true)
	for sx: float in [-180.0, 180.0]:
		add_plane.call(t3_o + sz_b * Vector3(sx, 0.0, -54.0), sz_yaw + PI, 0.92, pax_liv[2], true)
		add_plane.call(t3_o + sz_b * Vector3(sx, 0.0, 145.0), sz_yaw,      0.92, pax_liv[8], true)
	# X 形卫星厅四翼停机位（6 架）
	for sx_ang: float in [42.0, -42.0]:
		var sb := Basis(Vector3.UP, sz_yaw + deg_to_rad(sx_ang))
		for k: float in [-185.0, 185.0]:
			add_plane.call(sat_o + sb * Vector3(k, 0.0, 92.0), sz_yaw + deg_to_rad(sx_ang), 0.92, pax_liv[int(abs(k + sx_ang)) % pax_liv.size()], true)
		add_plane.call(sat_o + sb * Vector3(0.0, 0.0, -96.0), sz_yaw + deg_to_rad(sx_ang) + PI, 0.90, pax_liv[2], true)

	# ---- 4 个极省性能的 MultiMesh 提交全部 61 架 3D 客机 + 软接触阴影 + 42 座廊桥！----
	var ac_meshes := _build_airliner_meshes()
	var mat_body := w._mat(Color(0.93, 0.94, 0.96), 0.24, 0.16)
	var mat_liv := w._mat(Color.WHITE, 0.24, 0.16)
	mat_liv.vertex_color_use_as_albedo = true

	var mat_dark := w._mat(Color(0.08, 0.10, 0.13), 0.48, 0.18)

	var sh_quad := PlaneMesh.new()
	sh_quad.size = Vector2(1.0, 1.0)
	var mat_sh := _make_aircraft_shadow_mat()

	# 分 VHHH / ZGSZ 自动按 5000m 空间分块，12km 可视距离（飞香港不画深圳飞机，飞深圳不画香港飞机！）
	w._build_multi(ac_t, ac_meshes[0], mat_body, [], false, 5000.0, 12000.0)
	w._build_multi(ac_t, ac_meshes[1], mat_liv, ac_c, false, 5000.0, 12000.0)
	w._build_multi(ac_t, ac_meshes[2], mat_dark, [], false, 5000.0, 8000.0)
	w._build_multi(sh_t, sh_quad, mat_sh, [], false, 5000.0, 9000.0)

	# 批量 3D 廊桥
	var mat_jb := w._mat(Color(0.76, 0.79, 0.82), 0.42, 0.28)
	var mat_jbp := w._mat(Color(0.24, 0.27, 0.31), 0.65, 0.25)
	if jb_body.size() > 0:
		w._build_multi(jb_body, w._unit_box(), mat_jb, [], false, 5000.0, 9000.0)
		w._build_multi(jb_pier, w._unit_box(), mat_jbp, [], false, 5000.0, 6000.0)


static func _add_local_multi(parent: Node3D, trans: Array[Transform3D], mesh: Mesh, mat: Material, vis_range: float) -> void:
	if trans.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = trans.size()
	for i in trans.size():
		mm.set_instance_transform(i, trans[i])
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.visibility_range_end = vis_range
	parent.add_child(inst)


static func _h2(i: float, j: float) -> float:
	var s := sin(i * 127.1 + j * 311.7) * 43758.5453123
	return s - floorf(s)
