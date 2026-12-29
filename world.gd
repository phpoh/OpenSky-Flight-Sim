class_name FlightWorld
extends Node3D
## 真实地景 / 卫星影像 / DEM 地形 / 动态海洋 / 3D 云层 / 机场 / 植被 / 城市
## 香港赤鱲角 (VHHH) + 大屿山真实 16-bit DEM & 4K 卫星正射影像 + GPU PBR 着色器

const AIRPORT_Y := 12.0
const TERRAIN_SIZE := 72000.0
const TERRAIN_OFFSET := Vector2(-14000.0, -12000.0)
const DEM_RES := 1025

# 真实素材：只在 _ready 时 load 一次
var sky_panorama: Texture2D
var grass_albedo: Texture2D
var grass_normal: Texture2D
var runway_albedo: Texture2D
var runway_normal: Texture2D
var sat_albedo: Texture2D
var airport_hd_tex: Texture2D
var hk_downtown_hd_tex: Texture2D
var sz_bay_hd_tex: Texture2D
var sz_futian_hd_tex: Texture2D
var szx_airport_hd_tex: Texture2D
var dem_normal_tex: Texture2D
var water_mask_tex: Texture2D
var urban_mask_img: Image
var forest_mask_img: Image
var dem_heights := PackedFloat32Array()
var has_real_dem := false

# 动态机场设施引用（由 plane.gd 每帧/定时驱动）
var papi_south_mats: Array[StandardMaterial3D] = []  # 36 号跑道（向 -Z 进近，位于 z=+560）
var papi_north_mats: Array[StandardMaterial3D] = []  # 18 号跑道（向 +Z 进近，位于 z=-560）
var windsock_pivot: Node3D
var windsock_cones: Array[MeshInstance3D] = []
var cloud_root: Node3D
var env_res: Environment
var sun_light: DirectionalLight3D
var fill_light: DirectionalLight3D
var bounce_light: DirectionalLight3D
var terrain_smat: ShaderMaterial
var water_smat: ShaderMaterial
var cloud_smat: ShaderMaterial
var _building_smats: Array[ShaderMaterial] = []
var radar_bar: Node3D
var ships_moving: Array = []   # [{node, dir, speed, origin}]
var bridge_beacons: Array[StandardMaterial3D] = []
var time_mode := 0             # 0=午后晴空, 1=黄金日落, 2=暮色微光
func time_mode_name() -> String:
	return Loc.t("time_%d" % time_mode)
var _world_t := 0.0

# 高度场噪声：大尺度大陆 + 山脊 + 河谷 + 中/detail/微小细节
var mountain := FastNoiseLite.new()
var ridge_noise := FastNoiseLite.new()
var valley := FastNoiseLite.new()
var detail := FastNoiseLite.new()
var fine := FastNoiseLite.new()
# 地貌分区噪声（森林 / 农田 / 岩雪），烘焙与植被共用同一场，保证斑块对齐
var patch := FastNoiseLite.new()
var macro_a := FastNoiseLite.new()
var macro_b := FastNoiseLite.new()
var rng := RandomNumberGenerator.new()

func _ready() -> void:
	add_to_group("world")
	# 启动时一次校准 Retina 高分屏 3D 渲染比例（杜绝 2560×1600 Retina 4 倍像素吞吐拖垮核显，
	# 同时全程锁定不中途切分辨率，兼顾 2× Retina 超清文字/小地图 与 丝滑稳锁 60 FPS！）
	_apply_retina_scale()
	get_viewport().size_changed.connect(_apply_retina_scale)

func _apply_retina_scale() -> void:
	var vp := get_tree().root
	if vp == null:
		return
	var sz := vp.size
	var pixels := float(maxi(sz.x, 1)) * float(maxi(sz.y, 1))
	# 目标 3D 渲染总像素约 115 万（等效 1360×850 清晰度；HUD/小地图/文字仍保持原生 2560×1600 Retina 锐度！）
	var target_px := 1150000.0
	var sc := 1.0 if pixels <= target_px * 1.12 else clampf(sqrt(target_px / pixels), 0.50, 1.0)
	if absf(vp.scaling_3d_scale - sc) > 0.01:
		vp.scaling_3d_scale = sc
	_load_assets()
	rng.seed = 20261118

	mountain.seed = 1337
	mountain.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	mountain.fractal_octaves = 4

	ridge_noise.seed = 24601
	ridge_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	ridge_noise.fractal_octaves = 3

	valley.seed = 90210
	valley.noise_type = FastNoiseLite.TYPE_SIMPLEX
	valley.fractal_octaves = 2

	detail.seed = 7331
	detail.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	detail.fractal_octaves = 2

	fine.seed = 31415
	fine.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fine.fractal_octaves = 2

	patch.seed = 5150
	patch.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	patch.fractal_octaves = 3

	macro_a.seed = 8801
	macro_a.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	macro_a.fractal_octaves = 3
	macro_b.seed = 8802
	macro_b.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	macro_b.fractal_octaves = 2

	_build_sky()
	_build_terrain()
	_build_airport()
	_build_vegetation()
	_build_city()
	_build_hongkong_landmarks()
	_build_clouds()
	set_time_mode(0)

## 飞机物理依赖此函数：优先从真实 1025x1025 粤港澳大湾区 72km DEM 双线性插值；香港/深圳机场核心区严格平坦。
func height_at(x: float, z: float) -> float:
	if has_real_dem:
		var half := TERRAIN_SIZE * 0.5
		var lx := x - TERRAIN_OFFSET.x
		var lz := z - TERRAIN_OFFSET.y
		if absf(lx) >= half or absf(lz) >= half:
			return -3.5
		var fx := (lx + half) / TERRAIN_SIZE * float(DEM_RES - 1)
		var fz := (lz + half) / TERRAIN_SIZE * float(DEM_RES - 1)
		return _sample_grid(dem_heights, DEM_RES, fx, fz)
	# 回退程序化地形（仅当 DEM 缺失时）
	# 大尺度大陆起伏（约 2.6 km 波长）
	var base := mountain.get_noise_2d(x * 0.00038, z * 0.00038) * 0.5 + 0.5
	# 山脊：|noise| 越低越尖，叠加到高处，塑造刃脊感
	var ridge := 1.0 - absf(ridge_noise.get_noise_2d(x * 0.0010, z * 0.0010))
	# 河谷：沿低频噪声零线侵蚀
	var rv := absf(valley.get_noise_2d(x * 0.00065, z * 0.00065))
	var carve := 1.0 - smoothstep(0.015, 0.19, rv)
	# 中尺度丘陵 + 细碎石质感
	var mid := detail.get_noise_2d(x * 0.0018, z * 0.0018) * 28.0
	var fine_n := fine.get_noise_2d(x * 0.013, z * 0.013) * 3.5

	# 山地剖面：远处群峰最高约 1700 m（明显高出巡航视点，形成带雪顶的真实山脊天际线），河谷下切
	var hm := base * 2500.0 - 480.0 + (ridge - 0.55) * 900.0 * base
	hm -= carve * 170.0 * (0.35 + 0.65 * base)
	hm += mid * 1.4 + fine_n

	# 平原浅丘：机场外围只有 2~12 m 的平缓起伏
	var low := detail.get_noise_2d(x * 0.0011, z * 0.0011) * 9.0 + fine.get_noise_2d(x * 0.012, z * 0.012) * 1.4 + 4.5
	var d := Vector2(x, z).length()
	var plain := smoothstep(1500.0, 5200.0, d)
	var h := lerpf(AIRPORT_Y, AIRPORT_Y + low, plain)
	h = lerpf(h, hm, smoothstep(4600.0, 9500.0, d))
	# 地图边界收坡：地形是一个 26 km 方块，旧版在边界处直接垂直切断，
	# 从空中看就是地平线上一圈"平顶高墙"。距边界 2.8 km 内把高度平滑降回平原，
	# 远山于是呈现自然起伏的山脊天际线。
	var edge_d := TERRAIN_SIZE * 0.5 - maxf(absf(x), absf(z))
	var edge_fade := smoothstep(0.0, 2800.0, edge_d)
	h = lerpf(AIRPORT_Y - 0.8, h, edge_fade)
	# 机场核心区（d < 1100）严格平坦，确保跑道/滑行道/物理完全一致
	var flat := clampf((d - 1100.0) / 420.0, 0.0, 1.0)
	flat = flat * flat * (3.0 - 2.0 * flat)
	return lerpf(AIRPORT_Y, h, flat)

# ================= 通用工具 =================
func _mat(color: Color, rough := 0.9, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	return m

func _box(size: Vector3, pos: Vector3, mat: Material, with_col := false) -> MeshInstance3D:
	var b := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	b.mesh = bm
	b.position = pos
	b.material_override = mat
	add_child(b)
	if with_col:
		_static_box(size, pos)
	return b

func _static_box(size: Vector3, pos: Vector3) -> void:
	var sb := StaticBody3D.new()
	sb.position = pos
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	sb.add_child(cs)
	add_child(sb)

## 一组合一绘制的盒子（标线 / 灯 / 数字），默认不投影以省性能
func _multi_box(trans: Array, mat: Material, shadow := false) -> MultiMeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = bm
	mm.instance_count = trans.size()
	for i in trans.size():
		mm.set_instance_transform(i, trans[i])
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.material_override = mat
	if not shadow:
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(inst)
	return inst

## 单个 MultiMeshInstance3D 构造（可带每实例颜色）
func _multi_instance(trans: Array, mesh: Mesh, mat: Material, colors: Array, cast_shadow: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	var use_col := colors.size() == trans.size() and trans.size() > 0
	if use_col:
		mm.use_colors = true
	mm.instance_count = trans.size()
	for i in trans.size():
		mm.set_instance_transform(i, trans[i])
		if use_col:
			mm.set_instance_color(i, colors[i])
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.material_override = mat
	if not cast_shadow:
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(inst)
	return inst

## 通用 MultiMesh 构造（可带每实例颜色）；chunk_size>0 时按网格分桶（每桶以桶中心为原点）
## 并设 visibility_range，远处整桶不进入渲染，省下该桶全部顶点处理（核显首要开销）
func _build_multi(trans: Array, mesh: Mesh, mat: Material, colors: Array = [], cast_shadow := true, chunk_size := 0.0, vis_range := 0.0) -> MultiMeshInstance3D:
	var use_col := colors.size() == trans.size()
	if chunk_size <= 0.0 or trans.size() == 0:
		return _multi_instance(trans, mesh, mat, colors if use_col else [], cast_shadow)
	var buckets := {}
	for i in trans.size():
		var o: Vector3 = trans[i].origin
		var key := Vector2i(floori(o.x / chunk_size), floori(o.z / chunk_size))
		if not buckets.has(key):
			buckets[key] = [[], []]
		var b: Array = buckets[key]
		b[0].append(trans[i])
		if use_col:
			b[1].append(colors[i])
	var last_inst: MultiMeshInstance3D = null
	for key in buckets.keys():
		var bk: Array = buckets[key]
		var k: Vector2i = key
		var center := Vector3((float(k.x) + 0.5) * chunk_size, 0.0, (float(k.y) + 0.5) * chunk_size)
		var local: Array = []
		for t in bk[0]:
			var xf: Transform3D = t
			xf.origin -= center
			local.append(xf)
		var inst := _multi_instance(local, mesh, mat, bk[1], cast_shadow)
		inst.position = center
		if vis_range > 0.0:
			inst.visibility_range_end = vis_range
			inst.set_meta("vis_base", vis_range)
			_chunk_insts.append(inst)
		last_inst = inst
	return last_inst

## 自适应质量调节器接口（hud 调用）：地形细节采样距离 / 分块可视距离 / 阴影距离同步缩放
var _chunk_insts: Array = []

func set_perf(detail_scale: float, range_factor: float, shadow_dist: float, simple_ground: float = 0.0) -> void:
	if is_instance_valid(terrain_smat):
		terrain_smat.set_shader_parameter("detail_dist_scale", detail_scale)
		terrain_smat.set_shader_parameter("simple_ground", simple_ground)
	if is_instance_valid(sun_light):
		sun_light.directional_shadow_max_distance = shadow_dist
	for n in _chunk_insts:
		if is_instance_valid(n):
			n.visibility_range_end = float(n.get_meta("vis_base")) * range_factor

func _emissive(color: Color, energy := 2.0) -> StandardMaterial3D:
	var m := _mat(color, 0.5)
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	return m

## 真实素材只在进入场景时加载一次（1 张 HDR 全景 + 4K 卫星正射 + 2K DEM 法线 + 2 组 PBR）
func _load_assets() -> void:
	sky_panorama = load("res://assets/sky.hdr")
	grass_albedo = load("res://assets/grass_diff.jpg")
	grass_normal = load("res://assets/grass_nor.jpg")
	runway_albedo = load("res://assets/runway_diff.jpg")
	runway_normal = load("res://assets/runway_nor.jpg")
	if ResourceLoader.exists("res://assets/terrain/satellite_baked.png"):
		sat_albedo = load("res://assets/terrain/satellite_baked.png")
	if ResourceLoader.exists("res://assets/terrain/airport_hd_baked.png"):
		airport_hd_tex = load("res://assets/terrain/airport_hd_baked.png")
	if ResourceLoader.exists("res://assets/terrain/hk_downtown_hd_baked.png"):
		hk_downtown_hd_tex = load("res://assets/terrain/hk_downtown_hd_baked.png")
	if ResourceLoader.exists("res://assets/terrain/sz_bay_hd_baked.png"):
		sz_bay_hd_tex = load("res://assets/terrain/sz_bay_hd_baked.png")
	if ResourceLoader.exists("res://assets/terrain/sz_futian_hd_baked.png"):
		sz_futian_hd_tex = load("res://assets/terrain/sz_futian_hd_baked.png")
	if ResourceLoader.exists("res://assets/terrain/szx_airport_hd_baked.png"):
		szx_airport_hd_tex = load("res://assets/terrain/szx_airport_hd_baked.png")
	if ResourceLoader.exists("res://assets/terrain/dem_normal.png"):
		dem_normal_tex = load("res://assets/terrain/dem_normal.png")
	if ResourceLoader.exists("res://assets/terrain/water_mask.png"):
		water_mask_tex = load("res://assets/terrain/water_mask.png")
	if ResourceLoader.exists("res://assets/terrain/urban_mask.png"):
		var ut: Texture2D = load("res://assets/terrain/urban_mask.png")
		if ut != null:
			urban_mask_img = ut.get_image()
	if ResourceLoader.exists("res://assets/terrain/forest_mask.png"):
		var ft: Texture2D = load("res://assets/terrain/forest_mask.png")
		if ft != null:
			forest_mask_img = ft.get_image()
	var f := FileAccess.open("res://assets/terrain/dem_height.bin", FileAccess.READ)
	if f != null:
		var raw := f.get_buffer(DEM_RES * DEM_RES * 4)
		f.close()
		if raw.size() == DEM_RES * DEM_RES * 4:
			dem_heights = raw.to_float32_array()
			has_real_dem = true

func _mask_at(img: Image, x: float, z: float) -> float:
	if img == null:
		return 0.0
	var half := TERRAIN_SIZE * 0.5
	var lx := x - TERRAIN_OFFSET.x
	var lz := z - TERRAIN_OFFSET.y
	if absf(lx) >= half or absf(lz) >= half:
		return 0.0
	var ix := clampi(int((lx + half) / TERRAIN_SIZE * float(img.get_width() - 1)), 0, img.get_width() - 1)
	var iz := clampi(int((lz + half) / TERRAIN_SIZE * float(img.get_height() - 1)), 0, img.get_height() - 1)
	return img.get_pixel(ix, iz).r

## 沥青铺装材质：复用真实 PBR 贴图，uv1_scale 按世界米数缩放 BoxMesh 的 0..1 UV
func _paved_material(u_repeat: float, v_repeat: float, tint: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.albedo_texture = runway_albedo
	m.normal_texture = runway_normal
	m.normal_scale = 0.7
	m.roughness = 0.95
	m.uv1_scale = Vector3(u_repeat, v_repeat, 1.0)
	m.texture_repeat = true
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m

# ================= 天空 / 大气 / 光照 =================
func _build_sky() -> void:
	# 真实 HDRI 全景天空（Poly Haven kloofendal 晴空）：Godot 4.3 可直接把 .hdr
	# 当作 PanoramaSkyMaterial 的全景纹理，真实蓝天 / 白云 / 大气散射一次到位。
	var sky_mat := PanoramaSkyMaterial.new()
	sky_mat.panorama = sky_panorama
	sky_mat.filter = true

	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256

	var env := Environment.new()
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	# 用 HDRI 自身的 radiance 提供环境光，颜色随天顶/太阳自然变化
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.05
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.06
	env.tonemap_white = 6.5
	# 关闭全屏 Glow 后处理，Intel Iris Plus 1600x900 可省 ~6-8 ms 帧时间，同时保持锐利画面
	env.glow_enabled = false
	# 远景距离雾仅作为远端地平线兜底，核心大气散射由 terrain/water shader 精确按距离与高度计算
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.60, 0.74, 0.90)
	env.fog_light_energy = 1.0
	env.fog_density = 0.000012
	env.fog_aerial_perspective = 0.0
	env.fog_sky_affect = 0.08
	env.fog_sun_scatter = 0.0

	var we := WorldEnvironment.new()
	we.environment = env
	env_res = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun_light = sun
	# 太阳放在追尾机位右后上方：机身侧面/尾翼受光、机腹有地面反光，
	# 阴影投向前左方，不再让默认视角永远对着背光面。
	sun.rotation_degrees = Vector3(-46, 62, 0)
	sun.light_energy = 1.18
	sun.light_color = Color(1.0, 0.95, 0.86)
	sun.light_size = 0.008
	sun.shadow_enabled = true
	# 单级联正交阴影 + 1024 图集（仅玩家 73m 宽体机投影，135m 覆盖下阴影反而更锐利，同时省 75% shadow pass 开销！）
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 135.0
	# 消除波音 777 曲面机腹在 Forward+ 下的斜纹阴影自遮挡伪影（shadow acne）
	sun.shadow_bias = 0.085
	sun.shadow_normal_bias = 0.14
	sun.directional_shadow_fade_start = 0.85
	sun.light_cull_mask = 1   # 只照外部世界；座舱内部由 plane.gd 的座舱灯(层 2)单独打光
	add_child(sun)

	# 天空补光：无阴影的冷色副光，照亮背阳建筑立面与机翼阴暗面（杜绝死黑立面）
	var fill := DirectionalLight3D.new()
	fill_light = fill
	fill.rotation_degrees = Vector3(-32, 235, 0)
	fill.light_energy = 0.44
	fill.light_color = Color(0.76, 0.85, 1.0)
	fill.shadow_enabled = false
	fill.light_cull_mask = 1
	add_child(fill)

	# 地面反光（bounce light）：太阳光照到跑道/草地后从下方反射上来的暖灰光。
	# 没有它，机腹、机翼下表面和背光面会黑成剪影（旧版"机腹全黑"的根因）。
	var bounce := DirectionalLight3D.new()
	bounce_light = bounce
	bounce.rotation_degrees = Vector3(118, 20, 0)
	bounce.light_energy = 0.34
	bounce.light_color = Color(0.86, 0.82, 0.74)
	bounce.shadow_enabled = false
	bounce.light_cull_mask = 1
	add_child(bounce)

# ================= 地形 + 碰撞高度图 + 动态海洋 =================
func _build_terrain() -> void:
	# 72km x 72km 粤港澳大湾区自适应分块地形（12x12 = 144 块，每块 6km）：
	# - 陆地/海岸/机场/山脉块：40x40 段（150m/格 + 2048² 真实 DEM 法线），视锥剔除仅提交视野内 ~18 块
	# - 纯远海块（全块高程 <= -1.0m）：自动降为 4x4 段（32 三角形），省下近半顶点开销！
	const SEG := 480
	const TILES := 12
	const DETAIL_TILE := 450.0
	var w := SEG + 1
	var cell := TERRAIN_SIZE / float(SEG)
	var tseg := SEG / TILES
	var tw := tseg + 1
	var half := TERRAIN_SIZE * 0.5
	var min_x := TERRAIN_OFFSET.x - half
	var min_z := TERRAIN_OFFSET.y - half

	var h_data := PackedFloat32Array()
	h_data.resize(w * w)
	for iz in w:
		for ix in w:
			h_data[iz * w + ix] = height_at(min_x + cell * float(ix), min_z + cell * float(iz))

	var mat: Material
	var terrain_shader := load("res://shaders/terrain.gdshader") as Shader
	if has_real_dem and sat_albedo != null and dem_normal_tex != null and terrain_shader != null:
		var sm := ShaderMaterial.new()
		sm.shader = terrain_shader
		sm.set_shader_parameter("satellite_tex", sat_albedo)
		if airport_hd_tex != null:
			sm.set_shader_parameter("airport_hd_tex", airport_hd_tex)
		if hk_downtown_hd_tex != null:
			sm.set_shader_parameter("hk_downtown_hd_tex", hk_downtown_hd_tex)
		if sz_bay_hd_tex != null:
			sm.set_shader_parameter("sz_bay_hd_tex", sz_bay_hd_tex)
		if sz_futian_hd_tex != null:
			sm.set_shader_parameter("sz_futian_hd_tex", sz_futian_hd_tex)
		if szx_airport_hd_tex != null:
			sm.set_shader_parameter("szx_airport_hd_tex", szx_airport_hd_tex)
		sm.set_shader_parameter("dem_normal_tex", dem_normal_tex)
		sm.set_shader_parameter("detail_albedo", grass_albedo)
		sm.set_shader_parameter("detail_normal", grass_normal)
		sm.set_shader_parameter("terrain_size", TERRAIN_SIZE)
		sm.set_shader_parameter("terrain_offset", TERRAIN_OFFSET)
		sm.set_shader_parameter("detail_dist_scale", 0.65)
		terrain_smat = sm
		mat = sm
	else:
		var std := StandardMaterial3D.new()
		std.albedo_texture = _bake_terrain_albedo(h_data, w, cell)
		std.albedo_color = Color(1.06, 1.06, 1.06)
		std.detail_enabled = true
		std.detail_albedo = _neutral_detail_texture()
		std.detail_normal = grass_normal
		std.detail_uv_layer = BaseMaterial3D.DETAIL_UV_2
		std.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MUL
		std.normal_scale = 0.55
		std.roughness = 0.95
		std.texture_repeat = true
		std.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		mat = std

	for tz in TILES:
		for tx in TILES:
			var ox := tx * tseg
			var oz := tz * tseg
			# 检测整块是否为纯海床（全部顶点 <= -1.2m）：纯海床在水面之下，只需 4x4 极简网格！
			var max_th := -999.0
			for lz in tw:
				var row_off := (oz + lz) * w + ox
				for lx in tw:
					var hv := h_data[row_off + lx]
					if hv > max_th:
						max_th = hv
			var step_i := 10 if max_th <= -1.2 else 1
			var sub := tseg / step_i
			var sub_w := sub + 1

			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for lz in sub_w:
				for lx in sub_w:
					var gx := ox + lx * step_i
					var gz := oz + lz * step_i
					var idx := gz * w + gx
					var px := min_x + cell * float(gx)
					var pz := min_z + cell * float(gz)
					st.set_uv(Vector2(float(gx) / float(SEG), float(gz) / float(SEG)))
					st.set_uv2(Vector2(px, pz) / DETAIL_TILE)
					st.add_vertex(Vector3(px, h_data[idx], pz))
			for lz in sub:
				for lx in sub:
					var a := lz * sub_w + lx
					var b := a + 1
					var d := a + sub_w
					var c := d + 1
					st.add_index(a)
					st.add_index(b)
					st.add_index(c)
					st.add_index(a)
					st.add_index(c)
					st.add_index(d)
			st.generate_normals()
			var tile := MeshInstance3D.new()
			tile.mesh = st.commit()
			tile.material_override = mat
			tile.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(tile)

	# 物理引擎高度图：严格平移到 TERRAIN_OFFSET，覆盖整个 72km 粤港澳大湾区山脉与岛屿
	var terrain_body := StaticBody3D.new()
	terrain_body.position = Vector3(TERRAIN_OFFSET.x, 0.0, TERRAIN_OFFSET.y)
	var terrain_col := CollisionShape3D.new()
	var hmap := HeightMapShape3D.new()
	hmap.map_width = w
	hmap.map_depth = w
	hmap.map_data = h_data
	terrain_col.shape = hmap
	terrain_col.scale = Vector3(cell, 1.0, cell)
	terrain_body.add_child(terrain_col)
	add_child(terrain_body)

	# 动态深蓝南海/珠江口海面（y = 0.0，220 km 延伸至天际线，覆盖全大湾区与深圳外海）
	var water := MeshInstance3D.new()
	var wm := PlaneMesh.new()
	wm.size = Vector2(220000.0, 220000.0)
	wm.subdivide_width = 24
	wm.subdivide_depth = 24
	water.mesh = wm
	water.position = Vector3(TERRAIN_OFFSET.x, 0.0, TERRAIN_OFFSET.y)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var water_shader := load("res://shaders/water.gdshader") as Shader
	if water_shader != null:
		var wmat := ShaderMaterial.new()
		wmat.shader = water_shader
		if water_mask_tex != null:
			wmat.set_shader_parameter("water_mask_tex", water_mask_tex)
		wmat.set_shader_parameter("terrain_size", TERRAIN_SIZE)
		wmat.set_shader_parameter("terrain_offset", TERRAIN_OFFSET)
		water_smat = wmat
		water.material_override = wmat
	else:
		water.material_override = _mat(Color(0.02, 0.08, 0.16), 0.10, 0.18)
	add_child(water)

## 双线性采样规则高度图（烘焙时避免再次调用昂贵的 height_at）
func _sample_grid(d: PackedFloat32Array, w: int, fx: float, fz: float) -> float:
	var x0f := floorf(fx)
	var z0f := floorf(fz)
	var x0 := clampi(int(x0f), 0, w - 1)
	var z0 := clampi(int(z0f), 0, w - 1)
	var x1 := mini(x0 + 1, w - 1)
	var z1 := mini(z0 + 1, w - 1)
	var tx := clampf(fx - x0f, 0.0, 1.0)
	var tz := clampf(fz - z0f, 0.0, 1.0)
	var a := lerpf(d[z0 * w + x0], d[z0 * w + x1], tx)
	var b := lerpf(d[z1 * w + x0], d[z1 * w + x1], tx)
	return lerpf(a, b, tz)

func _hash2(i: int, j: int) -> float:
	var s := sin(float(i) * 127.1 + float(j) * 311.7) * 43758.5453123
	return s - floorf(s)

## 森林/林地密度场（烘焙与 3D 树木共用，斑块严格对齐）
## 两套中尺度噪声打散成 300~900 m 的零散林斑，避免整块大陆级深绿色块。
func _forest_density(x: float, z: float) -> float:
	var n := patch.get_noise_2d(x * 0.0028, z * 0.0028) * 0.58 + macro_b.get_noise_2d(x * 0.0052, z * 0.0052) * 0.42
	var region := 0.78 + 0.22 * macro_a.get_noise_2d(x * 0.00028 + 11.0, z * 0.00028 - 7.0)
	return smoothstep(0.12, 0.30, n * region)

## 农田适宜度（保留给植被生成：仅用于排除田块中心的树丛）
func _farm_density(x: float, z: float, h: float, slope: float) -> float:
	return (1.0 - _forest_density(x, z)) * (1.0 - smoothstep(0.025, 0.10, slope)) * (1.0 - smoothstep(380.0, 480.0, h))

## 农田单块颜色：小麦/橄榄/休耕/牧草等真实航拍色
func _field_color(r: float) -> Color:
	var pal := [
		Color(0.33, 0.39, 0.16), Color(0.55, 0.50, 0.27), Color(0.23, 0.30, 0.13),
		Color(0.43, 0.33, 0.21), Color(0.47, 0.51, 0.22), Color(0.60, 0.55, 0.35),
	]
	var f := clampf(r, 0.0, 0.9999) * float(pal.size())
	var i := int(f)
	var t := f - float(i)
	return pal[i].lerp(pal[(i + 1) % pal.size()], t * 0.25)

## 一次烘焙全地形宏观航拍配色（2048²，约 12.7 米/像素），只在 _ready 调用
func _bake_terrain_albedo(h_data: PackedFloat32Array, w: int, cell: float) -> ImageTexture:
	# 1024² 烘焙（约 25 m/像素）：低空掠过农田时田块边界清晰，不再糊成大色块；
	# 米级颗粒仍由 UV2 的真实 PBR 细节层提供。
	const RES := 1024
	var grad := PackedFloat32Array()
	grad.resize(w * w)
	for iz in w:
		for ix in w:
			var x0 := maxi(0, ix - 1)
			var x1 := mini(w - 1, ix + 1)
			var z0 := maxi(0, iz - 1)
			var z1 := mini(w - 1, iz + 1)
			var gx := (h_data[iz * w + x1] - h_data[iz * w + x0]) / ((x1 - x0) * cell)
			var gz := (h_data[z1 * w + ix] - h_data[z0 * w + ix]) / ((z1 - z0) * cell)
			grad[iz * w + ix] = sqrt(gx * gx + gz * gz)

	var img := Image.create(RES, RES, false, Image.FORMAT_RGB8)
	var step := TERRAIN_SIZE / float(RES)
	var half := TERRAIN_SIZE * 0.5
	# 农田色板（橄榄 / 小麦 / 浅绿 / 犁地棕 / 牧草 / 麦茬 / 深绿），循环外分配一次
	var pr := [0.34, 0.48, 0.26, 0.42, 0.30, 0.52, 0.23]
	var pg := [0.40, 0.46, 0.32, 0.32, 0.42, 0.47, 0.28]
	var pb := [0.18, 0.26, 0.15, 0.19, 0.23, 0.30, 0.14]
	for py in RES:
		var z := -half + (float(py) + 0.5) * step
		var fz := (z + half) / cell
		for px in RES:
			var x := -half + (float(px) + 0.5) * step
			var fx := (x + half) / cell
			var h := _sample_grid(h_data, w, fx, fz)
			var slope := _sample_grid(grad, w, fx, fz)

			# 三次噪声采样（林斑/农田/岩雪均复用，避免重复调用）
			var n_big := macro_a.get_noise_2d(x * 0.00028, z * 0.00028)
			var n_reg := macro_b.get_noise_2d(x * 0.0013, z * 0.0013)
			var n_fine := patch.get_noise_2d(x * 0.0075, z * 0.0075)

			# 机场地面设施覆盖区：1250 m 内不画森林农田，保持平整草地色
			var dc := sqrt(x * x + z * z)
			var landmask := smoothstep(1250.0, 1750.0, dc)

			# 草地底色：随细节噪声自然明暗变化（略降饱和，贴近真实航拍草地）
			var gv := 0.84 + 0.30 * (n_fine * 0.5 + 0.5)
			var r := 0.235 * gv
			var g := 0.315 * gv
			var b := 0.125 * gv

			# ---- 林地斑块（与 3D 树木共用同一个 _forest_density 场，斑块严格对齐）----
			var fd := _forest_density(x, z)
			var forest := fd * (1.0 - smoothstep(400.0, 500.0, h)) * 0.92 * landmask
			if forest > 0.001:
				var fv2 := 0.86 + 0.28 * (n_fine * 0.5 + 0.5)
				r += (0.085 * fv2 - r) * forest
				g += (0.175 * fv2 - g) * forest
				b += (0.075 * fv2 - b) * forest

			# ---- 农田：平原主体地貌。420 m 大方格再切成两块条田，按哈希选作物色 ----
			var flatmask := (1.0 - smoothstep(0.025, 0.10, slope)) * (1.0 - smoothstep(380.0, 480.0, h)) * landmask
			var farm := flatmask * (1.0 - forest * 0.95)
			if farm > 0.01:
				const FS := 420.0
				var cx := floorf(x / FS)
				var cz := floorf(z / FS)
				var icx := int(cx)
				var icz := int(cz)
				var r1 := _hash2(icx, icz)
				var r2 := _hash2(icx + 77, icz + 131)
				var r3 := _hash2(icx + 19, icz + 43)
				var lx := x - cx * FS
				var lz := z - cz * FS
				# 每格沿一个方向切成两块条田（切分位置 35%~65% 随机）
				var cut := FS * (0.35 + 0.30 * r3)
				var split_b: bool
				var split_pos: float
				var edge_a: float
				if r3 < 0.5:
					split_b = lx > cut
					split_pos = absf(lx - cut)
					edge_a = minf(lx, FS - lx)
				else:
					split_b = lz > cut
					split_pos = absf(lz - cut)
					edge_a = minf(lz, FS - lz)
				var edge := minf(edge_a, split_pos)
				var rr := r2 if split_b else r1
				var idx := mini(6, int(rr * 7.0))
				var fmod := 0.88 + 0.24 * (n_fine * 0.5 + 0.5)
				var fr: float = pr[idx] * fmod
				var fg: float = pg[idx] * fmod
				var fb: float = pb[idx] * fmod
				# 田埂 / 树篱压暗；少量浅色机耕道
				if edge < 9.0:
					fr *= 0.62
					fg *= 0.72
					fb *= 0.62
				elif edge < 14.0 and r3 > 0.82:
					fr = 0.56
					fg = 0.54
					fb = 0.48
				r += (fr - r) * farm
				g += (fg - g) * farm
				b += (fb - b) * farm

			# 岩脊：高处或陡坡露出岩石，脊线噪声塑造明暗层理
			var rock := maxf(smoothstep(700.0, 950.0, h + n_big * 80.0), smoothstep(0.12, 0.36, slope)) * 0.95
			if rock > 0.001:
				var rc := 0.72 + 0.36 * (1.0 - absf(n_reg)) + 0.06 * sin(h * 0.09 + n_fine * 3.0)
				r += (0.45 * rc - r) * rock
				g += (0.43 * rc - g) * rock
				b += (0.41 * rc - b) * rock

			# 雪线：远山最高约 1700 m，约 1080 m 以上逐渐积雪
			var snow_line := 1080.0 + n_big * 70.0 + n_reg * 30.0
			var snow := smoothstep(snow_line - 20.0, snow_line + 38.0, h) * (1.0 - smoothstep(0.34, 0.68, slope))
			if snow > 0.001:
				var sc := 0.90 + 0.10 * (n_fine * 0.5 + 0.5)
				r += (0.94 * sc - r) * snow
				g += (0.95 * sc - g) * snow
				b += (0.98 * sc - b) * snow

			# 米级颗粒，避免大色块过于平滑
			var grain := 0.93 + 0.14 * _hash2(px, py)
			img.set_pixel(px, py, Color(r * grain, g * grain, b * grain, 1.0))
	img.resize(1024, 1024, Image.INTERPOLATE_BILINEAR)
	return ImageTexture.create_from_image(img)

## 把真实草地照度中性化（去绿）作为 UV2 细节层：MUL 模式只加纹理不染色
func _neutral_detail_texture() -> ImageTexture:
	var src := grass_albedo.get_image()
	const RES := 512
	var img := Image.create(RES, RES, false, Image.FORMAT_RGB8)
	for py in RES:
		var sy := int(float(py) / float(RES) * float(src.get_height() - 1))
		for px in RES:
			var sx := int(float(px) / float(RES) * float(src.get_width() - 1))
			var c := src.get_pixel(sx, sy)
			var lum := c.r * 0.30 + c.g * 0.59 + c.b * 0.11
			var v := clampf(0.88 + (lum - 0.32) * 1.0, 0.78, 1.0)
			img.set_pixel(px, py, Color(v, v, v, 1.0))
	return ImageTexture.create_from_image(img)

# ================= 机场（香港赤鱲角 VHHH 07R/25L 标准跑道 + 滑行道 + 航站楼） =================
func _build_airport() -> void:
	# 去掉旧版浮在空中的巨型粗糙灰石子停机坪方块，让 4K 真实赤鱲角机场卫星影像自然衔接；
	# 跑道与滑行道使用专用航空细沥青着色器（含自然橡胶擦痕、中线磨损与道肩层次）。
	var concrete := _mat(Color(0.76, 0.77, 0.78), 0.85)
	var rwy_mat: Material
	var rwy_shader := load("res://shaders/runway.gdshader") as Shader
	if rwy_shader != null:
		var rsm := ShaderMaterial.new()
		rsm.shader = rwy_shader
		rsm.set_shader_parameter("asphalt_albedo", runway_albedo)
		rsm.set_shader_parameter("asphalt_normal", runway_normal)
		rsm.set_shader_parameter("runway_length", 2600.0)
		rsm.set_shader_parameter("runway_width", 56.0)
		rwy_mat = rsm
	else:
		rwy_mat = _paved_material(56.0 / 32.0, 2600.0 / 32.0, Color(0.65, 0.67, 0.70))
	# 跑道两侧边缘羽化的真实 PBR 机场草带：收窄至真实跑道肩带宽度，绝不遮挡两侧真实滑行道！
	var verge_shader := load("res://shaders/verge.gdshader") as Shader
	for vspec in [[Vector2(54.0, 2740.0), Vector3(-55.0, AIRPORT_Y + 0.05, 0.0)], [Vector2(50.0, 2740.0), Vector3(53.0, AIRPORT_Y + 0.05, 0.0)]]:
		var vsz: Vector2 = vspec[0]
		var vpos: Vector3 = vspec[1]
		var vm := PlaneMesh.new()
		vm.size = vsz
		var vinst := MeshInstance3D.new()
		vinst.mesh = vm
		vinst.position = vpos
		vinst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if verge_shader != null:
			var vmat := ShaderMaterial.new()
			vmat.shader = verge_shader
			vmat.set_shader_parameter("grass_albedo", grass_albedo)
			vmat.set_shader_parameter("grass_normal", grass_normal)
			vmat.set_shader_parameter("box_size", vsz)
			vinst.material_override = vmat
		add_child(vinst)
	# 国际宽体 4F 级跑道：56 m 宽（含两侧道肩）× 2600 m 长（覆盖 z = -1300..+1300）
	_box(Vector3(56, 0.22, 2600), Vector3(0, AIRPORT_Y + 0.13, 0), rwy_mat)
	# 平坦碰撞垫：跑道顶面与物理起落架严格一致（y = 12.15）
	_static_box(Vector3(64, 1.0, 2700), Vector3(0, 11.65, 0))
	_static_box(Vector3(2400, 1.0, 2800), Vector3(40, 10.85, 0))

	var y := AIRPORT_Y + 0.265
	var white := _mat(Color(0.92, 0.93, 0.91), 0.82)
	var yellow := _mat(Color(0.88, 0.72, 0.16), 0.82)

	# 跑道 ICAO 标准标线：中线虚线、入口斑马线、接地带、连续边线、07R / 25L 跑道号
	var wt: Array[Transform3D] = []
	for z in range(-1180, 1181, 60):
		wt.append(Transform3D(Basis.from_scale(Vector3(1.5, 0.04, 28)), Vector3(0, y, z)))
	for end in [-1252, 1252]:
		for i in range(-5, 6):
			if i == 0:
				continue
			wt.append(Transform3D(Basis.from_scale(Vector3(2.2, 0.04, 34)), Vector3(i * 4.2, y, end)))
	for end in [-1, 1]:
		# 瞄准点大方块（距入口 300 m）
		for side in [-1, 1]:
			wt.append(Transform3D(Basis.from_scale(Vector3(6.5, 0.04, 42)), Vector3(side * 10.5, y, end * 940)))
		# 接地带细标线
		for d in [1, 2, 3]:
			for side in [-1, 1]:
				wt.append(Transform3D(Basis.from_scale(Vector3(2.8, 0.04, 22)), Vector3(side * 9.0, y, end * (820 - d * 90))))
	for x in [-22.5, 22.5]:
		wt.append(Transform3D(Basis.from_scale(Vector3(0.9, 0.04, 2560)), Vector3(x, y, 0)))
	_add_number(wt, "07", 0.0, -1155.0, y, 4.8, false)
	_add_number(wt, "25", 0.0, 1155.0, y, 4.8, true)
	_multi_box(wt, white)

	# 平行滑行道 + 3 条快速脱离道（真实 PBR 航空细沥青贴图与法线，不投阴影省核显 shadow pass！）
	var taxi_long := _paved_material(34.0 / 26.0, 2300.0 / 26.0, Color(0.46, 0.48, 0.51))
	var taxi_cross := _paved_material(110.0 / 26.0, 28.0 / 26.0, Color(0.46, 0.48, 0.51))
	_box(Vector3(34, 0.16, 2300), Vector3(130, AIRPORT_Y + 0.11, 0), taxi_long).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for ez in [-860.0, 0.0, 860.0]:
		_box(Vector3(110, 0.14, 28), Vector3(68, AIRPORT_Y + 0.10, ez), taxi_cross).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 边缘羽化的真实混凝土停机坪（带 6m 分块伸缩缝、油渍磨损与法线细节，平滑融进清理后的赤鱲角卫星图！）
	var apron_shader := load("res://shaders/apron.gdshader") as Shader
	var ap_sz := Vector2(265.0, 1480.0)
	var ap_pm := PlaneMesh.new()
	ap_pm.size = ap_sz
	var ap_mi := MeshInstance3D.new()
	ap_mi.mesh = ap_pm
	ap_mi.position = Vector3(295.0, AIRPORT_Y + 0.15, -240.0)
	ap_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if apron_shader != null:
		var ap_sm := ShaderMaterial.new()
		ap_sm.shader = apron_shader
		ap_sm.set_shader_parameter("conc_albedo", runway_albedo)
		ap_sm.set_shader_parameter("conc_normal", runway_normal)
		ap_sm.set_shader_parameter("box_size", ap_sz)
		ap_mi.material_override = ap_sm
	else:
		ap_mi.material_override = _paved_material(10.0, 50.0, Color(0.72, 0.72, 0.70))
	add_child(ap_mi)
	var ya := AIRPORT_Y + 0.22
	var yt: Array[Transform3D] = []
	for z in range(-1100, 1101, 50):
		yt.append(Transform3D(Basis.from_scale(Vector3(0.9, 0.04, 28)), Vector3(130, ya, z)))
	for side in [-1, 1]:
		yt.append(Transform3D(Basis.from_scale(Vector3(0.55, 0.04, 2280)), Vector3(130 + side * 16.0, ya, 0)))
	for ez in [-860.0, 0.0, 860.0]:
		yt.append(Transform3D(Basis.from_scale(Vector3(105, 0.04, 0.8)), Vector3(68, ya, ez)))
	# 货运停机位滑行引导线 + 停止线（对齐真实东侧货运停机坪 x=315..410）
	for i in 7:
		var pz := -940.0 + float(i) * 145.0
		yt.append(Transform3D(Basis.from_scale(Vector3(46, 0.04, 0.65)), Vector3(310, ya, pz)))
		yt.append(Transform3D(Basis.from_scale(Vector3(0.65, 0.04, 24)), Vector3(340, ya, pz)))
	_multi_box(yt, yellow)

	# 进近灯光系统（ALSF-2，跑道两端外延）
	var approach: Array[Transform3D] = []
	for end in [-1, 1]:
		for d in 12:
			var z: float = float(end) * (1315.0 + float(d) * 30.0)
			approach.append(Transform3D(Basis.from_scale(Vector3(1.1, 0.45, 2.4)), Vector3(0.0, AIRPORT_Y + 0.45, z)))
			if d in [1, 3, 5, 7, 9]:
				var half_w: float = 5.0 + float(d) * 1.1
				for side in [-1, 1]:
					approach.append(Transform3D(Basis.from_scale(Vector3(half_w, 0.45, 0.9)), Vector3(side * half_w, AIRPORT_Y + 0.45, z)))
	_multi_box(approach, _emissive(Color(0.98, 0.97, 0.92), 2.8))

	# 现代赤鱲角东侧货运大楼 & 宽体机库（严格对齐真实卫星建筑线 x=520，带瓦楞银墙+玻璃采光带+拱顶钢构！）
	var metal := _mat(Color(0.70, 0.73, 0.76), 0.42, 0.38)
	var roof_tex := WorldGBA.make_terminal_roof_mat(self)
	var glass_term := WorldGBA.make_terminal_glass_mat(self, Color(0.86, 0.93, 0.98))
	var hangar_mat := WorldGBA.make_hangar_wall_mat(self)
	for i in 3:
		var hz := -840.0 + float(i) * 265.0
		_box(Vector3(115, 26, 175), Vector3(535, AIRPORT_Y + 13.0, hz), hangar_mat, true).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var hr := _box(Vector3(122, 2.4, 182), Vector3(535, AIRPORT_Y + 27.0, hz), roof_tex)
		hr.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# 顶部蓝色高窗带与警示红白边条
		_box(Vector3(1.2, 4.2, 166), Vector3(477.0, AIRPORT_Y + 22.0, hz), glass_term).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_box(Vector3(0.8, 14.0, 68), Vector3(477.2, AIRPORT_Y + 7.2, hz), _mat(Color(0.24, 0.27, 0.31), 0.58, 0.32)).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 地面设施：航空燃油储罐区（真实赤鱲角东侧白色储油罐群位置附近）
	var tank_mesh := CylinderMesh.new()
	tank_mesh.top_radius = 12.0
	tank_mesh.bottom_radius = 12.0
	tank_mesh.height = 12.5
	tank_mesh.radial_segments = 16
	var tanks: Array[Transform3D] = []
	for ti in 3:
		for tj in 3:
			tanks.append(Transform3D(Basis(), Vector3(1060.0 + float(ti) * 38.0, AIRPORT_Y + 6.25, -1060.0 + float(tj) * 38.0)))
	_build_multi(tanks, tank_mesh, _mat(Color(0.88, 0.90, 0.92), 0.45, 0.18), [], false)

	var mast: Array[Transform3D] = []
	var mast_lamps: Array[Transform3D] = []
	for i in 9:
		var pz := -980 + i * 215
		mast.append(Transform3D(Basis.from_scale(Vector3(0.75, 22.0, 0.75)), Vector3(445, AIRPORT_Y + 11.0, pz)))
		mast_lamps.append(Transform3D(Basis.from_scale(Vector3(3.8, 1.1, 1.4)), Vector3(444.2, AIRPORT_Y + 22.2, pz)))
	_multi_box(mast, _mat(Color(0.55, 0.58, 0.62), 0.55, 0.35))
	_multi_box(mast_lamps, _emissive(Color(1.0, 0.93, 0.80), 2.4))

	# 东侧航空客运/货运综合楼（对齐卫星实景建筑带 x=520, z=120，诺曼·福斯特风格肋状银顶+通透蓝玻幕墙）
	var glass_mat := _mat(Color(0.24, 0.46, 0.64), 0.12, 0.42)
	var roof_white := _mat(Color(0.88, 0.90, 0.92), 0.36, 0.24)
	_box(Vector3(145, 24, 290), Vector3(520, AIRPORT_Y + 12, 120), glass_term).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var term_arch := MeshInstance3D.new()
	var tam := CylinderMesh.new()
	tam.top_radius = 86.0
	tam.bottom_radius = 86.0
	tam.height = 308.0
	tam.radial_segments = 18
	term_arch.mesh = tam
	term_arch.rotation.x = PI * 0.5
	term_arch.scale = Vector3(1.0, 1.0, 0.10)
	term_arch.position = Vector3(516, AIRPORT_Y + 23.5, 120)
	term_arch.material_override = roof_tex
	term_arch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(term_arch)
	for rib in range(-6, 7):
		var tr := _box(Vector3(168, 1.4, 2.8), Vector3(516, AIRPORT_Y + 28.0, 120.0 + rib * 24.0), metal)
		tr.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 现代明亮空管塔台（浅灰白塔身 + 360° 蓝绿全景玻璃塔室 + 顶部雷达罩）
	var shaft := MeshInstance3D.new()
	var scm := CylinderMesh.new()
	scm.top_radius = 6.2
	scm.bottom_radius = 8.8
	scm.height = 62.0
	scm.radial_segments = 16
	shaft.mesh = scm
	shaft.position = Vector3(470, AIRPORT_Y + 31.0, 395)
	shaft.material_override = concrete
	add_child(shaft)
	var cab := MeshInstance3D.new()
	var ccm := CylinderMesh.new()
	ccm.top_radius = 13.5
	ccm.bottom_radius = 9.5
	ccm.height = 10.5
	ccm.radial_segments = 16
	cab.mesh = ccm
	cab.position = Vector3(470, AIRPORT_Y + 66.5, 395)
	cab.material_override = glass_mat
	add_child(cab)
	var cap := MeshInstance3D.new()
	var capm := CylinderMesh.new()
	capm.top_radius = 11.0
	capm.bottom_radius = 14.5
	capm.height = 2.6
	capm.radial_segments = 16
	cap.mesh = capm
	cap.position = Vector3(470, AIRPORT_Y + 73.0, 395)
	cap.material_override = roof_white
	add_child(cap)
	var radome := MeshInstance3D.new()
	var rsm2 := SphereMesh.new()
	rsm2.radius = 3.2
	rsm2.height = 6.4
	rsm2.radial_segments = 14
	radome.mesh = rsm2
	radome.position = Vector3(470, AIRPORT_Y + 77.2, 395)
	radome.material_override = roof_white
	add_child(radome)
	var tower_beacon := _emissive(Color(1.0, 0.2, 0.12), 2.8)
	bridge_beacons.append(tower_beacon)
	_box(Vector3(0.5, 8.0, 0.5), Vector3(476, AIRPORT_Y + 78.0, 395), tower_beacon)
	# 塔台顶部实时旋转机场监视雷达天线
	radar_bar = Node3D.new()
	radar_bar.position = Vector3(470, AIRPORT_Y + 81.2, 395)
	add_child(radar_bar)
	_pmesh(_unit_box(), Vector3.ZERO, metal, radar_bar, Vector3.ZERO, Vector3(6.2, 1.1, 0.65))
	_build_airport_details()

## 机场陆侧细节：跑道灯 / 滑行道灯 / 动态 PAPI / 动态风向袋 / 廊桥 / 机库拱顶 / 停场客机
func _build_airport_details() -> void:
	var yl := AIRPORT_Y + 0.38
	# ---- 跑道边灯（60 m 间距，暖白）+ ICAO Cat III 跑道中线嵌入式灯光（末端红白交替/纯红）----
	var edge_w: Array[Transform3D] = []
	var cl_w: Array[Transform3D] = []
	var cl_r: Array[Transform3D] = []
	for z in range(-1240, 1241, 60):
		for side in [-1.0, 1.0]:
			edge_w.append(Transform3D(Basis.from_scale(Vector3(0.52, 0.45, 0.52)), Vector3(side * 26.5, yl, float(z))))
	for z in range(-1230, 1231, 30):
		var tf_c := Transform3D(Basis.from_scale(Vector3(0.32, 0.14, 0.62)), Vector3(0.0, AIRPORT_Y + 0.29, float(z)))
		var dist_end := 1260.0 - absf(float(z))
		if dist_end < 300.0 or (dist_end < 900.0 and (int(abs(z) / 30) % 2 == 0)):
			cl_r.append(tf_c)
		else:
			cl_w.append(tf_c)
	_multi_box(edge_w, _emissive(Color(1.0, 0.93, 0.78), 3.2))
	_multi_box(cl_w, _emissive(Color(1.0, 0.96, 0.88), 2.2))
	_multi_box(cl_r, _emissive(Color(1.0, 0.18, 0.12), 2.5))

	# ---- 入口绿灯（跑道两端横排）----
	var thr_g: Array[Transform3D] = []
	for end in [-1.0, 1.0]:
		for i in 13:
			thr_g.append(Transform3D(Basis.from_scale(Vector3(0.65, 0.45, 0.65)), Vector3(-21.0 + i * 3.5, yl, end * 1288.0)))
	_multi_box(thr_g, _emissive(Color(0.20, 1.0, 0.42), 3.0))

	# ---- 末端红灯 ----
	var end_r: Array[Transform3D] = []
	for end in [-1.0, 1.0]:
		for i in 7:
			end_r.append(Transform3D(Basis.from_scale(Vector3(0.75, 0.45, 0.75)), Vector3(-18.0 + i * 6.0, yl, end * 1304.0)))
	_multi_box(end_r, _emissive(Color(1.0, 0.16, 0.10), 3.0))

	# ---- 滑行道边灯（蓝，两侧）+ 中线灯（绿）----
	var tw_b: Array[Transform3D] = []
	var tw_g: Array[Transform3D] = []
	for z in range(-1120, 1121, 50):
		for side in [-1.0, 1.0]:
			tw_b.append(Transform3D(Basis.from_scale(Vector3(0.42, 0.36, 0.42)), Vector3(130.0 + side * 18.0, AIRPORT_Y + 0.32, float(z))))
	for z in range(-1110, 1111, 35):
		tw_g.append(Transform3D(Basis.from_scale(Vector3(0.35, 0.24, 0.85)), Vector3(130.0, AIRPORT_Y + 0.28, float(z))))
	_multi_box(tw_b, _emissive(Color(0.18, 0.48, 1.0), 2.6))
	_multi_box(tw_g, _emissive(Color(0.25, 0.95, 0.45), 2.2))

	# ---- 动态实时 PAPI 目视进近坡度灯：随飞机真实下滑角在 2.5°~3.5° 间实时变红/白 ----
	for spec in [[-1.0, 940.0, papi_south_mats], [1.0, -940.0, papi_north_mats]]:
		var ex: float = spec[0]
		var pz: float = spec[1]
		var arr: Array = spec[2]
		for k in 4:
			var pmat := _emissive(Color(1.0, 0.14, 0.08) if k < 2 else Color(1.0, 0.97, 0.90), 3.4)
			arr.append(pmat)
			_box(Vector3(1.5, 0.85, 1.9), Vector3(ex * (52.0 + k * 9.0), AIRPORT_Y + 0.78, pz), pmat)

	# ---- 动态风向袋：8 m 立杆 + 随实时风向风速摆动的橙白锥形风袋 ----
	var sock_mat := _mat(Color(0.95, 0.42, 0.06), 0.75)
	var sock_w := _mat(Color(0.93, 0.93, 0.90), 0.8)
	_box(Vector3(0.16, 8.0, 0.16), Vector3(44.0, AIRPORT_Y + 4.0, 700.0), _mat(Color(0.75, 0.77, 0.80), 0.5, 0.4))
	windsock_pivot = Node3D.new()
	windsock_pivot.position = Vector3(44.0, AIRPORT_Y + 7.8, 700.0)
	add_child(windsock_pivot)
	for seg in 3:
		var cone := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.28 - seg * 0.05
		cm.bottom_radius = 0.42 - seg * 0.05
		cm.height = 1.15
		cm.radial_segments = 10
		cone.mesh = cm
		cone.rotation.z = PI * 0.5 - 0.18
		cone.position = Vector3(0.65 + seg * 1.12, -0.18 - seg * 0.22, 0.0)
		cone.material_override = sock_mat if seg % 2 == 0 else sock_w
		windsock_pivot.add_child(cone)
		windsock_cones.append(cone)

	# ---- 东侧综合楼廊桥（3 座）与停机位标线（对齐 x=448 航站楼西墙）----
	var bridge_mat := _mat(Color(0.76, 0.79, 0.82), 0.45, 0.28)
	var bridge_dark := _mat(Color(0.18, 0.24, 0.30), 0.42, 0.32)
	var gate_lines: Array[Transform3D] = []
	for gz in [42.0, 120.0, 198.0]:
		var rot := MeshInstance3D.new()
		var rcm := CylinderMesh.new()
		rcm.top_radius = 3.4
		rcm.bottom_radius = 3.4
		rcm.height = 5.4
		rcm.radial_segments = 14
		rot.mesh = rcm
		rot.position = Vector3(446.0, AIRPORT_Y + 7.2, gz)
		rot.material_override = bridge_mat
		add_child(rot)
		_box(Vector3(44.0, 3.8, 4.4), Vector3(421.0, AIRPORT_Y + 6.6, gz), bridge_mat)
		_box(Vector3(44.2, 0.85, 2.6), Vector3(421.0, AIRPORT_Y + 7.0, gz), bridge_dark)
		_box(Vector3(1.6, 5.8, 1.6), Vector3(406.0, AIRPORT_Y + 2.9, gz), bridge_dark)
		_box(Vector3(4.0, 3.2, 5.0), Vector3(398.5, AIRPORT_Y + 6.2, gz), bridge_mat)
		gate_lines.append(Transform3D(Basis.from_scale(Vector3(0.40, 0.05, 34.0)), Vector3(368.0, AIRPORT_Y + 0.24, gz)))
		gate_lines.append(Transform3D(Basis.from_scale(Vector3(56.0, 0.05, 0.40)), Vector3(338.0, AIRPORT_Y + 0.24, gz)))
	_multi_box(gate_lines, _mat(Color(0.88, 0.72, 0.16), 0.85))
	# 注：全机场 56 架真实多航司 3D 停场宽体客机由 WorldGBA.build_airport_fleet() 4-DrawCall 合批构建（含以上 3 个近机位！）
	# ---- 跑道脱离口黄底黑字指示牌 (07R-25L) ----
	var sign_mat := _emissive(Color(0.95, 0.74, 0.10), 1.3)
	var sign_post := _mat(Color(0.25, 0.27, 0.29), 0.7)
	for ez in [-835.0, 25.0, 885.0]:
		_box(Vector3(4.2, 1.3, 0.35), Vector3(36.0, AIRPORT_Y + 1.0, ez), sign_mat)
		_box(Vector3(0.2, 0.6, 0.2), Vector3(34.8, AIRPORT_Y + 0.3, ez), sign_post)
		_box(Vector3(0.2, 0.6, 0.2), Vector3(37.2, AIRPORT_Y + 0.3, ez), sign_post)

	# ---- 进近灯桥墩支撑柱（配合 808 行 ALSF-2 灯光条，清除此前重复叠加与反向绿红灯 Bug）----
	var als_pier := _mat(Color(0.35, 0.36, 0.38), 0.9)
	var als_p: Array[Transform3D] = []
	for end_sign: float in [-1.0, 1.0]:
		for d in 12:
			var lz := end_sign * (1315.0 + float(d) * 30.0)
			als_p.append(Transform3D(Basis.from_scale(Vector3(0.38, 1.2, 0.38)), Vector3(0.0, AIRPORT_Y - 0.15, lz)))
	_build_multi(als_p, _unit_box(), als_pier, [], false)

func _pmesh(mesh: Mesh, pos: Vector3, mat: Material, parent: Node3D, rot := Vector3.ZERO, scl := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	mi.scale = scl
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _parked_wing(st: SurfaceTool, s: float, r: Vector3, le_r: float, te_r: float, tip_x: float, tip_y: float, le_t: float, te_t: float, th_r: float, th_t: float) -> void:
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

## 停场客机：简化版 777 机体（本场滑行/停靠用背景机，不影响飞行物理）
func _parked_airliner(pos: Vector3) -> void:
	var root := Node3D.new()
	root.position = pos
	# 建模坐标沿用飞机本体约定（机头 -Z），旋转后机头指向 +X（航站楼方向）
	root.rotation.y = -PI * 0.5
	add_child(root)
	var white := _mat(Color(0.90, 0.92, 0.94), 0.34, 0.05)
	var navy := _mat(Color(0.07, 0.23, 0.46), 0.34, 0.06)
	var grey := _mat(Color(0.72, 0.75, 0.78), 0.5, 0.2)
	var dark := _mat(Color(0.10, 0.12, 0.14), 0.6, 0.1)
	var metal := _mat(Color(0.62, 0.66, 0.70), 0.35, 0.45)
	for pm in [white, navy, grey]:
		pm.cull_mode = BaseMaterial3D.CULL_DISABLED
	# 机身（胶囊体：中段圆柱 + 前后收圆）
	var cap := CapsuleMesh.new()
	cap.radius = 3.05
	cap.height = 62.0
	cap.radial_segments = 20
	cap.rings = 6
	_pmesh(cap, Vector3(0, 0, 0.5), white, root, Vector3(PI * 0.5, 0, 0))
	# 腰线（深蓝细环）
	var band := CylinderMesh.new()
	band.top_radius = 3.085
	band.bottom_radius = 3.085
	band.height = 0.72
	band.radial_segments = 20
	_pmesh(band, Vector3(0, -0.45, 0.5), navy, root, Vector3(PI * 0.5, 0, 0))
	# 机翼（后掠，根弦长、尖弦短）
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for s in [-1.0, 1.0]:
		_parked_wing(st, s, Vector3(2.6, -1.1, 0.0), -7.5, 5.5, 30.5, 0.4, 8.0, 11.2, 0.5, 0.15)
	var wing_mi := MeshInstance3D.new()
	wing_mi.mesh = st.commit()
	wing_mi.material_override = white
	root.add_child(wing_mi)
	# 平尾
	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	for s in [-1.0, 1.0]:
		_parked_wing(st2, s, Vector3(0.9, 0.5, 26.0), 26.0, 32.5, 11.0, 1.4, 30.5, 33.4, 0.28, 0.11)
	var tail_mi := MeshInstance3D.new()
	tail_mi.mesh = st2.commit()
	tail_mi.material_override = white
	root.add_child(tail_mi)
	# 垂尾（深蓝，带白色标志条）
	var st3 := SurfaceTool.new()
	st3.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v := [Vector3(0, 2.2, 25.0), Vector3(0, 2.2, 35.0), Vector3(0, 13.2, 35.4), Vector3(0, 13.2, 31.2)]
	for sd in [-1.0, 1.0]:
		var n := Vector3(sd, 0, 0)
		var xo: float = sd * 0.3
		var vs := [v[0], v[1], v[2], v[0], v[2], v[3]] if sd > 0.0 else [v[0], v[2], v[1], v[0], v[3], v[2]]
		for p in vs:
			st3.set_normal(n)
			st3.add_vertex(Vector3(xo, p.y, p.z))
	var fin_mi := MeshInstance3D.new()
	fin_mi.mesh = st3.commit()
	fin_mi.material_override = navy
	root.add_child(fin_mi)
	var strip := BoxMesh.new()
	strip.size = Vector3(0.66, 1.1, 6.0)
	_pmesh(strip, Vector3(0, 7.2, 32.8), white, root, Vector3(0.35, 0, 0))
	# 两台发动机短舱
	for side in [-1.0, 1.0]:
		var nac := CylinderMesh.new()
		nac.top_radius = 1.42
		nac.bottom_radius = 1.62
		nac.height = 6.8
		nac.radial_segments = 18
		_pmesh(nac, Vector3(side * 10.2, -2.6, -3.6), white, root, Vector3(PI * 0.5, 0, 0))
		var lip := CylinderMesh.new()
		lip.top_radius = 1.66
		lip.bottom_radius = 1.66
		lip.height = 0.35
		lip.radial_segments = 18
		_pmesh(lip, Vector3(side * 10.2, -2.6, -7.05), metal, root, Vector3(PI * 0.5, 0, 0))
		var inlet := CylinderMesh.new()
		inlet.top_radius = 1.35
		inlet.bottom_radius = 1.35
		inlet.height = 0.1
		inlet.radial_segments = 18
		_pmesh(inlet, Vector3(side * 10.2, -2.6, -7.0), dark, root, Vector3(PI * 0.5, 0, 0))
		var exh := CylinderMesh.new()
		exh.top_radius = 0.9
		exh.bottom_radius = 1.2
		exh.height = 2.2
		exh.radial_segments = 16
		_pmesh(exh, Vector3(side * 10.2, -2.6, 0.0), grey, root, Vector3(PI * 0.5, 0, 0))
		# 挂架
		var pyl := BoxMesh.new()
		pyl.size = Vector3(0.5, 1.8, 5.0)
		_pmesh(pyl, Vector3(side * 10.2, -0.9, -2.2), white, root)
	# 起落架（前 1 + 主 2 组）
	for gear in [[0.0, -24.5, 0.9], [-4.3, 1.8, 0.9], [4.3, 1.8, 0.9]]:
		var gx: float = gear[0]
		var gz: float = gear[1]
		var strut := BoxMesh.new()
		strut.size = Vector3(0.32, 2.6, 0.32)
		_pmesh(strut, Vector3(gx, -3.6, gz), metal, root)
		var wheel := CylinderMesh.new()
		wheel.top_radius = 0.88
		wheel.bottom_radius = 0.88
		wheel.height = 1.5
		wheel.radial_segments = 14
		_pmesh(wheel, Vector3(gx, -4.9, gz), dark, root, Vector3(0, 0, PI * 0.5))
	# 舷窗带：深色小方块（合并为一个 MultiMesh 子节点）
	var win := BoxMesh.new()
	win.size = Vector3(0.08, 0.56, 0.42)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = win
	mm.instance_count = 80
	var wi := 0
	for side in [-1.0, 1.0]:
		for i in 40:
			mm.set_instance_transform(wi, Transform3D(Basis.IDENTITY, Vector3(side * 2.95, 0.85, -22.0 + i * 1.05)))
			wi += 1
	var wmi := MultiMeshInstance3D.new()
	wmi.multimesh = mm
	wmi.material_override = dark
	root.add_child(wmi)
	# 停泊飞机不参与阴影渲染（省滑跑段 shadow pass 提交；玩家机阴影保留）
	var pstack: Array = [root]
	while not pstack.is_empty():
		var pn: Node = pstack.pop_back()
		for pc in pn.get_children():
			pstack.append(pc)
		if pn is GeometryInstance3D:
			pn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

# 3x5 点阵数字，用于在地面绘制跑道号
func _add_number(out: Array[Transform3D], text: String, cx: float, cz: float, y: float, cell: float, flip: bool) -> void:
	var font := {
		"0": ["111", "101", "101", "101", "111"],
		"1": ["010", "110", "010", "010", "111"],
		"2": ["111", "001", "111", "100", "111"],
		"3": ["111", "001", "111", "001", "111"],
		"5": ["111", "100", "111", "001", "111"],
		"6": ["111", "100", "111", "101", "111"],
		"7": ["111", "001", "001", "010", "010"],
		"8": ["111", "101", "111", "101", "111"],
	}
	var total := text.length() * 4 * cell
	for k in text.length():
		var ch := text.substr(k, 1)
		if not font.has(ch):
			continue
		var pat: Array = font[ch]
		for r in 5:
			var row: String = pat[r]
			for c in 3:
				if row.substr(c, 1) == "1":
					var px := cx - total * 0.5 + (k * 4 + c + 0.5) * cell
					var pz := cz + (r - 2.0) * cell * (1.0 if not flip else -1.0)
					out.append(Transform3D(Basis.from_scale(Vector3(cell * 0.92, 0.06, cell * 0.92)), Vector3(px, y, pz)))

## 日间明亮现代航站楼幕墙贴图（反光蓝天玻璃 + 银白金属窗框，告别死黑立面）
func _window_texture(span: int, margin: int) -> ImageTexture:
	var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
	for py in 64:
		for px in 64:
			var lx := px % span
			var ly := py % span
			var floor_band := (py / span) % 2 == 0
			var is_window := lx >= margin and lx < span - margin and ly >= margin and ly < span - margin
			var lit := _hash2(px / span, py / span) > 0.55
			var col := Color(0.78, 0.81, 0.85) if not floor_band else Color(0.68, 0.72, 0.77)
			if is_window:
				col = Color(0.36, 0.52, 0.68) if not lit else Color(0.56, 0.72, 0.86)
			img.set_pixel(px, py, col)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

# ================= 植被（自然亚热带低地林木，彻底清除高山黑点噪斑） =================
func _build_vegetation() -> void:
	# 真实大湾区高山坡面由高清卫星图 + 2048² DEM 法线表现最自然；
	# 仅在机场外围低地山脚（14m < h < 120m）布置与卫星色调匹配的亚热带浓绿树丛，近景增立体感且省顶点！
	var centers: Array[Vector2] = []
	for i in 260:
		var p := Vector2(rng.randf_range(-10000.0, 12000.0), rng.randf_range(-26000.0, 6000.0))
		if p.x > -3700.0 and p.x < 1450.0 and absf(p.y) < 2800.0:
			continue
		var h := height_at(p.x, p.y)
		if h < 14.0 or h > 115.0:
			continue
		if has_real_dem and forest_mask_img != null:
			if _mask_at(forest_mask_img, p.x, p.y) < 0.5:
				continue
		elif not has_real_dem and _forest_density(p.x, p.y) < 0.50:
			continue
		centers.append(p)

	var trunks: Array[Transform3D] = []
	var trunk_cols: Array[Color] = []
	var broads: Array[Transform3D] = []
	var broads_cols: Array[Color] = []

	for c in centers:
		var count := int(rng.randf_range(18, 34))
		for j in count:
			var ang := rng.randf_range(0, TAU)
			var rad := 95.0 * sqrt(rng.randf())
			var x := c.x + cos(ang) * rad
			var z := c.y + sin(ang) * rad
			if x > -3600.0 and x < 1400.0 and absf(z) < 2700.0:
				continue
			var h := height_at(x, z)
			if h < 12.0 or h > 125.0:
				continue
			var s := rng.randf_range(0.75, 1.55)
			var basis := Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3(s, s, s))
			trunks.append(Transform3D(basis, Vector3(x, h - 0.5, z)))
			trunk_cols.append(Color(0.11 + rng.randf() * 0.03, 0.08 + rng.randf() * 0.02, 0.05))
			broads.append(Transform3D(basis, Vector3(x, h - 0.5 + 8.5 * s, z)))
			# 自然亚热带橄榄翠绿（匹配香港大屿山真实航拍树冠，不再发黑成脏点！）
			var g2 := 0.84 + rng.randf() * 0.30
			broads_cols.append(Color(0.085 * g2, 0.145 * g2, 0.060 * g2))

	var tint_mat := _mat(Color.WHITE, 0.96)
	tint_mat.vertex_color_use_as_albedo = true

	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.bottom_radius = 0.55
	trunk_mesh.top_radius = 0.38
	trunk_mesh.height = 7.5
	trunk_mesh.radial_segments = 4
	if trunks.size() > 0:
		_build_multi(trunks, trunk_mesh, tint_mat, trunk_cols, false, 1200.0, 1450.0)

	var broad_mesh := SphereMesh.new()
	broad_mesh.radius = 7.2
	broad_mesh.height = 8.6
	broad_mesh.radial_segments = 5
	broad_mesh.rings = 3
	if broads.size() > 0:
		_build_multi(broads, broad_mesh, tint_mat, broads_cols, false, 1200.0, 1550.0)

# ================= 城市 =================
## 立面贴图：中性墙色 + 暗玻璃窗 + 楼层带，实例颜色决定建筑实际色调。
## cols/rows 决定窗格密度，按建筑高度分层使用不同贴图，保证从空中看窗高一致。
func _facade_texture(cols: int, rows: int, vseed: int) -> Array:
	# 明亮现代香港高楼日间立面：浅象牙/银白外墙 + 反光天蓝/浅灰玻璃窗（不再发黑如焦炭）
	# 同时生成对齐的亮窗发光图（黄昏时随机亮窗），返回 [albedo, emission]
	const N := 240
	var img := Image.create(N, N, false, Image.FORMAT_RGB8)
	var emis := Image.create(N, N, false, Image.FORMAT_RGB8)
	var bw := N / cols
	var bh := N / rows
	for by in rows:
		for bx in cols:
			var base := 0.82 + 0.10 * _hash2(bx + vseed, by + vseed * 3)
			var band := by % 4 == 0
			var wall := base * (0.90 if band else 1.0)
			var wr := _hash2(bx + 17 + vseed, by + 29)
			var lit := _hash2(bx * 3 + 7 + vseed, by * 5 + 11) > 0.45
			var glass := Color(0.36, 0.48, 0.60)
			if wr > 0.78:
				glass = Color(0.56, 0.70, 0.82)
			elif wr > 0.45:
				glass = Color(0.44, 0.56, 0.68)
			elif wr < 0.12:
				glass = Color(0.64, 0.60, 0.52)
			for py in bh:
				for px in bw:
					var gx := bx * bw + px
					var gy := by * bh + py
					var mx := mini(px, bw - 1 - px)
					var my := mini(py, bh - 1 - py)
					var c: Color
					if mx >= bw / 5 and my >= bh / 5:
						if mx < bw / 4 or my < bh / 4:
							c = Color(0.58, 0.60, 0.63)
						else:
							c = glass
					else:
						c = Color(wall, wall, wall * 0.98)
					img.set_pixel(gx, gy, c)
					if mx >= bw / 4 and my >= bh / 4 and lit:
						emis.set_pixel(gx, gy, Color(1.0, 0.82, 0.55))
	img.generate_mipmaps()
	emis.generate_mipmaps()
	return [ImageTexture.create_from_image(img), ImageTexture.create_from_image(emis)]

var _facade_mats: Array = []

func _facade_material(tex: ImageTexture, emis: Texture2D = null) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.albedo_color = Color.WHITE
	m.roughness = 0.58
	m.metallic = 0.10
	m.vertex_color_use_as_albedo = true
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	if emis != null:
		m.emission_enabled = true
		m.emission_texture = emis
		m.emission_energy_multiplier = 0.0
	_facade_mats.append(m)
	return m

## 四棱锥屋顶（CylinderMesh 4 段：底面为菱形，实例变换转 45° 成方形）
func _pyramid_mesh() -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = 0.0
	m.bottom_radius = 0.7071
	m.height = 1.0
	m.radial_segments = 4
	m.rings = 1
	return m

func _cylinder_mesh(segments: int) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = 1.0
	m.bottom_radius = 1.0
	m.height = 1.0
	m.radial_segments = segments
	return m

## 树冠（低面数锥体）
func _tree_mesh() -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = 0.0
	m.bottom_radius = 1.0
	m.height = 1.0
	m.radial_segments = 5
	return m

func _build_city() -> void:
	# 真实粤港澳大湾区 72km 地景：优先加载真实 OpenStreetMap 20,000+ 栋香港+深圳建筑 + 标志性地标 + 深圳宝安机场 ZGSZ！
	if has_real_dem:
		if FileAccess.file_exists(WorldGBA.BUILDINGS_BIN):
			WorldGBA.build_all(self)
		else:
			_build_coastal_buildings()
			WorldGBA.build_vhhh_real_terminals(self)
			WorldGBA.build_hk_bridges(self)
			WorldGBA.build_hk_victoria_harbour(self)
			WorldGBA.build_kwai_chung_port(self)
			WorldGBA.build_sz_bridge_and_skyline(self)
			WorldGBA.build_szx_airport(self)
		return
	const CX := 2900.0
	const CZ := -2600.0
	const EXT := 1350.0
	# 城市位于海拔约 445 米的高原，地形起伏仅十余米，用一块抬高的城市底板承载街道
	var top := -1e9
	for iz in 7:
		for ix in 7:
			top = maxf(top, height_at(CX - EXT + ix * EXT / 3.0, CZ - EXT + iz * EXT / 3.0))
	top += 1.5

	# 城市底板：深色沥青。俯视高度下真实沥青贴图的颗粒会变成高频噪点，
	# 这里用均匀深色，由车道线/斑马线提供街道可读性。
	var road_mat := _mat(Color(0.145, 0.155, 0.165), 0.96)
	_box(Vector3(EXT * 2.0, 3.0, EXT * 2.0), Vector3(CX, top - 1.5, CZ), road_mat)

	# 三种窗格密度：低层 / 中层 / 高层，窗高在所有建筑上保持接近真实尺度
	var fp_low := _facade_texture(8, 8, 11)
	var mat_low := _facade_material(fp_low[0], fp_low[1])
	var fp_mid := _facade_texture(8, 16, 23)
	var mat_mid := _facade_material(fp_mid[0], fp_mid[1])
	var fp_high := _facade_texture(10, 30, 37)
	var mat_high := _facade_material(fp_high[0], fp_high[1])

	# 街区：180 米一格，38 米宽街道，街区抬高为人行道平台
	const STEP := 180.0
	const BLK := 142.0

	# 全部按材质分类合批，每帧零重建
	var t_low: Array[Transform3D] = []; var c_low: Array[Color] = []
	var t_mid: Array[Transform3D] = []; var c_mid: Array[Color] = []
	var t_high: Array[Transform3D] = []; var c_high: Array[Color] = []
	var t_podium: Array[Transform3D] = []; var c_podium: Array[Color] = []
	var t_step: Array[Transform3D] = []; var c_step: Array[Color] = []
	var t_roof: Array[Transform3D] = []; var c_roof: Array[Color] = []
	var t_pyr: Array[Transform3D] = []; var c_pyr: Array[Color] = []
	var t_equip: Array[Transform3D] = []; var c_equip: Array[Color] = []
	var t_tank: Array[Transform3D] = []; var c_tank: Array[Color] = []
	var t_side: Array[Transform3D] = []; var c_side: Array[Color] = []
	var t_park: Array[Transform3D] = []; var c_park: Array[Color] = []
	var t_tree: Array[Transform3D] = []; var c_tree: Array[Color] = []

	# 真实城市色板：冷灰 / 暖砂岩 / 砖红 / 玻璃蓝 / 米黄 / 板岩
	var palette := [
		Color(0.74, 0.76, 0.78), Color(0.84, 0.76, 0.65), Color(0.76, 0.55, 0.46),
		Color(0.56, 0.68, 0.80), Color(0.66, 0.68, 0.70), Color(0.82, 0.80, 0.73),
		Color(0.50, 0.60, 0.70),
	]
	var roof_palette := [
		Color(0.24, 0.25, 0.26), Color(0.30, 0.27, 0.25), Color(0.26, 0.29, 0.31),
	]

	for gi in range(-7, 7):
		for gj in range(-7, 7):
			var bx := CX + float(gi) * STEP
			var bz := CZ + float(gj) * STEP
			var dc := Vector2(float(gi), float(gj)).length()
			var hblk := _hash2(gi + 31, gj + 47)
			# 中央 3x3 街区留给地标广场与摩天楼
			if absf(float(gi)) <= 1 and absf(float(gj)) <= 1:
				continue
			# 公园街区：留出绿化空地，打破均匀网格
			if hblk < 0.10 and dc > 2.4:
				t_park.append(Transform3D(Basis.from_scale(Vector3(BLK, 0.5, BLK)), Vector3(bx, top + 0.25, bz)))
				c_park.append(Color(0.20, 0.32, 0.17))
				for k in 8:
					var a: float = float(_hash2(gi * 31 + k, gj * 17)) * TAU
					var r: float = sqrt(_hash2(gi * 13, gj * 29 + k)) * (BLK * 0.42)
					var s: float = 3.0 + _hash2(gi + k, gj + k) * 3.0
					var tx: float = bx + cos(a) * r
					var tz: float = bz + sin(a) * r
					t_tree.append(Transform3D(Basis.from_scale(Vector3(s, s * 1.8, s)), Vector3(tx, top + 0.5 + s * 0.9, tz)))
					c_tree.append(Color(0.11 + 0.05 * _hash2(gi + k, gj), 0.28 + 0.08 * _hash2(gi, gj + k), 0.12))
				continue

			# 人行道平台：深灰混凝土（此前 0.52 在强光+ACES 下接近纯白）
			var shade := 0.82 + 0.18 * _hash2(gi + 3, gj + 9)
			t_side.append(Transform3D(Basis.from_scale(Vector3(BLK, 1.4, BLK)), Vector3(bx, top + 0.7, bz)))
			c_side.append(Color(0.26 * shade, 0.26 * shade, 0.255 * shade))

			var nb := 2 + int(round(_hash2(gi + 13, gj + 29) * 2.0))
			for k in nb:
				# 沿 2x2 子格沿街布置，保证退让红线、不压到马路
				var qx := k % 2
				var qz := int(k / 2)
				var ox := (float(qx) - 0.5) * (BLK * 0.46) + (_hash2(gi * 7 + k, gj * 11) - 0.5) * 8.0
				var oz := (float(qz) - 0.5) * (BLK * 0.46) + (_hash2(gi * 13, gj * 17 + k) - 0.5) * 8.0
				var maxw := BLK * 0.46 - 10.0
				var sx := minf(maxw, 30.0 + _hash2(gi + k, gj) * 40.0)
				var sz := minf(maxw, 30.0 + _hash2(gi, gj + k) * 40.0)
				var core := clampf(1.0 - dc / 7.5, 0.0, 1.0)
				var sy := 16.0 + pow(_hash2(gi * 3 + k, gj * 5 + k), 1.7) * (40.0 + core * core * 210.0)
				var cy := top + 1.4 + sy * 0.5
				var tint: Color = palette[int(_hash2(gi * 5 + k * 3, gj * 7 + k * 11) * float(palette.size()))]
				var rpi := int(_hash2(gi + k, gj + k) * 3.0)
				var tf := Transform3D(Basis.from_scale(Vector3(sx, sy, sz)), Vector3(bx + ox, cy, bz + oz))

				if sy < 45.0:
					t_low.append(tf); c_low.append(tint)
					if _hash2(gi + k * 17, gj + k * 23) < 0.55:
						# 低层坡屋顶（坡顶不放大件设备）
						var rh := 5.0 + _hash2(gi + k, gj + k) * 7.0
						t_pyr.append(Transform3D(Basis(Vector3.UP, PI * 0.25).scaled(Vector3(sx * 0.72, rh, sz * 0.72)), Vector3(bx + ox, top + 1.4 + sy + rh * 0.5, bz + oz)))
						c_pyr.append(roof_palette[rpi])
					else:
						t_roof.append(Transform3D(Basis.from_scale(Vector3(sx + 0.8, 1.6, sz + 0.8)), Vector3(bx + ox, top + 1.4 + sy + 0.8, bz + oz)))
						c_roof.append(roof_palette[rpi])
				elif sy < 110.0:
					t_mid.append(tf); c_mid.append(tint)
					t_roof.append(Transform3D(Basis.from_scale(Vector3(sx + 0.8, 1.8, sz + 0.8)), Vector3(bx + ox, top + 1.4 + sy + 0.9, bz + oz)))
					c_roof.append(roof_palette[rpi])
					# 中层屋顶设备
					if _hash2(gi * 11 + k, gj * 13 + k) < 0.55:
						var es := 3.0 + _hash2(gi + k, gj + k) * 4.0
						t_equip.append(Transform3D(Basis.from_scale(Vector3(es * 1.6, es, es)), Vector3(bx + ox + sx * 0.2, top + 1.8 + sy + es * 0.5, bz + oz + sz * 0.2)))
						c_equip.append(Color(0.42, 0.44, 0.45))
				else:
					# 高层：裙楼 + 主体 + 退台 + 屋顶设备 / 水箱
					t_high.append(tf); c_high.append(tint)
					var ph := 14.0 + _hash2(gi + k, gj + k) * 12.0
					t_podium.append(Transform3D(Basis.from_scale(Vector3(sx * 1.35, ph, sz * 1.35)), Vector3(bx + ox, top + 1.4 + ph * 0.5, bz + oz)))
					c_podium.append(Color(0.42, 0.42, 0.41))
					t_roof.append(Transform3D(Basis.from_scale(Vector3(sx + 0.8, 1.6, sz + 0.8)), Vector3(bx + ox, top + 1.4 + sy + 0.8, bz + oz)))
					c_roof.append(roof_palette[rpi])
					var sh := sy * 0.22
					t_step.append(Transform3D(Basis.from_scale(Vector3(sx * 0.66, sh, sz * 0.66)), Vector3(bx + ox, top + 1.4 + sy + sh * 0.5, bz + oz)))
					c_step.append(tint * 0.92)
					t_roof.append(Transform3D(Basis.from_scale(Vector3(sx * 0.68, 1.6, sz * 0.68)), Vector3(bx + ox, top + 1.4 + sy + sh + 0.8, bz + oz)))
					c_roof.append(roof_palette[rpi])
					if _hash2(gi * 19 + k, gj * 7 + k) < 0.70:
						var es2 := 3.0 + _hash2(gi + k, gj + k) * 4.0
						t_equip.append(Transform3D(Basis.from_scale(Vector3(es2 * 1.6, es2, es2)), Vector3(bx + ox + sx * 0.2, top + 2.2 + sy + sh + es2 * 0.5, bz + oz + sz * 0.2)))
						c_equip.append(Color(0.42, 0.44, 0.45))
					if _hash2(gi + 71, gj + 73) < 0.45:
						var th := 12.0 + _hash2(gi + k, gj + k) * 16.0
						t_tank.append(Transform3D(Basis.from_scale(Vector3(2.4, th, 2.4)), Vector3(bx + ox + sx * 0.25, top + 2.2 + sy + sh + th * 0.5, bz + oz + sz * 0.25)))
						c_tank.append(Color(0.50, 0.52, 0.54))

	# 合批提交（建筑主体投影保留；设备/平台/标线不投影以控制 shadow pass 开销）
	var tint_mat := _mat(Color.WHITE, 0.9)
	tint_mat.vertex_color_use_as_albedo = true
	_build_multi(t_side, _unit_box(), tint_mat, c_side, false, 1000.0, 5500.0)
	_build_multi(t_park, _unit_box(), tint_mat, c_park, false, 1000.0, 5500.0)
	_build_multi(t_tree, _tree_mesh(), tint_mat, c_tree, false, 1000.0, 2500.0)
	_build_multi(t_low, _unit_box(), mat_low, c_low, true, 1000.0, 5500.0)
	_build_multi(t_mid, _unit_box(), mat_mid, c_mid, true, 1000.0, 5500.0)
	_build_multi(t_high, _unit_box(), mat_high, c_high, true, 1000.0, 5500.0)
	_build_multi(t_podium, _unit_box(), tint_mat, c_podium, true, 1000.0, 5500.0)
	_build_multi(t_step, _unit_box(), mat_mid, c_step, false, 1000.0, 5500.0)
	_build_multi(t_roof, _unit_box(), tint_mat, c_roof, false, 1000.0, 5500.0)
	_build_multi(t_pyr, _pyramid_mesh(), tint_mat, c_pyr, false, 1000.0, 5500.0)
	_build_multi(t_equip, _unit_box(), tint_mat, c_equip, false, 1000.0, 5500.0)
	_build_multi(t_tank, _cylinder_mesh(8), tint_mat, c_tank, false, 1000.0, 5500.0)

	# 道路标线：主干道双黄线 + 次干道白色虚线 + 路口斑马线
	var t_yellow: Array[Transform3D] = []
	var t_dash: Array[Transform3D] = []
	var t_cross: Array[Transform3D] = []
	for gi in range(-7, 7):
		var gx := CX + float(gi) * STEP + STEP * 0.5
		if gi % 3 == 0:
			for s in [-0.9, 0.9]:
				t_yellow.append(Transform3D(Basis.from_scale(Vector3(0.5, 0.06, EXT * 2.0 - 40.0)), Vector3(gx + s, top + 0.06, CZ)))
		else:
			for j in 96:
				var pz := CZ - EXT + (float(j) + 0.5) * (EXT * 2.0 / 96.0)
				t_dash.append(Transform3D(Basis.from_scale(Vector3(0.6, 0.06, 7.0)), Vector3(gx, top + 0.06, pz)))
	for gj in range(-7, 7):
		var gz := CZ + float(gj) * STEP + STEP * 0.5
		if gj % 3 == 0:
			for s in [-0.9, 0.9]:
				t_yellow.append(Transform3D(Basis.from_scale(Vector3(EXT * 2.0 - 40.0, 0.06, 0.5)), Vector3(CX, top + 0.06, gz + s)))
		else:
			for j in 96:
				var px := CX - EXT + (float(j) + 0.5) * (EXT * 2.0 / 96.0)
				t_dash.append(Transform3D(Basis.from_scale(Vector3(7.0, 0.06, 0.6)), Vector3(px, top + 0.06, gz)))
	# 路口斑马线（隔一个路口画，密度适中）
	for gi in range(-7, 8):
		for gj in range(-7, 8):
			if gi % 2 != 0 or gj % 2 != 0:
				continue
			var ix := CX + float(gi) * STEP + STEP * 0.5
			var iz := CZ + float(gj) * STEP + STEP * 0.5
			for k in 4:
				var o := -6.0 + float(k) * 4.0
				t_cross.append(Transform3D(Basis.from_scale(Vector3(1.4, 0.06, 9.0)), Vector3(ix + o, top + 0.06, iz - 34.0)))
				t_cross.append(Transform3D(Basis.from_scale(Vector3(1.4, 0.06, 9.0)), Vector3(ix + o, top + 0.06, iz + 34.0)))
				t_cross.append(Transform3D(Basis.from_scale(Vector3(9.0, 0.06, 1.4)), Vector3(ix - 34.0, top + 0.06, iz + o)))
				t_cross.append(Transform3D(Basis.from_scale(Vector3(9.0, 0.06, 1.4)), Vector3(ix + 34.0, top + 0.06, iz + o)))
	_multi_box(t_yellow, _mat(Color(0.78, 0.63, 0.18), 0.9))
	_multi_box(t_dash, _mat(Color(0.80, 0.79, 0.72), 0.9))
	_multi_box(t_cross, _mat(Color(0.82, 0.82, 0.78), 0.9))

	_build_landmarks(top, CX, CZ)

## 地标建筑：中央玻璃塔 + 双子塔 + 穹顶市政厅，塑造城市天际线焦点
func _build_landmarks(top: float, cx: float, cz: float) -> void:
	# 玻璃幕墙用细密窗格贴图（不再用纯暗色块），实例不带顶点色故关闭顶点色染色
	var glass_pair := _facade_texture(12, 28, 53)
	var glass_tex: Texture2D = glass_pair[0]
	var glass := StandardMaterial3D.new()
	glass.albedo_texture = glass_tex
	glass.albedo_color = Color(0.62, 0.78, 0.94)
	glass.roughness = 0.22
	glass.metallic = 0.32
	glass.emission_enabled = true
	glass.emission_texture = glass_pair[1]
	glass.emission_energy_multiplier = 0.0
	_facade_mats.append(glass)
	var glass2 := glass.duplicate()
	_facade_mats.append(glass2)
	glass2.albedo_color = Color(0.44, 0.60, 0.78)
	var steel := _mat(Color(0.32, 0.35, 0.38), 0.40, 0.60)
	var stone := _mat(Color(0.50, 0.49, 0.45), 0.85)

	# 中央广场：石板铺底 + 十字步行轴 + 两侧倒影池 + 行道树
	var plaza := _mat(Color(0.34, 0.34, 0.32), 0.92)
	_box(Vector3(460, 1.2, 460), Vector3(cx, top + 0.6, cz), plaza)
	var walk := _mat(Color(0.45, 0.44, 0.41), 0.90)
	_box(Vector3(36, 0.3, 452), Vector3(cx, top + 1.35, cz), walk)
	_box(Vector3(452, 0.3, 36), Vector3(cx, top + 1.35, cz), walk)
	var water := _mat(Color(0.10, 0.24, 0.34), 0.12, 0.45)
	for s: int in [-1, 1]:
		_box(Vector3(52, 0.3, 116), Vector3(cx + s * 98, top + 1.32, cz + 110), water)
		_box(Vector3(116, 0.3, 52), Vector3(cx + s * 98, top + 1.32, cz - 110), water)
	# 广场行道树：合批不投影
	var pt: Array[Transform3D] = []
	var pc: Array[Color] = []
	for i in 24:
		var a: float = float(i) / 24.0 * TAU
		var r: float = 200.0
		var px: float = cx + cos(a) * r
		var pz: float = cz + sin(a) * r
		var s: float = 4.0 + _hash2(i, 7) * 2.0
		pt.append(Transform3D(Basis.from_scale(Vector3(s, s * 1.8, s)), Vector3(px, top + 1.2 + s * 0.9, pz)))
		pc.append(Color(0.13, 0.30, 0.13))
	var tmat := _mat(Color.WHITE, 0.9)
	tmat.vertex_color_use_as_albedo = true
	_build_multi(pt, _tree_mesh(), tmat, pc, false)

	# 主塔：四段逐层收分的玻璃幕墙塔
	var y: float = top + 1.2
	var segs := [[90.0, 96.0], [70.0, 78.0], [52.0, 60.0], [34.0, 34.0]]
	for i in segs.size():
		var w: float = segs[i][0]
		var h: float = segs[i][1]
		_box(Vector3(w, h, w), Vector3(cx, y + h * 0.5, cz), glass if i % 2 == 0 else glass2)
		y += h
	_box(Vector3(38, 4, 38), Vector3(cx, y + 2, cz), steel)
	_box(Vector3(1.6, 46, 1.6), Vector3(cx, y + 27, cz), steel)
	_box(Vector3(0.7, 22, 0.7), Vector3(cx, y + 60, cz), steel)

	# 双子塔：裙楼 + 玻璃塔身 + 四棱锥塔冠 + 天线
	for s: int in [-1, 1]:
		var tx: float = cx + float(s) * 170.0
		var tz: float = cz + 60.0
		var ty: float = top + 1.2
		_box(Vector3(58, 16, 58), Vector3(tx, ty + 8, tz), stone)
		_box(Vector3(46, 140, 46), Vector3(tx, ty + 86, tz), glass)
		_box(Vector3(48, 3, 48), Vector3(tx, ty + 157, tz), steel)
		var crown := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.0
		cm.bottom_radius = 32.0
		cm.height = 24.0
		cm.radial_segments = 4
		crown.mesh = cm
		crown.position = Vector3(tx, ty + 170, tz)
		crown.rotation.y = PI * 0.25
		crown.material_override = glass2
		add_child(crown)
		_box(Vector3(1.2, 26, 1.2), Vector3(tx, ty + 195, tz), steel)

	# 穹顶市政厅
	var hx: float = cx - 250.0
	var hz: float = cz - 230.0
	_box(Vector3(120, 34, 96), Vector3(hx, top + 18, hz), stone)
	var dome := MeshInstance3D.new()
	var dm := SphereMesh.new()
	dm.radius = 44.0
	dm.height = 30.0
	dm.radial_segments = 16
	dm.rings = 8
	dome.mesh = dm
	dome.position = Vector3(hx, top + 49, hz)
	dome.material_override = _mat(Color(0.38, 0.46, 0.54), 0.35, 0.35)
	add_child(dome)
	_box(Vector3(2, 16, 2), Vector3(hx, top + 77, hz), steel)

func _unit_box() -> BoxMesh:
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE
	return bm

# ================= 云（保留工具函数，HDRI 天空已足够真实故未调用） =================
func _cloud_texture() -> ImageTexture:
	const N := 128
	var n1 := FastNoiseLite.new()
	n1.seed = 4242
	n1.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n1.fractal_octaves = 4
	var n2 := FastNoiseLite.new()
	n2.seed = 8686
	n2.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n2.fractal_octaves = 2
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	# 多团叠加积云：主团 + 侧团错落，噪声侵蚀出蓬松边缘（原单团径向渐变太规则）
	var blobs := [
		[0.0, 0.05, 0.62], [-0.34, 0.12, 0.42], [0.36, 0.10, 0.46],
		[0.12, -0.20, 0.40], [-0.18, -0.14, 0.34], [0.05, 0.28, 0.36],
	]
	for py in N:
		for px in N:
			var u := (float(px) / float(N) - 0.5) * 2.0
			var v := (float(py) / float(N) - 0.5) * 2.0
			var edge := 0.0
			for b in blobs:
				var bd: float = sqrt((u - float(b[0])) * (u - float(b[0])) + (v - float(b[1])) * (v - float(b[1]))) / float(b[2])
				edge = maxf(edge, 1.0 - smoothstep(0.35, 1.0, bd))
			var nb := n1.get_noise_2d(px * 0.028, py * 0.028) * 0.5 + 0.5
			var nf := n2.get_noise_2d(px * 0.075, py * 0.075) * 0.5 + 0.5
			var a := edge * (0.55 + 0.65 * nb) + (nf - 0.5) * 0.22 * edge
			a = clampf(a, 0.0, 1.0)
			var shade := 0.88 + 0.12 * nb
			img.set_pixel(px, py, Color(shade, shade, minf(1.0, shade * 1.03), a))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _cloud_material(tex: Texture2D, opacity: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.albedo_color = Color(1.0, 1.0, 1.0, opacity)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.roughness = 1.0
	mat.metallic = 0.0
	mat.emission_enabled = true
	mat.emission = Color(0.78, 0.84, 0.95)
	mat.emission_energy_multiplier = 0.10
	return mat

func _build_coastal_buildings() -> void:
	# 严格依据 4K 卫星图提取的真实建城区掩膜 (urban_mask.png) 放置香港高密度住宅/商办群
	# （东涌新城、屯门、青衣等真实市区），绝不在海面、绿林或山坡上乱插黑色方块！
	var fp_mid := _facade_texture(8, 16, 23)
	var mat_mid := _facade_material(fp_mid[0], fp_mid[1])
	var fp_high := _facade_texture(10, 28, 37)
	var mat_high := _facade_material(fp_high[0], fp_high[1])
	mat_mid.roughness = 0.42
	mat_high.roughness = 0.30
	mat_high.metallic = 0.18
	# 屋顶盖板/设备/水箱材质（实例色调制）
	var clutter_mat := _mat(Color.WHITE, 0.92)
	clutter_mat.vertex_color_use_as_albedo = true
	var t_roof: Array[Transform3D] = []; var c_roof: Array[Color] = []
	var t_equip: Array[Transform3D] = []; var c_equip: Array[Color] = []
	var t_tank: Array[Transform3D] = []; var c_tank: Array[Color] = []
	var roof_palette := [
		Color(0.30, 0.30, 0.31), Color(0.36, 0.33, 0.30), Color(0.28, 0.30, 0.33), Color(0.40, 0.38, 0.34),
	]
	var t_mid: Array[Transform3D] = []
	var c_mid: Array[Color] = []
	var t_high: Array[Transform3D] = []
	var c_high: Array[Color] = []
	# 香港高楼色板（线性空间高亮暖白/象牙/浅灰/淡蓝玻璃，防止 MultiMesh 线性染色发暗）
	var palette := [
		Color(0.95, 0.93, 0.89), Color(0.98, 0.91, 0.82),
		Color(0.84, 0.90, 0.98), Color(0.90, 0.92, 0.94),
		Color(0.94, 0.88, 0.80), Color(0.86, 0.92, 0.94),
	]
	for gi in range(-62, 63):
		for gj in range(-62, 63):
			var bx := float(gi) * 165.0
			var bz := float(gj) * 165.0
			# 避开赤鱲角机场岛
			if bx > -1500.0 and bx < 1600.0 and absf(bz) < 2500.0:
				continue
			if urban_mask_img != null and _mask_at(urban_mask_img, bx, bz) < 0.5:
				continue
			var h := height_at(bx, bz)
			if h < 3.0 or h > 75.0:
				continue
			var nb := 2 + int(_hash2(gi * 7, gj * 11) * 2.0)
			for k in nb:
				var ox := (_hash2(gi * 13 + k, gj * 5) - 0.5) * 95.0
				var oz := (_hash2(gi * 5, gj * 17 + k) - 0.5) * 95.0
				var px := bx + ox
				var pz := bz + oz
				if urban_mask_img != null and _mask_at(urban_mask_img, px, pz) < 0.5:
					continue
				var ph := height_at(px, pz)
				if ph < 2.5 or ph > 78.0:
					continue
				var sx := 22.0 + _hash2(gi + k, gj + 3) * 24.0
				var sz := 22.0 + _hash2(gi + 7, gj + k) * 24.0
				var sy := 32.0 + pow(_hash2(gi * 3 + k, gj * 9 + k), 1.3) * 128.0
				var tint: Color = palette[int(_hash2(gi * 5 + k, gj * 11 + k) * float(palette.size()))]
				var tf := Transform3D(Basis.from_scale(Vector3(sx, sy, sz)), Vector3(px, ph + sy * 0.5 - 3.0, pz))
				if sy < 78.0:
					t_mid.append(tf); c_mid.append(tint)
				else:
					t_high.append(tf); c_high.append(tint)
				# 屋顶盖板 + 设备箱 + 水箱（压住立面顶面，俯视不再看到窗格纹理）
				var rpi2 := int(_hash2(gi + k * 7, gj + k * 13) * float(roof_palette.size()))
				var top_y := ph - 3.0 + sy
				t_roof.append(Transform3D(Basis.from_scale(Vector3(sx + 1.4, 1.5, sz + 1.4)), Vector3(px, top_y + 0.75, pz)))
				c_roof.append(roof_palette[rpi2])
				if _hash2(gi * 3 + k, gj * 7 + k) < 0.55:
					var ex := (_hash2(gi + k, gj) - 0.5) * sx * 0.4
					var ez := (_hash2(gi, gj + k) - 0.5) * sz * 0.4
					t_equip.append(Transform3D(Basis.from_scale(Vector3(sx * 0.32, 2.4, sz * 0.28)), Vector3(px + ex, top_y + 2.7, pz + ez)))
					c_equip.append(roof_palette[(rpi2 + 1) % roof_palette.size()])
				if _hash2(gi * 11 + k, gj * 3 + k) < 0.16:
					t_tank.append(Transform3D(Basis.from_scale(Vector3(4.4, 3.2, 4.4)), Vector3(px - sx * 0.28, top_y + 3.1, pz - sz * 0.28)))
					c_tank.append(roof_palette[(rpi2 + 2) % roof_palette.size()])
	if t_mid.size() > 0:
		_build_multi(t_mid, _unit_box(), mat_mid, c_mid, false, 1000.0, 5500.0)
	if t_high.size() > 0:
		_build_multi(t_high, _unit_box(), mat_high, c_high, false, 1000.0, 5500.0)
	if t_roof.size() > 0:
		_build_multi(t_roof, _unit_box(), clutter_mat, c_roof, false, 1000.0, 5500.0)
	if t_equip.size() > 0:
		_build_multi(t_equip, _unit_box(), clutter_mat, c_equip, false, 1000.0, 5500.0)
	if t_tank.size() > 0:
		_build_multi(t_tank, _cylinder_mesh(10), clutter_mat, c_tank, false, 1000.0, 5500.0)

## 香港特色海空地标：港珠澳/青屿跨海斜拉大桥 + 珠江口航道集装箱货轮与白色尾迹（全合批，低开销）
func _build_hongkong_landmarks() -> void:
	if not has_real_dem:
		return
	# 1. 跨海斜拉大桥（沿赤鱲角东北海峡真实桥位走向：连接机场岛东北端与大屿山/东涌通道）
	var bridge_p0 := Vector3(520.0, 22.0, -1850.0)
	var bridge_p1 := Vector3(1780.0, 26.0, -3450.0)
	var bdir := (bridge_p1 - bridge_p0)
	var blen := bdir.length()
	var bmid := (bridge_p0 + bridge_p1) * 0.5
	var byaw := atan2(bdir.x, bdir.z)
	var bnode := Node3D.new()
	bnode.position = bmid
	bnode.rotation.y = byaw
	add_child(bnode)
	var deck_mat := _mat(Color(0.72, 0.73, 0.75), 0.78)
	var road_top := _mat(Color(0.24, 0.25, 0.27), 0.90)
	var tower_mat := _mat(Color(0.86, 0.88, 0.90), 0.55, 0.15)
	var cable_mat := _mat(Color(0.78, 0.82, 0.86), 0.45, 0.40)
	var beacon_r := _emissive(Color(1.0, 0.16, 0.10), 3.2)
	bridge_beacons.append(beacon_r)
	# 桥面箱梁 + 沥青行车道
	_pmesh(BoxMesh.new(), Vector3(0, 0, 0), deck_mat, bnode, Vector3.ZERO, Vector3(26.0, 3.2, blen))
	_pmesh(BoxMesh.new(), Vector3(0, 1.75, 0), road_top, bnode, Vector3.ZERO, Vector3(22.0, 0.4, blen))
	# 桥墩列
	var piers: Array[Transform3D] = []
	for k in range(-9, 10):
		if abs(k) == 3:
			continue
		var pz := float(k) * (blen / 19.0)
		piers.append(Transform3D(Basis.from_scale(Vector3(16.0, 30.0, 4.5)), Vector3(0.0, -15.0, pz)))
	var pier_mm := MultiMesh.new()
	pier_mm.transform_format = MultiMesh.TRANSFORM_3D
	pier_mm.mesh = _unit_box()
	pier_mm.instance_count = piers.size()
	for i in piers.size():
		pier_mm.set_instance_transform(i, piers[i])
	var pier_inst := MultiMeshInstance3D.new()
	pier_inst.multimesh = pier_mm
	pier_inst.material_override = deck_mat
	pier_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bnode.add_child(pier_inst)
	# 两座宏伟 H 型斜拉主塔（高 165 m）+ 扇形斜拉索 + 塔顶航空红灯
	var cables: Array[Transform3D] = []
	for ts: float in [-1.0, 1.0]:
		var tz: float = ts * (blen * 0.165)
		for lx: float in [-13.5, 13.5]:
			_pmesh(_unit_box(), Vector3(lx, 62.0, tz), tower_mat, bnode, Vector3.ZERO, Vector3(4.8, 165.0, 6.2))
			_pmesh(SphereMesh.new(), Vector3(lx, 146.5, tz), beacon_r, bnode, Vector3.ZERO, Vector3(1.6, 1.6, 1.6))
		# 塔柱横梁（中/上两道）
		_pmesh(_unit_box(), Vector3(0, 74.0, tz), tower_mat, bnode, Vector3.ZERO, Vector3(28.0, 5.5, 5.0))
		_pmesh(_unit_box(), Vector3(0, 132.0, tz), tower_mat, bnode, Vector3.ZERO, Vector3(28.0, 6.5, 5.5))
		# 每塔两侧扇形斜拉钢索
		for side_z: float in [-1.0, 1.0]:
			for ci in range(1, 9):
				var p_top := Vector3(12.5, 86.0 + float(ci) * 5.8, tz)
				var p_bot := Vector3(12.5, 2.5, tz + side_z * float(ci) * 32.0)
				for sx: float in [-1.0, 1.0]:
					var a := Vector3(p_top.x * sx, p_top.y, p_top.z)
					var b := Vector3(p_bot.x * sx, p_bot.y, p_bot.z)
					var dv := b - a
					var clen := dv.length()
					var up_d := dv / clen
					var right_d := up_d.cross(Vector3.RIGHT).normalized()
					if right_d.length_squared() < 0.01:
						right_d = Vector3.FORWARD
					var fwd_d := right_d.cross(up_d).normalized()
					var cb := Basis(right_d * 0.45, up_d * clen, fwd_d * 0.45)
					cables.append(Transform3D(cb, (a + b) * 0.5))
	var cab_mm := MultiMesh.new()
	cab_mm.transform_format = MultiMesh.TRANSFORM_3D
	cab_mm.mesh = _unit_box()
	cab_mm.instance_count = cables.size()
	for i in cables.size():
		cab_mm.set_instance_transform(i, cables[i])
	var cab_inst := MultiMeshInstance3D.new()
	cab_inst.multimesh = cab_mm
	cab_inst.material_override = cable_mat
	cab_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bnode.add_child(cab_inst)

	# 2. 珠江口 / 维多利亚港西口 / 深圳湾航道集装箱巨轮与白色航迹（仅纯深海区生成）
	var ship_specs := [
		[Vector2(-3800.0, -3200.0), 0.35, 195.0],
		[Vector2(-4800.0,  1100.0), -0.20, 230.0],
		[Vector2(-2600.0, -5600.0), 0.65, 165.0],
		[Vector2(-5600.0, -1800.0), 2.90, 210.0],
		[Vector2(-3100.0,  3800.0), 0.15, 180.0],
		[Vector2(-1200.0, -6800.0), 1.15, 220.0],
		[Vector2( 6200.0, -21400.0), 1.25, 215.0],   # 维多利亚港西航道货轮
		[Vector2( 8150.0, -23400.0), 1.40, 125.0],   # 维多利亚港中环-尖沙咀渡轮/邮轮
		[Vector2(-14800.0, -6200.0), 0.15, 205.0],   # 深圳湾外海货轮
		[Vector2(-29500.0,  2800.0), -0.30, 225.0],  # 珠江口深圳机场西航道货轮
	]
	var hull_mat := _mat(Color(0.14, 0.17, 0.22), 0.65, 0.25)
	var hull_red := _mat(Color(0.56, 0.14, 0.11), 0.70, 0.15)
	var bridge_w := _mat(Color(0.92, 0.93, 0.94), 0.45, 0.10)
	var cont_mats := [
		_mat(Color(0.76, 0.24, 0.16), 0.65),
		_mat(Color(0.16, 0.42, 0.68), 0.65),
		_mat(Color(0.20, 0.56, 0.34), 0.65),
		_mat(Color(0.84, 0.58, 0.16), 0.65),
	]
	var wake_mat := StandardMaterial3D.new()
	wake_mat.albedo_color = Color(0.86, 0.93, 0.97, 0.44)
	wake_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wake_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	for si in ship_specs.size():
		var pos2: Vector2 = ship_specs[si][0]
		if height_at(pos2.x, pos2.y) > -0.5:
			continue
		var syaw: float = ship_specs[si][1]
		var slen: float = ship_specs[si][2]
		var swid := slen * 0.155
		var sroot := Node3D.new()
		sroot.position = Vector3(pos2.x, 0.0, pos2.y)
		sroot.rotation.y = syaw
		add_child(sroot)
		# 船体（吃水红底 + 深海蓝船舷）
		_pmesh(_unit_box(), Vector3(0, 1.8, 0), hull_red, sroot, Vector3.ZERO, Vector3(swid * 0.96, 3.6, slen * 0.96))
		_pmesh(_unit_box(), Vector3(0, 6.2, 0), hull_mat, sroot, Vector3.ZERO, Vector3(swid, 5.4, slen))
		# 白色舰桥上层建筑
		_pmesh(_unit_box(), Vector3(0, 15.5, slen * 0.28), bridge_w, sroot, Vector3.ZERO, Vector3(swid * 0.85, 14.0, slen * 0.12))
		# 彩色集装箱堆叠
		for ci in 3:
			var cz := -slen * 0.28 + float(ci) * (slen * 0.22)
			_pmesh(_unit_box(), Vector3(0, 12.2, cz), cont_mats[(si + ci) % cont_mats.size()], sroot, Vector3.ZERO, Vector3(swid * 0.86, 7.2, slen * 0.18))
		# 海面白色长尾迹
		var wq := PlaneMesh.new()
		wq.size = Vector2(swid * 0.95, slen * 2.6)
		var wi := _pmesh(wq, Vector3(0, 0.18, slen * 1.75), wake_mat, sroot)
		wi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# 注册动态航行货轮（沿自身船首 -Z 方向以真实 12-16 节航速缓慢巡航）
		var sdir := Vector3(-sin(syaw), 0.0, -cos(syaw))
		ships_moving.append({"node": sroot, "dir": sdir, "speed": 6.5 + float(si % 3) * 1.4, "origin": Vector3(pos2.x, 0.0, pos2.y)})

func _build_clouds() -> void:
	# 阳光顶面/蓝灰云底立体着色 3D 分层积云：~210 个柔边公告板云团（一次 MultiMesh 合批，零投影）
	cloud_root = Node3D.new()
	add_child(cloud_root)
	var tex := _cloud_texture()
	var mat: Material
	var cshader := load("res://shaders/cloud.gdshader") as Shader
	if cshader != null:
		var csm := ShaderMaterial.new()
		csm.shader = cshader
		csm.set_shader_parameter("cloud_tex", tex)
		cloud_smat = csm
		mat = csm
	else:
		mat = _cloud_material(tex, 0.68)
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	var trans: Array[Transform3D] = []
	var cols: Array[Color] = []
	for ci in 52:
		var ang := rng.randf_range(0.0, TAU)
		var dist := rng.randf_range(4500.0, 32000.0)
		var cx := TERRAIN_OFFSET.x * 0.65 + cos(ang) * dist
		var cz := TERRAIN_OFFSET.y * 0.65 + sin(ang) * dist
		# 保持云底在 1850~3350 m，绝不和 600m 摩天楼顶混在一起或遮挡低空机场
		var cy := rng.randf_range(1850.0, 3350.0)
		var puffs := rng.randi_range(4, 6)
		for p in puffs:
			var px := cx + rng.randf_range(-520.0, 520.0)
			var pz := cz + rng.randf_range(-520.0, 520.0)
			var py := cy + rng.randf_range(-65.0, 145.0)
			var sx := rng.randf_range(640.0, 1280.0)
			var sy := sx * rng.randf_range(0.30, 0.46)
			trans.append(Transform3D(Basis.from_scale(Vector3(sx, sy, 1.0)), Vector3(px, py, pz)))
			var top_lit := clampf((py - cy + 65.0) / 210.0, 0.0, 1.0)
			var c := Color(0.86, 0.89, 0.94).lerp(Color(1.0, 0.99, 0.97), top_lit)
			cols.append(c)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = quad
	mm.instance_count = trans.size()
	for i in trans.size():
		mm.set_instance_transform(i, trans[i])
		mm.set_instance_color(i, cols[i])
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cloud_root.add_child(inst)

## 实时更新 PAPI 目视进近坡度灯（标准 3° 下滑道：2.5° / 2.83° / 3.17° / 3.5°）
func update_papi(plane_pos: Vector3) -> void:
	var thresholds := [2.5, 2.83, 3.17, 3.5]
	var c_red := Color(1.0, 0.14, 0.08)
	var c_wht := Color(1.0, 0.97, 0.90)
	var h := maxf(0.0, plane_pos.y - AIRPORT_Y)
	for pair in [[940.0, papi_south_mats], [-940.0, papi_north_mats]]:
		var pz: float = pair[0]
		var mats: Array = pair[1]
		if mats.size() != 4:
			continue
		var dist := maxf(10.0, Vector2(plane_pos.x, plane_pos.z - pz).length())
		var gs_deg := rad_to_deg(atan2(h, dist))
		for k in 4:
			var is_white: bool = gs_deg > float(thresholds[k])
			var col := c_wht if is_white else c_red
			var m: StandardMaterial3D = mats[k]
			m.albedo_color = col
			m.emission = col

## 实时切换光照时段（0=午后晴空 / 1=黄金日落 / 2=暮色微光），全套大气/海面/积云/光照物理同步
func set_time_mode(mode: int) -> void:
	time_mode = posmod(mode, 3)
	if sun_light == null or env_res == null:
		return
	var sun_rot := Vector3(-46, 62, 0)
	var sun_col := Color(1.0, 0.95, 0.86)
	var sun_e := 1.18
	var fill_col := Color(0.76, 0.85, 1.0)
	var fill_e := 0.44
	var bounce_col := Color(0.86, 0.82, 0.74)
	var bounce_e := 0.34
	var amb_e := 1.05
	var sky_e := 1.0
	var haze_col := Color(0.54, 0.70, 0.88)
	var sun_haze := Color(0.95, 0.88, 0.76)
	var cloud_top := Color(1.0, 0.985, 0.955)
	var cloud_bot := Color(0.64, 0.73, 0.84)
	var water_sky := Color(0.42, 0.64, 0.88)
	var fog_col := Color(0.60, 0.74, 0.90)
	match time_mode:
		1:  # 黄金日落 Golden Hour Sunset
			sun_rot = Vector3(-12.5, 48.0, 0.0)
			sun_col = Color(1.0, 0.68, 0.36)
			sun_e = 1.48
			fill_col = Color(0.72, 0.72, 0.82)
			fill_e = 0.36
			bounce_col = Color(0.92, 0.64, 0.42)
			bounce_e = 0.30
			amb_e = 0.74
			sky_e = 0.76
			haze_col = Color(0.54, 0.56, 0.70)
			sun_haze = Color(1.0, 0.68, 0.38)
			cloud_top = Color(1.0, 0.78, 0.56)
			cloud_bot = Color(0.48, 0.48, 0.60)
			water_sky = Color(0.56, 0.54, 0.68)
			fog_col = Color(0.74, 0.60, 0.56)
		2:  # 暮色微光 Blue-Hour Dusk（深邃蓝调维港海水反光 + 城市万家灯火）
			sun_rot = Vector3(-5.0, 38.0, 0.0)
			sun_col = Color(0.96, 0.54, 0.36)
			sun_e = 0.52
			fill_col = Color(0.32, 0.48, 0.78)
			fill_e = 0.34
			bounce_col = Color(0.28, 0.34, 0.48)
			bounce_e = 0.20
			amb_e = 0.44
			sky_e = 0.40
			haze_col = Color(0.22, 0.32, 0.50)
			sun_haze = Color(0.88, 0.50, 0.34)
			cloud_top = Color(0.72, 0.55, 0.50)
			cloud_bot = Color(0.24, 0.30, 0.44)
			water_sky = Color(0.30, 0.44, 0.68)
			fog_col = Color(0.26, 0.34, 0.50)
	sun_light.rotation_degrees = sun_rot
	sun_light.light_color = sun_col
	sun_light.light_energy = sun_e
	if fill_light != null:
		fill_light.light_color = fill_col
		fill_light.light_energy = fill_e
	if bounce_light != null:
		bounce_light.light_color = bounce_col
		bounce_light.light_energy = bounce_e
	env_res.ambient_light_energy = amb_e
	env_res.background_energy_multiplier = sky_e
	env_res.fog_light_color = fog_col
	var sdir := sun_light.global_basis.z.normalized()
	if terrain_smat != null:
		terrain_smat.set_shader_parameter("sun_dir", sdir)
		terrain_smat.set_shader_parameter("haze_color", haze_col)
		terrain_smat.set_shader_parameter("sun_haze_color", sun_haze)
		terrain_smat.set_shader_parameter("city_night_glow", [0.0, 0.42, 1.0][time_mode])
	if water_smat != null:
		water_smat.set_shader_parameter("sun_dir", sdir)
		water_smat.set_shader_parameter("haze_color", haze_col)
		water_smat.set_shader_parameter("sun_haze_color", sun_haze)
		water_smat.set_shader_parameter("sky_reflect_color", water_sky)
	if cloud_smat != null:
		cloud_smat.set_shader_parameter("sun_top_color", cloud_top)
		cloud_smat.set_shader_parameter("shade_bot_color", cloud_bot)
		cloud_smat.set_shader_parameter("haze_color", haze_col)
	# 修复此前按原始 mode 索引数组在 N 键循环到 mode=3 时越界崩溃的 Bug（改用取模后的 time_mode！）
	var win_e: float = [0.0, 0.65, 1.35][time_mode]
	for fm in _facade_mats:
		if is_instance_valid(fm):
			fm.emission_energy_multiplier = win_e
	var bld_e: float = [0.0, 0.72, 1.48][time_mode]
	for bsm in _building_smats:
		if is_instance_valid(bsm):
			bsm.set_shader_parameter("sun_dir", sdir)
			bsm.set_shader_parameter("haze_color", haze_col)
			bsm.set_shader_parameter("sun_haze_color", sun_haze)
			bsm.set_shader_parameter("emission_energy", bld_e)

## 实时更新风向袋、云层漂移、ATC 旋转雷达、跨海大桥障碍闪灯与珠江口动态航行货轮
func update_atmosphere(wind_world: Vector3, delta: float) -> void:
	_world_t += delta
	var wspd := Vector2(wind_world.x, wind_world.z).length()
	if is_instance_valid(windsock_pivot) and wspd > 0.2:
		var target_yaw := atan2(-wind_world.z, wind_world.x)
		windsock_pivot.rotation.y = lerp_angle(windsock_pivot.rotation.y, target_yaw, clampf(delta * 2.5, 0.0, 1.0))
		var droop := lerpf(0.55, 0.05, clampf(wspd / 12.0, 0.0, 1.0))
		for i in windsock_cones.size():
			var c := windsock_cones[i]
			c.rotation.z = PI * 0.5 - droop * (0.6 + 0.3 * float(i))
	if is_instance_valid(cloud_root):
		cloud_root.position += Vector3(wind_world.x, 0.0, wind_world.z) * delta * 0.35
		if cloud_root.position.length() > 4000.0:
			cloud_root.position = Vector3.ZERO
	if is_instance_valid(radar_bar):
		radar_bar.rotation.y += delta * 1.15
	# 桥塔与塔台红色航空障碍灯 1.8 s 慢闪
	var b_e := 4.5 if sin(_world_t * 3.5) > 0.1 else 0.4
	for bm in bridge_beacons:
		bm.emission_energy_multiplier = b_e
	# 珠江口集装箱货轮缓慢巡航（超出 1800 m 自动平滑回航道起点）
	for sh in ships_moving:
		var sn: Node3D = sh["node"]
		if not is_instance_valid(sn):
			continue
		sn.position += (sh["dir"] as Vector3) * float(sh["speed"]) * delta
		if sn.position.distance_to(sh["origin"] as Vector3) > 1800.0:
			sn.position = sh["origin"] as Vector3
