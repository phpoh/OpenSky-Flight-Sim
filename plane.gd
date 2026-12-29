class_name FlightPlane
extends RigidBody3D
## Airbus A330-300（中国南方航空）—— 刚体气动 + 起落架射线悬挂 + 鼠标实时视角

const FM = preload("res://flight_model.gd")
# 质量/惯量/单发推力统一取自 FlightModel（专业 FDM 参数源）
const VIEW_COUNT := 9

func get_view_names() -> Array:
	return [Loc.t("view_0"), Loc.t("view_1"), Loc.t("view_2"), Loc.t("view_3"), Loc.t("view_4"), Loc.t("view_5"), Loc.t("view_6"), Loc.t("view_7"), Loc.t("view_8")]
const SPAWN_POS := Vector3(0, 17.3, 700)
const FLAP_DEGS := [0.0, 5.0, 15.0, 25.0, 30.0]
# 升降舵：δe<0 抬头（FM.CM_DE = -1.3，δe 正产生低头力矩）
const ELEV_MAX := 0.35          # 全舵偏角 rad ≈ 20°
const AILERON_MAX := 0.40
const RUDDER_MAX := 0.30
# pitch_trim 语义已改为"升降舵配平偏角 δe_trim"（不再是迎角目标）：
#   负 = 抬头配平，正 = 低头配平。配平通过 Cm=0 自然产生平衡迎角。
const TRIM_MAX := -0.22         # 最大抬头配平 δe (rad)
const TRIM_MIN := 0.10          # 最大低头配平 δe (rad)
const TRIM_RATE := 0.18         # rad/s
# 一键起飞辅助参数（按真实 777 起飞剖面：Vr 抬轮 → 15° 姿态、V2+15 爬升 → 收襟翼 → 1500 ft 改平加速）
const AP_ROTATE_SPEED := 79.0   # 约 154 kt（Vr）开始抬轮
const AP_SAFE_AGL := 460.0      # 约 1500 ft：到达后改平加速
const AP_CLIMB_PITCH := 13.8    # 初始爬升俯仰姿态目标（°），实际由速度反馈在 8~16° 间微调
const AP_CLIMB_SPEED := 81.0    # 初始爬升目标空速 m/s（约 157 kt = V2+15）
const AP_LEVEL_SPEED := 105.0   # 改平后巡航目标空速 m/s（约 204 kt，襟翼 0 的 1g 平飞余量充足）
# 地面风：来向 350°（基本沿 36 号跑道逆风）、7 kt，带缓慢阵风。气动计算用空速（地速 − 风速），
# 所以逆风起飞滑跑更短、顺风更长，HUD 显示的空速/地速/风向也第一次是真实物理量。
const WIND_FROM_DEG := 350.0
const WIND_SPEED_KT := 7.0
const KT_TO_MS := 0.514444
# ---- 座舱（FlightGear 777 飞行甲板模型，见 cockpit/）；坐标为机体局部坐标（X 右 / Y 上 / -Z 前）----
const CKPT_ORIGIN := Vector3(0.0, 1.35, -29.80)   # 对齐 777-300ER 真实机头风挡位置
const CKPT_EYE := Vector3(-0.53, 0.78, -0.98)     # 机长眼位（模型坐标系：左座）

var world: FlightWorld
## 专业气动力模型（纯函数，逐帧复用）。所有力/力矩由它按无量纲导数表算出。
var flight_model = FM.new()
var vel := Vector3.ZERO
var thr := 0.0
var eng_n1 := 0.0
var gear_down := true
var gear_anim := 1.0
var flaps_idx := 2
var flaps_deg := 15.0
var brakes := false
var cam_mode := 0
var running := false
var paused := false
var crashed := false
var on_ground := true
var muted := false
var aoa := 0.0
var contacts := 0
var agl := 0.0
var elev_cmd := 0.0
var mouse_yaw := 0.0
var mouse_pitch := 0.0
var cam_zoom := 1.0
var cam_zoom_tgt := 1.0
var _cam_follow_yaw := 0.0
var _cam_yaw_init := false
var mouse_freed := false
var _free_drag := false
var mouse_yaw_tgt := 0.0
var mouse_pitch_tgt := 0.0
var mouse_sens_scale := 1.0
var _mouse_skip := false
var hud: Node
var pitch_trim := 0.0      # 升降舵配平偏角 δe_trim (rad)：负抬头 / 正低头
var autopilot := false     # T 键一键起飞辅助
var ap_stage := 0          # 0 推油门 / 1 抬轮 / 2 收轮收襟翼爬升 / 3 改平平飞（高度+速度保持）
var ap_pitch_tgt := 0.0    # AP 当前俯仰姿态目标（°）
var ap_alt_hold := 460.0   # AP 平飞段高度目标（AGL m）
var ap_thr_int := 0.0      # AP 自动油门积分项
var ap_ail_cmd := 0.0      # 自动降落横侧指令（副翼偏角 rad）
var ap_rud_cmd := 0.0      # 自动降落偏航/拉平去蟹角方向舵指令（rad）
var _ap_loc_int := 0.0     # CAT IIIB 航向道侧风积分消除稳态偏差
var _ap_gs_int := 0.0      # CAT IIIB 3° 下滑道高度积分消除稳态高度偏差
var ap_side := 1.0         # 自动降落进近方向侧（+1 南侧向北 / -1 北侧向南）
var ap_cap_phase := 0      # 捕获阶段：1 出场至入口 fix / 2 瞄 FAF / 3 航向截获（对齐后才进下滑道）
var ap_entry_u := 7500.0   # 入口 fix 沿进近轴坐标（由激活/复飞时的位置定，固定不变防目标漂移绕圈）
var ap_goaround := false   # 自动降落复飞标志（能量过剩时拉起重新截获）
var ap_goaround_phase := 0 # 复飞阶段：1 直线爬升 / 2 转弯返场
var ap_rwy_center := Vector3(0.0, 12.0, 0.0)
var ap_rwy_fwd := Vector3(0.0, 0.0, -1.0)
var ap_rwy_right := Vector3(1.0, 0.0, 0.0)
var ap_rwy_elev := 12.0
var ap_rwy_half_len := 1300.0
var ap_rwy_id := "VHHH 07R"
var ap_loc_err_m := 0.0    # 实时航向道中心线横向偏差（m，右正左负，供黑匣子日志记录）
var ap_gs_err_m := 0.0     # 实时 3° 下滑道高度偏差（m，高正低负）
# ---- 回放系统：20Hz 记录飞行状态，P 键暂停进入回放，底部进度条拖动 ----
const REC_RATE := 20.0
const REC_MAX := 72000
var rec_samples: Array = []
var rec_clock := 0.0
var rec_timer := 0.0
var replay_active := false
var replay_playing := false
var replay_time := 0.0
var replay_speed := 1.0
var replay_scrubbing := false
var _replay_saved := {}
var _rp_ail := 0.0
var _rp_elev := 0.0
var _rp_rud := 0.0
var _rp_flapv := 0.0
var _rp_spoilv := 0.0
var _rp_bogiet := 0.0
var _rp_oleo := 0.0
var _rp_steer := 0.0
var airspeed := 0.0        # 真空速（相对空气，含风修正）m/s
var wind_world := Vector3.ZERO
var wind_kn := WIND_SPEED_KT
var wind_t := 0.0
var shake_t := 0.0
var thump := 0.0           # 接地瞬间的机身抖动强度（随接地下沉率增大，指数衰减）
var reverser := false      # 地面反推（X 键或落地刹车时自动触发）
var reverser_anim := 0.0
var speedbrake := false    # Z 键减速板/扰流板
var spoiler_norm := 0.0
var last_landing_fpm := 0.0
var landing_grade := ""
var landing_msg_t := 0.0
var strobe_mats: Array[StandardMaterial3D] = []
var tire_smoke: GPUParticles3D
var contrail_nodes: Array[GPUParticles3D] = []
var reverser_node: Node3D
var slat_node: Node3D
var gear_nose_n: Node3D
var gear_main_l_n: Node3D
var gear_main_r_n: Node3D
var gear_main_l_arm_n: Node3D
var gear_main_r_arm_n: Node3D
var gear_main_l_brace_n: Node3D
var gear_main_r_brace_n: Node3D
var bogie_l_n: Node3D
var bogie_r_n: Node3D
var door_nose_l_n: Node3D
var door_nose_r_n: Node3D
var door_main_l_n: Node3D
var door_main_r_n: Node3D
var door_wing_l_n: Node3D
var door_wing_r_n: Node3D
var bogie_tilt_vis := 0.0
var wheel_rate := 0.0
var oleo_comp_vis := 0.0
var nose_steer_vis := 0.0
var tire_smoke_nodes: Array[GPUParticles3D] = []
var spoiler_signs: Array[float] = []
var flap_signs: Array[float] = []
var elev_signs: Array[float] = []
var flaperon_nodes: Array[Node3D] = []
var flaperon_axes: Array[Vector3] = []
var flaperon_flap_signs: Array[float] = []
var flaperon_ail_signs: Array[float] = []
var has_hd_aircraft := false

var gear: Node3D
var fans: Array[Node3D] = []
var wheels: Array[Node3D] = []
var beacon_mat: StandardMaterial3D
var camera: Camera3D
var eng_player: AudioStreamPlayer
var wind_player: AudioStreamPlayer
var visual_root: Node3D
var _prev_xf := Transform3D.IDENTITY
var _curr_xf := Transform3D.IDENTITY
var _turb_vec := Vector3.ZERO
var _turb_rng := RandomNumberGenerator.new()
var _screen_idx := 0
var ldg_lights_on := true
var strobe_lights_on := true
var landing_spot: SpotLight3D
var ap_hdg_hold := false
var ap_hdg_target := 0.0
var ap_alt_only := false
var hovered_ctrl_label := ""
var hovered_ctrl_id := ""
var cockpit_ctrls: Array = []    # [{id, label, pos, radius, led_mat, mesh, mode}]
var _click_snd: AudioStreamPlayer
var _lever_snd: AudioStreamPlayer
var _ap_snd: AudioStreamPlayer
var _gear_snd: AudioStreamPlayer
var screens: Array = []
var screen_vps: Array[SubViewport] = []
var cockpit_root: Node3D
var stick_l: Node3D
var stick_r: Node3D
var stick_roll_vis := 0.0
var stick_pitch_vis := 0.0
var cam_pos := Vector3(0, 36, 770)
var blink_t := 0.0
var screen_t := 0.0
var wheel_spin := 0.0
var saved_lin := Vector3.ZERO
var saved_ang := Vector3.ZERO
var hold := false
var was_on_ground := true
var _was_running := false
var _n2 := 60.0              # 发动机高压转子转速 (%)，慢车 60% / 最大 100%

func _mat(color: Color, rough := 0.4, metal := 0.4) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

var m_white: StandardMaterial3D
var m_blue: StandardMaterial3D
var m_dark: StandardMaterial3D
var m_glass: StandardMaterial3D
var m_ti: StandardMaterial3D
var m_wing: StandardMaterial3D
var m_fuselage: StandardMaterial3D   # 带程序化涂装纹理的机身
var m_livery: StandardMaterial3D     # 深蓝涂装
var m_stripe: StandardMaterial3D     # 深色细条纹
var m_seam: StandardMaterial3D       # 蒙皮接缝 / 铆钉线
var m_seam_wing: StandardMaterial3D  # 翼面蒙皮线（比机身缝线更浅，远看不显脏）
var m_rubber: StandardMaterial3D     # 哑光轮胎
var m_exhaust: StandardMaterial3D    # 排气锥
var m_ctrl: StandardMaterial3D       # 可动控制面蒙皮（比机翼略深，偏转轮廓更清晰）
var m_spoiler: StandardMaterial3D    # 扰流板
var exterior_nodes: Array[Node3D] = []

# ---- 可动控制面引用（建模时填充，_process 中逐帧驱动）----
var ail_nodes: Array[Node3D] = []
var ail_axes: Array[Vector3] = []
var ail_signs: Array[float] = []
var flap_nodes: Array[Node3D] = []
var flap_axes: Array[Vector3] = []
var elev_nodes: Array[Node3D] = []
var elev_axes: Array[Vector3] = []
var rudder_nodes: Array[Node3D] = []
var rudder_axes: Array[Vector3] = []
var spoiler_nodes: Array[Node3D] = []
var spoiler_axes: Array[Vector3] = []
# 平滑后的视觉偏角（rad）。约定全部统一为"正角 = 后缘下偏"，
# 各节点的 axis 已在建模时按左右翼翻转过符号，因此可直接套用。
var ail_vis := 0.0
var flap_vis := 0.0
var elev_vis := 0.0
var rudder_vis := 0.0
var spoiler_vis := 0.0

func _ready() -> void:
	add_to_group("plane")
	world = get_tree().get_first_node_in_group("world") as FlightWorld
	# 材质分层：机身以漫反射为主（金属度过高在无反射探针时会发黑），
	# 玻璃低粗糙度带反射，钛合金件适度金属，轮胎/排气哑光。
	# 材质分层：真实涂装不发光（旧版给机翼/垂尾/舵面加了自发光，
	# 阴影面也在"自己发亮"，整个机身像塑料白模，这是"假"的主要视觉来源）。
	# 受光面由太阳/天空光照明，背光面靠世界里的地面反光补亮。
	m_white = _mat(Color(0.92, 0.93, 0.94), 0.28, 0.12)
	m_white.clearcoat_enabled = true
	m_white.clearcoat = 0.45
	m_white.clearcoat_roughness = 0.22
	m_blue = _mat(Color(0.0, 0.30, 0.58), 0.28, 0.12)
	m_dark = _mat(Color(0.08, 0.11, 0.13), 0.50, 0.05)
	m_glass = _mat(Color(0.03, 0.06, 0.09), 0.06, 0.35)
	m_ti = _mat(Color(0.58, 0.62, 0.66), 0.24, 0.60)
	m_wing = _mat(Color(0.80, 0.82, 0.84), 0.34, 0.16)
	m_wing.clearcoat_enabled = true
	m_wing.clearcoat = 0.30
	m_wing.clearcoat_roughness = 0.28
	m_fuselage = _mat(Color(1, 1, 1), 0.28, 0.10)
	m_fuselage.clearcoat_enabled = true
	m_fuselage.clearcoat = 0.50
	m_fuselage.clearcoat_roughness = 0.20
	m_fuselage.albedo_texture = _fuselage_livery()
	m_livery = _mat(Color(0.02, 0.62, 0.86), 0.28, 0.12)   # 南航蓝 #0093D0（垂尾/翼尖/发动机条纹）
	m_livery.clearcoat_enabled = true
	m_livery.clearcoat = 0.45
	m_livery.clearcoat_roughness = 0.22
	m_stripe = _mat(Color(0.06, 0.09, 0.12), 0.42, 0.10)
	m_seam = _mat(Color(0.44, 0.48, 0.52), 0.70, 0.10)
	m_seam_wing = _mat(Color(0.67, 0.70, 0.73), 0.70, 0.10)
	m_rubber = _mat(Color(0.065, 0.07, 0.075), 0.94, 0.0)
	m_exhaust = _mat(Color(0.30, 0.28, 0.25), 0.45, 0.45)
	m_ctrl = _mat(Color(0.77, 0.80, 0.83), 0.38, 0.12)
	m_spoiler = _mat(Color(0.40, 0.43, 0.46), 0.55, 0.15)
	_turb_rng.seed = 20261222
	# 独立渲染视觉根节点（top_level=true）：在 _process 中按物理插值因子平滑驱动，
	# 彻底消除 60 Hz 画面与物理步长之间的“一抖一抖”步进卡顿感！
	visual_root = Node3D.new()
	visual_root.name = "VisualRoot"
	visual_root.top_level = true
	add_child(visual_root)

	if not _build_hd_aircraft():
		_build_fuselage()
		_build_wings()
		_build_engines()
		_build_gear()
	_build_lights()
	_build_fx()
	# 记录机体外部网格，座舱视角时隐藏（否则机身内壁挡住视线全黑）
	for ch in visual_root.get_children():
		if ch is Node3D:
			exterior_nodes.append(ch)
	_build_cockpit()
	_build_cockpit_sfx()
	camera = Camera3D.new()
	camera.fov = 68.0
	camera.near = 0.3
	camera.far = 92000
	camera.current = true
	get_tree().root.add_child.call_deferred(camera)
	_setup_physics()
	_build_audio()
	reset_flight()

func _setup_physics() -> void:
	mass = FM.MASS
	gravity_scale = 1.0
	can_sleep = false
	continuous_cd = true
	# 阻尼完全由气动导数 Cl_p/Cm_q/Cn_r 提供，引擎阻尼必须彻底关掉。
	# Godot 4.3 默认 linear_damp_mode=SPATIAL，会把项目默认 0.1/s 叠加到刚体上；
	# 必须用 REPLACE 模式让 damp=0 真正生效，否则会出现"幽灵阻力"拖住滑跑。
	angular_damp_mode = DAMP_MODE_REPLACE
	linear_damp_mode = DAMP_MODE_REPLACE
	angular_damp = 0.0
	linear_damp = 0.0
	center_of_mass_mode = CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, -0.55, 0.5)
	# Godot 局部轴：X=右(俯仰轴), Y=上(偏航轴), Z=后(滚转轴)
	# 工程轴惯量：IXX(滚转)=1.4e7, IYY(俯仰)=2.9e7, IZZ(偏航)=4.2e7（真实飞机 Izz 最大）
	inertia = Vector3(FM.IYY, FM.IZZ, FM.IXX)
	contact_monitor = true
	max_contacts_reported = 6
	freeze = true
	var phys := PhysicsMaterial.new()
	phys.friction = 0.02
	phys.bounce = 0.0
	physics_material_override = phys
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	# 碰撞盒只作兜底防穿透：必须比主起落架接地点更高、更短。
	# 旧尺寸 (6.2,3.0,42) 底面仅比轮胎高 3.25m，飞机在 ~9° 迎角时
	# 盒尾部就插入跑道，被 Godot 求解器以 0.4 摩擦拖住（实测滑跑加速度
	# 从 3 m/s² 掉到 1.3 m/s²），并人为把飞机"顶"在 12° 抬头姿态。
	# 新盒高置且缩短：底面前缘/后缘都在轮胎接地点上方 4m 以上，
	# 正常抬轮/着陆拉平不会擦到；即使擦到也几乎无摩擦。
	box.size = Vector3(5.4, 2.0, 17.0)
	col.shape = box
	col.position = Vector3(0, 1.2, 0.0)
	add_child(col)

func reset_flight() -> void:
	var t := Transform3D(Basis.IDENTITY, SPAWN_POS)
	if is_inside_tree():
		PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, t)
		PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	global_position = SPAWN_POS
	global_basis = Basis.IDENTITY
	_prev_xf = t
	_curr_xf = t
	if is_instance_valid(visual_root):
		visual_root.global_transform = t
	_turb_vec = Vector3.ZERO
	ap_hdg_hold = false
	ap_alt_only = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	vel = Vector3.ZERO
	thr = 0.0
	eng_n1 = 0.0
	_n2 = 60.0
	gear_down = true
	gear_anim = 1.0
	rec_samples.clear()
	rec_clock = 0.0
	rec_timer = 0.0
	replay_active = false
	replay_playing = false
	replay_time = 0.0
	if gear:
		gear.visible = true
		gear.position.y = 0.0
	flaps_idx = 2
	flaps_deg = FLAP_DEGS[flaps_idx]
	brakes = false
	crashed = false
	on_ground = true
	was_on_ground = true
	paused = false
	hold = false
	elev_cmd = 0.0
	pitch_trim = 0.0
	autopilot = false
	ap_stage = 0
	ap_pitch_tgt = 0.0
	ap_alt_hold = AP_SAFE_AGL
	ap_thr_int = 0.0
	airspeed = 0.0
	wind_t = 0.0
	wind_kn = WIND_SPEED_KT
	thump = 0.0
	aoa = 0.0
	reverser = false
	reverser_anim = 0.0
	speedbrake = false
	spoiler_norm = 0.0
	landing_grade = ""
	landing_msg_t = 0.0
	flight_model.reset_mass()
	mass = flight_model.current_mass
	saved_lin = Vector3.ZERO
	saved_ang = Vector3.ZERO
	freeze = not running
	cam_pos = SPAWN_POS + Vector3(0, 12, 68)
	cam_zoom = 1.0
	cam_zoom_tgt = 1.0
	_cam_follow_yaw = 0.0
	_cam_yaw_init = false
	_free_drag = false

func _build_hd_aircraft() -> bool:
	# 加载真实高精度 Boeing 777-300ER 外部 3D 模型（FlightGear 777-300ER，21 个独立铰接部件 + PBR 面板法线）
	var jf := FileAccess.open("res://assets/aircraft/parts.json", FileAccess.READ)
	if jf == null:
		return false
	var parsed = JSON.parse_string(jf.get_as_text())
	jf.close()
	if not (parsed is Dictionary) or not parsed.has("airframe"):
		return false
	var parts: Dictionary = parsed

	# 构建 6 套实拍录像级 PBR 材质（高光航空聚氨酯清漆 + 2K 蒙皮铆钉法线 + 2K 粗糙度贴图）
	var liv_tex: Texture2D = load("res://assets/aircraft/livery_cpa.png")
	var liv_nor: Texture2D = load("res://assets/aircraft/livery_normal.png")
	var liv_rough: Texture2D = load("res://assets/aircraft/livery_roughness.png") if ResourceLoader.exists("res://assets/aircraft/livery_roughness.png") else null

	var mat_livery := StandardMaterial3D.new()
	mat_livery.albedo_color = Color(1.0, 1.0, 1.0)
	mat_livery.albedo_texture = liv_tex
	if liv_nor != null:
		mat_livery.normal_enabled = true
		mat_livery.normal_texture = liv_nor
		mat_livery.normal_scale = 0.45
	if liv_rough != null:
		mat_livery.roughness_texture = liv_rough
		mat_livery.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		mat_livery.roughness = 1.0
	else:
		mat_livery.roughness = 0.30
	mat_livery.metallic = 0.12
	mat_livery.clearcoat_enabled = true
	mat_livery.clearcoat = 0.55
	mat_livery.clearcoat_roughness = 0.16
	mat_livery.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat_livery.cull_mode = BaseMaterial3D.CULL_BACK

	var mat_chrome := StandardMaterial3D.new()
	mat_chrome.albedo_color = Color(0.88, 0.90, 0.93)
	mat_chrome.roughness = 0.10
	mat_chrome.metallic = 0.94

	var mat_glass := StandardMaterial3D.new()
	mat_glass.albedo_color = Color(0.03, 0.08, 0.13)
	mat_glass.roughness = 0.04
	mat_glass.metallic = 0.40
	mat_glass.clearcoat_enabled = true
	mat_glass.clearcoat = 0.92
	mat_glass.clearcoat_roughness = 0.04

	var mat_rubber := StandardMaterial3D.new()
	mat_rubber.albedo_color = Color(0.055, 0.06, 0.065)
	mat_rubber.roughness = 0.95
	mat_rubber.metallic = 0.0

	var mat_dark := StandardMaterial3D.new()
	mat_dark.albedo_color = Color(0.13, 0.14, 0.16)
	mat_dark.roughness = 0.50
	mat_dark.metallic = 0.32

	# 舱门内侧材质：浅灰绿锌铬涂层（避免收放中段整块黑色垂板）
	var mat_door := StandardMaterial3D.new()
	mat_door.albedo_color = Color(0.58, 0.60, 0.56)
	mat_door.roughness = 0.85
	mat_door.metallic = 0.15

	var mat_metal := StandardMaterial3D.new()
	mat_metal.albedo_color = Color(0.72, 0.75, 0.78)
	mat_metal.roughness = 0.24
	mat_metal.metallic = 0.74

	var mat_map := {
		"mat_livery": mat_livery,
		"mat_chrome": mat_chrome,
		"mat_glass": mat_glass,
		"mat_rubber": mat_rubber,
		"mat_dark": mat_dark,
		"mat_metal": mat_metal,
	}

	var load_part := func(pname: String, parent_n: Node3D = null, parent_piv: Vector3 = Vector3.ZERO) -> Node3D:
		if not parts.has(pname):
			return null
		var m := load("res://assets/aircraft/%s.obj" % pname) as ArrayMesh
		if m == null:
			return null
		for si in m.get_surface_count():
			var sname := m.surface_get_name(si)
			if pname.begins_with("door_"):
				m.surface_set_material(si, mat_door)
			elif mat_map.has(sname):
				m.surface_set_material(si, mat_map[sname])
			else:
				m.surface_set_material(si, mat_livery)
		var info: Dictionary = parts[pname]
		var piv_arr: Array = info.get("pivot", [0.0, 0.0, 0.0])
		var piv := Vector3(float(piv_arr[0]), float(piv_arr[1]), float(piv_arr[2]))
		var holder := Node3D.new()
		holder.name = "Part_" + pname
		holder.position = piv - parent_piv
		var mi := MeshInstance3D.new()
		mi.mesh = m
		holder.add_child(mi)
		if parent_n != null:
			parent_n.add_child(holder)
		else:
			visual_root.add_child(holder)
		return holder

	var get_piv := func(pname: String) -> Vector3:
		var info: Dictionary = parts.get(pname, {})
		var arr: Array = info.get("pivot", [0.0, 0.0, 0.0])
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))

	var get_axis := func(pname: String) -> Vector3:
		var info: Dictionary = parts.get(pname, {})
		var ax: Array = info.get("axis", [1.0, 0.0, 0.0])
		return Vector3(float(ax[0]), float(ax[1]), float(ax[2])).normalized()

	var airframe_n: Node3D = load_part.call("airframe")
	if airframe_n == null:
		return false

	# ---- 真实波音 777-300ER 铰接起落架层级树（前起落架前收 + 6轮小车式主起落架倾斜内收 + 舱门三段开合 + 独立转轮）----
	gear = Node3D.new()
	gear.name = "LandingGearAssembly"
	visual_root.add_child(gear)

	gear_nose_n = load_part.call("gear_nose", gear, Vector3.ZERO)
	if gear_nose_n != null:
		var wn: Node3D = load_part.call("wheel_nose", gear_nose_n, get_piv.call("gear_nose"))
		if wn != null:
			wheels.append(wn)
	door_nose_l_n = load_part.call("door_nose_l", gear, Vector3.ZERO)
	door_nose_r_n = load_part.call("door_nose_r", gear, Vector3.ZERO)

	gear_main_l_n = load_part.call("gear_main_l", gear, Vector3.ZERO)
	if gear_main_l_n != null:
		bogie_l_n = load_part.call("bogie_l", gear_main_l_n, get_piv.call("gear_main_l"))
		if bogie_l_n != null:
			var bp_l: Vector3 = get_piv.call("bogie_l")
			for wn_l in ["wheel_l1", "wheel_l2", "wheel_l3"]:
				var w_n: Node3D = load_part.call(wn_l, bogie_l_n, bp_l)
				if w_n != null:
					wheels.append(w_n)

	gear_main_r_n = load_part.call("gear_main_r", gear, Vector3.ZERO)
	if gear_main_r_n != null:
		bogie_r_n = load_part.call("bogie_r", gear_main_r_n, get_piv.call("gear_main_r"))
		if bogie_r_n != null:
			var bp_r: Vector3 = get_piv.call("bogie_r")
			for wn_r in ["wheel_r1", "wheel_r2", "wheel_r3"]:
				var w_n: Node3D = load_part.call(wn_r, bogie_r_n, bp_r)
				if w_n != null:
					wheels.append(w_n)

	# 主起落架上部内伸侧撑+下斜撑（从支柱网格离线拆出）：收放时仅部分跟转（35%）模拟折叠，
	# 杆头始终留在机身轮廓内；若完全不动收放中段会脱离支柱浮在机腹外，若刚性同转又会扫出翼面
	gear_main_l_arm_n = load_part.call("gear_main_l_arm", gear, Vector3.ZERO)
	gear_main_r_arm_n = load_part.call("gear_main_r_arm", gear, Vector3.ZERO)
	gear_main_l_brace_n = load_part.call("gear_main_l_brace", gear, Vector3.ZERO)
	gear_main_r_brace_n = load_part.call("gear_main_r_brace", gear, Vector3.ZERO)

	door_main_l_n = load_part.call("door_main_l", gear, Vector3.ZERO)
	door_main_r_n = load_part.call("door_main_r", gear, Vector3.ZERO)
	door_wing_l_n = load_part.call("door_wing_l", gear, Vector3.ZERO)
	door_wing_r_n = load_part.call("door_wing_r", gear, Vector3.ZERO)

	reverser_node = load_part.call("reversers")
	slat_node = load_part.call("slats")

	for fname in ["fan_l", "fan_r"]:
		var fn: Node3D = load_part.call(fname)
		if fn != null:
			fans.append(fn)

	for spec in [
		["flap_in_l", 1.0], ["flap_in_r", -1.0],
		["flap_out_l", 1.0], ["flap_out_r", -1.0],
	]:
		var n: Node3D = load_part.call(spec[0])
		if n != null:
			flap_nodes.append(n)
			flap_axes.append(get_axis.call(spec[0]))
			flap_signs.append(float(spec[1]))

	for spec in [["ail_l", 1.0], ["ail_r", 1.0]]:
		var n: Node3D = load_part.call(spec[0])
		if n != null:
			ail_nodes.append(n)
			ail_axes.append(get_axis.call(spec[0]))
			ail_signs.append(float(spec[1]))

	# 777 真实襟副翼 (Flaperon)：同时随襟翼下垂并与副翼差动偏转，彻底消除内/外侧襟翼间阶梯断层！
	for spec in [["flaperon_l", 1.0, 0.55], ["flaperon_r", -1.0, 0.55]]:
		var n: Node3D = load_part.call(spec[0])
		if n != null:
			flaperon_nodes.append(n)
			flaperon_axes.append(get_axis.call(spec[0]))
			flaperon_flap_signs.append(float(spec[1]))
			flaperon_ail_signs.append(float(spec[2]))

	# 注意：扰流板左右轴在 parts.json 中同为 +X（未镜像），符号必须同为 -1 才同向上偏（曾误设 +1 致右扰流板下偏进翼面）
	for spec in [
		["spoiler_in_l", -1.0], ["spoiler_in_r", -1.0],
		["spoiler_out_l", -1.0], ["spoiler_out_r", -1.0],
	]:
		var n: Node3D = load_part.call(spec[0])
		if n != null:
			spoiler_nodes.append(n)
			spoiler_axes.append(get_axis.call(spec[0]))
			spoiler_signs.append(float(spec[1]))

	for spec in [["elev_l", -1.0], ["elev_r", 1.0]]:
		var n: Node3D = load_part.call(spec[0])
		if n != null:
			elev_nodes.append(n)
			elev_axes.append(get_axis.call(spec[0]))
			elev_signs.append(float(spec[1]))

	var rud_n: Node3D = load_part.call("rudder")
	if rud_n != null:
		rudder_nodes.append(rud_n)
		rudder_axes.append(get_axis.call("rudder"))

	has_hd_aircraft = true
	return true

# ================= 建模（程序化回退） =================
func _lathe(profile: Array, seg: int, mat: Material, parent: Node3D, phi0 := 0.0, phi1 := TAU) -> MeshInstance3D:
	# profile: Vector2(t 沿 Z 轴, r 半径)，机头朝 -Z
	# UV: u 沿周向、v 沿机身纵向（按真实 Z 归一化），供程序化涂装纹理使用
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var zmin: float = profile[0].x
	var zmax: float = profile[profile.size() - 1].x
	var zspan := maxf(0.001, zmax - zmin)
	var pspan := maxf(0.0001, phi1 - phi0)
	for i in profile.size() - 1:
		var p0: Vector2 = profile[i]
		var p1: Vector2 = profile[i + 1]
		var v0 := (p0.x - zmin) / zspan
		var v1 := (p1.x - zmin) / zspan
		for j in seg:
			var a0 := phi0 + (phi1 - phi0) * j / seg
			var a1 := phi0 + (phi1 - phi0) * (j + 1) / seg
			var u0 := (a0 - phi0) / pspan
			var u1 := (a1 - phi0) / pspan
			var A := Vector3(p0.y * sin(a0), p0.y * cos(a0), p0.x)
			var B := Vector3(p0.y * sin(a1), p0.y * cos(a1), p0.x)
			var C := Vector3(p1.y * sin(a1), p1.y * cos(a1), p1.x)
			var D := Vector3(p1.y * sin(a0), p1.y * cos(a0), p1.x)
			st.set_uv(Vector2(u0, v0))
			st.add_vertex(A)
			st.set_uv(Vector2(u1, v0))
			st.add_vertex(B)
			st.set_uv(Vector2(u1, v1))
			st.add_vertex(C)
			st.set_uv(Vector2(u0, v0))
			st.add_vertex(A)
			st.set_uv(Vector2(u1, v1))
			st.add_vertex(C)
			st.set_uv(Vector2(u0, v1))
			st.add_vertex(D)
	st.generate_normals()
	var mesh := st.commit()
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	inst.material_override = mat
	parent.add_child(inst)
	return inst

func _fuselage_livery() -> ImageTexture:
	# 南航 A330-300 官方涂装（assets/csn_livery.png，4096²）：
	# 白机身 + 南航蓝腰线（浅蓝条/藏蓝条/浅蓝细线）+「中国南方航空」前机身标题 +
	# 「CHINA SOUTHERN」中部标题 +「AIRBUS A330-300」小字 + 注册号 B-5917（后机身）+ 浅灰机腹/雷达罩。
	# 字标取自维基共享官方 China Southern Airlines logo.svg（藏青 #002052，南航蓝 #0093D0）。
	if ResourceLoader.exists("res://assets/csn_livery.png"):
		var t: Texture2D = load("res://assets/csn_livery.png")
		if t != null:
			return t
	var w := 512
	var h := 512
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.94, 0.95, 0.96))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(b)
	st.set_normal(n)
	st.add_vertex(c)

func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, flip := false) -> void:
	# Godot 以顺时针为正面：传入顶点按数学逆时针（法线 = n 一侧看）排列时，
	# 必须反序提交才是正面，否则背面渲染会翻转法线——机翼上表面明明法线朝上，
	# 却被当成背面用朝下的法线做光照，收到不到阳光，只剩地面反光，变成"黑机翼"。
	var verts := [a, c, b, a, d, c] if not flip else [a, b, c, a, c, d]
	for v in verts:
		st.set_normal(n)
		st.add_vertex(v)

func _wing(root := Vector3(2.3, -1.05, 0), le_r := -6.8, te_r := 5.4, tip_x := 30.15, tip_y := 0.95, le_t := 7.4, te_t := 10.0, th_r := 0.48, th_t := 0.13, mirror := false) -> MeshInstance3D:
	var s := -1.0 if mirror else 1.0
	var r := Vector3(root.x * s, root.y, 0)
	var tx := tip_x * s
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(r.x, r.y + th_r, le_r)
	var b := Vector3(r.x, r.y + th_r, te_r)
	var c := Vector3(tx, tip_y + th_t, te_t)
	var d := Vector3(tx, tip_y + th_t, le_t)
	var a2 := Vector3(r.x, r.y - th_r, le_r)
	var b2 := Vector3(r.x, r.y - th_r, te_r)
	var c2 := Vector3(tx, tip_y - th_t, te_t)
	var d2 := Vector3(tx, tip_y - th_t, le_t)
	_quad(st, a, b, c, d, Vector3.UP, mirror)
	_quad(st, a2, d2, c2, b2, Vector3.DOWN, mirror)
	_quad(st, a, d, d2, a2, Vector3(0, 0, -1), mirror)
	_quad(st, b, b2, c2, c, Vector3(0, 0, 1), mirror)
	_quad(st, a, a2, b2, b, Vector3(-s, 0, 0), mirror)
	_quad(st, d, c, c2, d2, Vector3(s, 0, 0), mirror)
	var inst := MeshInstance3D.new()
	inst.mesh = st.commit()
	inst.material_override = m_wing
	add_child(inst)
	return inst

func _box(size: Vector3, pos: Vector3, mat: Material, parent: Node3D) -> MeshInstance3D:
	var b := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	b.mesh = bm
	b.position = pos
	b.material_override = mat
	parent.add_child(b)
	return b

func _build_fuselage() -> void:
	_lathe([Vector2(-31.85, 0.03), Vector2(-31.2, 0.80), Vector2(-30.0, 1.60), Vector2(-28.2, 2.28), Vector2(-26.0, 2.64), Vector2(-22.5, 2.82), Vector2(16.0, 2.82), Vector2(21.0, 2.72), Vector2(25.5, 2.30), Vector2(28.8, 1.75), Vector2(30.8, 1.05), Vector2(31.85, 0.55)], 64, m_fuselage, self)
	# 风挡玻璃 + 六块式风挡框（中央/两侧立柱、前后边框）
	var wg := [Vector2(-28.7, 2.02), Vector2(-27.8, 2.45), Vector2(-26.2, 2.72), Vector2(-24.9, 2.80)]
	var wf := [Vector2(-28.7, 2.06), Vector2(-27.8, 2.49), Vector2(-26.2, 2.76), Vector2(-24.9, 2.84)]
	_lathe(wg, 16, m_glass, self, -0.62, 0.62)
	_lathe(wf, 3, m_seam, self, -0.018, 0.018)
	_lathe(wf, 3, m_seam, self, 0.300, 0.330)
	_lathe(wf, 3, m_seam, self, -0.330, -0.300)
	_lathe(wf, 3, m_seam, self, 0.605, 0.645)
	_lathe(wf, 3, m_seam, self, -0.645, -0.605)
	_lathe([Vector2(-28.80, 2.10), Vector2(-28.62, 2.10)], 12, m_seam, self, -0.645, 0.645)
	_lathe([Vector2(-25.00, 2.81), Vector2(-24.82, 2.81)], 12, m_seam, self, -0.645, 0.645)
	# 客舱门轮廓（前门 / 后门，左右各一）
	_door_outline(-24.6, -22.9, 1.0)
	_door_outline(-24.6, -22.9, -1.0)
	_door_outline(-0.8, 0.7, 1.0)
	_door_outline(-0.8, 0.7, -1.0)
	_door_outline(17.2, 18.9, 1.0)
	_door_outline(17.2, 18.9, -1.0)
	# 舷窗
	var win_mesh := BoxMesh.new()
	win_mesh.size = Vector3(0.05, 0.42, 0.34)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = win_mesh
	mm.instance_count = 84
	var n := 0
	for side in [-1, 1]:
		for i in 42:
			var z := -21.5 + i * 0.99
			var x: float = side * sqrt(2.835 * 2.835 - 0.8 * 0.8)
			mm.set_instance_transform(n, Transform3D(Basis.IDENTITY, Vector3(x, 0.8, z)))
			n += 1
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.material_override = m_glass
	add_child(inst)

func _door_outline(z0: float, z1: float, side: float) -> void:
	# 机身侧面的舱门细线框：在 (Z, 周向角) 面上画一个细长矩形
	var r := 2.845
	var p0 := 1.28 if side > 0.0 else -1.78
	var p1 := 1.78 if side > 0.0 else -1.28
	_lathe([Vector2(z0, r), Vector2(z0 + 0.09, r)], 8, m_seam, self, p0, p1)
	_lathe([Vector2(z1 - 0.09, r), Vector2(z1, r)], 8, m_seam, self, p0, p1)
	_lathe([Vector2(z0, r), Vector2(z1, r)], 3, m_seam, self, p0, p0 + 0.035)
	_lathe([Vector2(z0, r), Vector2(z1, r)], 3, m_seam, self, p1 - 0.035, p1)

func _wing_mark(root: Vector3, le_r: float, te_r: float, tip_x: float, tip_y: float, le_t: float, te_t: float, th_r: float, th_t: float, mirror: bool, t0: float, t1: float, cf0: float, cf1: float, mat: Material, upper: bool) -> void:
	# 在机翼上/下表面画一条细带：t 为展向比例，cf 为弦向比例
	var s := -1.0 if mirror else 1.0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 抬离翼面 7 cm：原 3 cm 在远处掠射角下与翼面发生深度冲突，蒙皮线变成一片黑色噪点
	var lift := 0.07
	var pts: Array[Vector3] = []
	for tc in [t0, t1]:
		var x := lerpf(root.x, tip_x, tc) * s
		var yb := lerpf(root.y, tip_y, tc)
		var th := lerpf(th_r, th_t, tc)
		var y := (yb + th + lift) if upper else (yb - th - lift)
		var le := lerpf(le_r, le_t, tc)
		var te := lerpf(te_r, te_t, tc)
		pts.append(Vector3(x, y, lerpf(le, te, cf0)))
		pts.append(Vector3(x, y, lerpf(le, te, cf1)))
	var n := Vector3.UP if upper else Vector3.DOWN
	_quad(st, pts[0], pts[2], pts[3], pts[1], n, mirror)
	var inst := MeshInstance3D.new()
	inst.mesh = st.commit()
	inst.material_override = mat
	add_child(inst)

func _main_wing_marks(mirror: bool) -> void:
	var root := Vector3(2.3, -1.05, 0.0)
	var le_r := -6.8
	var te_r := 5.4
	var tip_x := 30.15
	var tip_y := 0.95
	var le_t := 7.4
	var te_t := 10.0
	var th_r := 0.48
	var th_t := 0.13
	# 襟翼铰链线（上下表面）
	_wing_mark(root, le_r, te_r, tip_x, tip_y, le_t, te_t, th_r, th_t, mirror, 0.06, 0.96, 0.665, 0.685, m_seam_wing, true)
	_wing_mark(root, le_r, te_r, tip_x, tip_y, le_t, te_t, th_r, th_t, mirror, 0.06, 0.96, 0.665, 0.685, m_seam_wing, false)
	# 缝翼后缘线（外段）
	_wing_mark(root, le_r, te_r, tip_x, tip_y, le_t, te_t, th_r, th_t, mirror, 0.46, 0.985, 0.105, 0.122, m_seam_wing, true)
	# 副翼铰链线（外段）
	_wing_mark(root, le_r, te_r, tip_x, tip_y, le_t, te_t, th_r, th_t, mirror, 0.70, 0.965, 0.700, 0.720, m_seam_wing, true)
	# 襟翼 / 副翼分段缝
	for t in [0.34, 0.68, 0.84]:
		_wing_mark(root, le_r, te_r, tip_x, tip_y, le_t, te_t, th_r, th_t, mirror, t - 0.006, t + 0.006, 0.66, 0.88, m_seam_wing, true)

# ================= 可动控制面 / 机翼细节建模 =================
func _main_station(t: float, mirror: bool) -> Dictionary:
	var s := -1.0 if mirror else 1.0
	return {
		"x": lerpf(2.3, 30.15, t) * s,
		"y": lerpf(-1.05, 0.95, t),
		"le": lerpf(-6.8, 7.4, t),
		"te": lerpf(5.4, 10.0, t),
		"th": lerpf(0.48, 0.13, t),
	}

func _main_hinge(t: float, cf: float, mirror: bool) -> Vector3:
	var st := _main_station(t, mirror)
	return Vector3(st.x, st.y, lerpf(st.le, st.te, cf))

func _main_behind(t: float, cf: float) -> float:
	var st := _main_station(t, false)
	return (st.te - st.le) * (1.0 - cf)

func _aft_of(hinge: Vector3) -> Vector3:
	# 机翼后掠时，垂直于铰链、指向机尾（+Z）的方向
	if absf(hinge.x) < 0.001:
		return Vector3.BACK
	return Vector3(-signf(hinge.x) * hinge.z, 0.0, absf(hinge.x)).normalized()

func _wing_axis(hr: Vector3, ht: Vector3, mirror: bool) -> Vector3:
	# 统一符号：正旋转一律 = 后缘下偏。右翼展向为 -X，需翻转轴向。
	var h := ht - hr
	return (-h if mirror else h).normalized()

func _ctrl_surface(hr: Vector3, ht: Vector3, cr: float, ct: float,
		thr: float, tht: float, mat: Material, axis: Vector3,
		nodes: Array, axes: Array) -> Node3D:
	# 以铰链线中点为原点建网格，节点绕同一条铰链线旋转。
	# 网格比所在翼面略厚并向后收薄， neutralize 时也读得出独立舵面的轮廓。
	var center := (hr + ht) * 0.5
	var aft := _aft_of(ht - hr)
	var a := hr - center + Vector3.UP * (thr + 0.045)
	var b := hr - center - Vector3.UP * (thr + 0.045)
	var c := ht - center + Vector3.UP * (tht + 0.045)
	var d := ht - center - Vector3.UP * (tht + 0.045)
	var a2 := a + aft * cr - Vector3.UP * (thr * 0.55)
	var b2 := b + aft * cr + Vector3.UP * (thr * 0.55)
	var c2 := c + aft * ct - Vector3.UP * (tht * 0.55)
	var d2 := d + aft * ct + Vector3.UP * (tht * 0.55)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_quad(st, a, c, c2, a2, Vector3.UP)
	_quad(st, b, b2, d2, d, Vector3.DOWN)
	_quad(st, a2, c2, d2, b2, aft)
	_quad(st, a, b, d, c, -aft)
	var cap := aft.cross(Vector3.UP).normalized()
	_quad(st, a, a2, b2, b, -cap)
	_quad(st, c, d, d2, c2, cap)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	var node := Node3D.new()
	node.position = center
	node.add_child(mi)
	add_child(node)
	nodes.append(node)
	axes.append(axis.normalized())
	return node

func _wing_details() -> void:
	var root := Vector3(2.3, -1.05, 0.0)
	for side in [-1.0, 1.0]:
		# 翼根过渡整流罩：半埋入机身的泪滴体，柔化机翼/机身直角
		var fair := Node3D.new()
		fair.position = Vector3(side * 2.85, -0.85, -1.2)
		fair.scale = Vector3(1.0, 0.78, 1.0)
		add_child(fair)
		_lathe([Vector2(-8.0, 0.05), Vector2(-6.5, 0.75), Vector2(-3.5, 1.55),
			Vector2(-0.5, 1.85), Vector2(2.2, 1.5), Vector2(4.6, 0.8), Vector2(5.6, 0.05)],
			20, m_wing, fair)
		# 发动机挂架与机翼连接处的整流鼓包
		var pf := MeshInstance3D.new()
		var ps := SphereMesh.new()
		ps.radius = 1.0
		ps.height = 2.0
		ps.radial_segments = 12
		pf.mesh = ps
		pf.position = Vector3(side * 9.0, -0.95, -4.6)
		pf.scale = Vector3(1.15, 0.5, 4.0)
		pf.material_override = m_wing
		add_child(pf)
		# 翼尖小翼（外倾）
		var wl := Node3D.new()
		wl.position = Vector3(side * 30.1, 1.80, 8.9)
		wl.rotation.z = -side * 0.20
		wl.rotation.x = 0.18
		add_child(wl)
		_box(Vector3(0.13, 2.5, 2.4), Vector3.ZERO, m_livery, wl)
		_box(Vector3(0.19, 0.35, 3.2), Vector3(0, 1.35, 0), m_ti, wl)
		# 上表面检修面板线（小块矩形接缝）
		for t in [0.18, 0.33, 0.47, 0.58]:
			for cf in [0.27, 0.46]:
				_wing_mark(root, -6.8, 5.4, 30.15, 0.95, 7.4, 10.0, 0.48, 0.13,
					side < 0.0, t - 0.032, t + 0.032, cf, cf + 0.085, m_seam_wing, true)

func _build_wings() -> void:
	_wing()
	_wing(Vector3(2.3, -1.05, 0), -6.8, 5.4, 30.15, 0.95, 7.4, 10.0, 0.48, 0.13, true)
	_wing(Vector3(0.85, 0.55, 0), 23.0, 29.2, 9.85, 1.35, 26.8, 29.9, 0.26, 0.10)
	_wing(Vector3(0.85, 0.55, 0), 23.0, 29.2, 9.85, 1.35, 26.8, 29.9, 0.26, 0.10, true)
	# 主翼襟翼 / 缝翼 / 副翼缝隙标记
	_main_wing_marks(false)
	_main_wing_marks(true)
	# ---- 独立可动舵面：襟翼(内侧) / 副翼(外侧) / 地面扰流板 ----
	for mirror in [false, true]:
		var fr := _main_hinge(0.07, 0.68, mirror)
		var ft := _main_hinge(0.66, 0.68, mirror)
		_ctrl_surface(fr, ft, _main_behind(0.07, 0.68), _main_behind(0.66, 0.68),
			_main_station(0.07, mirror).th, _main_station(0.66, mirror).th,
			m_ctrl, _wing_axis(fr, ft, mirror), flap_nodes, flap_axes)
		var ar := _main_hinge(0.72, 0.70, mirror)
		var at := _main_hinge(0.965, 0.70, mirror)
		_ctrl_surface(ar, at, _main_behind(0.72, 0.70), _main_behind(0.965, 0.70),
			_main_station(0.72, mirror).th, _main_station(0.965, mirror).th,
			m_ctrl, _wing_axis(ar, at, mirror), ail_nodes, ail_axes)
		ail_signs.append(-1.0 if mirror else 1.0)
		var sr := _main_hinge(0.30, 0.50, mirror)
		var stp := _main_hinge(0.64, 0.50, mirror)
		_ctrl_surface(sr, stp, _main_behind(0.30, 0.50) * 0.30, _main_behind(0.64, 0.50) * 0.30,
			_main_station(0.30, mirror).th + 0.03, _main_station(0.64, mirror).th + 0.03,
			m_spoiler, _wing_axis(sr, stp, mirror), spoiler_nodes, spoiler_axes)
	# ---- 升降舵：左右水平尾翼各一片 ----
	for mirror in [false, true]:
		var s := -1.0 if mirror else 1.0
		var t0 := 0.05
		var t1 := 0.97
		var le0 := lerpf(23.0, 26.8, t0)
		var te0 := lerpf(29.2, 29.9, t0)
		var le1 := lerpf(23.0, 26.8, t1)
		var te1 := lerpf(29.2, 29.9, t1)
		var er := Vector3(lerpf(0.85, 9.85, t0) * s, lerpf(0.55, 1.35, t0), lerpf(le0, te0, 0.70))
		var et := Vector3(lerpf(0.85, 9.85, t1) * s, lerpf(0.55, 1.35, t1), lerpf(le0, te0, 0.70))
		_ctrl_surface(er, et, (te0 - le0) * 0.30, (te1 - le1) * 0.30,
			lerpf(0.26, 0.10, t0), lerpf(0.26, 0.10, t1),
			m_ctrl, _wing_axis(er, et, mirror), elev_nodes, elev_axes)
	# ---- 方向舵：垂尾后缘（与垂尾同涂装，比垂尾略薄，不再是一条浅灰厚板）----
	var rh := Vector3(0.0, 2.0, 30.4)
	var rt := Vector3(0.0, 11.3, 29.9)
	_ctrl_surface(rh, rt, 1.3, 1.0, 0.17, 0.09, m_livery, (rt - rh).normalized(), rudder_nodes, rudder_axes)
	# ---- 翼根整流罩 / 挂架整流 / 翼尖小翼 / 检修面板 ----
	_wing_details()
	# 垂尾（薄翼型：真实垂尾最大厚度约 0.45 m，旧版 0.6 m 的外观像一块厚木板）
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v := [Vector3(0, 1.6, 20.8), Vector3(0, 1.6, 31.2), Vector3(0, 11.9, 30.2), Vector3(0, 11.9, 26.9)]
	var fth := 0.19
	_quad(st, v[0] + Vector3(-fth, 0, 0), v[1] + Vector3(-fth, 0, 0), v[2] + Vector3(-fth, 0, 0), v[3] + Vector3(-fth, 0, 0), Vector3.LEFT)
	_quad(st, v[0] + Vector3(fth, 0, 0), v[3] + Vector3(fth, 0, 0), v[2] + Vector3(fth, 0, 0), v[1] + Vector3(fth, 0, 0), Vector3.RIGHT)
	_quad(st, v[3] + Vector3(-fth, 0, 0), v[2] + Vector3(-fth, 0, 0), v[2] + Vector3(fth, 0, 0), v[3] + Vector3(fth, 0, 0), Vector3.UP)
	_quad(st, v[0] + Vector3(-fth, 0, 0), v[0] + Vector3(fth, 0, 0), v[1] + Vector3(fth, 0, 0), v[1] + Vector3(-fth, 0, 0), Vector3.DOWN)
	_quad(st, v[0] + Vector3(-fth, 0, 0), v[3] + Vector3(-fth, 0, 0), v[3] + Vector3(fth, 0, 0), v[0] + Vector3(fth, 0, 0), Vector3.FORWARD)
	_quad(st, v[1] + Vector3(-fth, 0, 0), v[1] + Vector3(fth, 0, 0), v[2] + Vector3(fth, 0, 0), v[2] + Vector3(-fth, 0, 0), Vector3.BACK)
	var fin := MeshInstance3D.new()
	fin.mesh = st.commit()
	fin.material_override = m_livery
	add_child(fin)
	# 垂尾涂装：南航红棉标志（官方 logo 红色部分 + 白色描边），两侧镜像
	var logo_mat := StandardMaterial3D.new()
	logo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	logo_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	logo_mat.roughness = 0.38
	logo_mat.metallic = 0.08
	if ResourceLoader.exists("res://assets/csn_tail_logo.png"):
		var lt: Texture2D = load("res://assets/csn_tail_logo.png")
		logo_mat.albedo_texture = lt
		# 不加自发光：红色会被冲成粉色；靠贴图本身的高饱和度即可
	for sx in [-1.0, 1.0]:
		var ld := SurfaceTool.new()
		ld.begin(Mesh.PRIMITIVE_TRIANGLES)
		var xo: float = sx * (fth + 0.012)
		var p00 := Vector3(xo, 4.8, 27.7)
		var p10 := Vector3(xo, 9.6, 28.5)
		var p11 := Vector3(xo, 9.6, 30.1)
		var p01 := Vector3(xo, 4.8, 30.5)
		# UV 按"从该侧看向机翼面时右手在前缘"摆放（Godot UV 原点左上）
		var uvs := [Vector2(1, 1), Vector2(1, 0), Vector2(0, 0), Vector2(0, 1)] if sx > 0.0 else [Vector2(0, 1), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)]
		var pts := [p00, p10, p11, p01]
		var order := [0, 1, 2, 0, 2, 3] if sx > 0.0 else [0, 2, 1, 0, 3, 2]
		var nn := Vector3(sx, 0, 0)
		for idx in order:
			ld.set_normal(nn)
			ld.set_uv(uvs[idx])
			ld.add_vertex(pts[idx])
		var lmi := MeshInstance3D.new()
		lmi.mesh = ld.commit()
		lmi.material_override = logo_mat
		lmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(lmi)

func _build_engines() -> void:
	for side in [-1, 1]:
		var eng := Node3D.new()
		eng.position = Vector3(side * 9.0, -2.2, -4.6)
		add_child(eng)
		_lathe([Vector2(-3.1, 1.28), Vector2(-3.15, 1.40), Vector2(-2.95, 1.47), Vector2(-2.0, 1.47), Vector2(1.4, 1.18), Vector2(2.1, 0.95), Vector2(2.1, 0.84), Vector2(1.4, 1.05), Vector2(-2.0, 1.34), Vector2(-2.9, 1.34), Vector2(-3.1, 1.28)], 40, m_white, eng)
		# 进气口金属唇边
		_lathe([Vector2(-3.25, 1.26), Vector2(-3.20, 1.39), Vector2(-3.12, 1.46), Vector2(-3.00, 1.51), Vector2(-2.85, 1.51), Vector2(-2.82, 1.43), Vector2(-2.95, 1.39), Vector2(-3.18, 1.30)], 40, m_ti, eng)
		# 整流罩涂装条纹
		_lathe([Vector2(-2.55, 1.485), Vector2(-2.18, 1.485)], 40, m_livery, eng)
		_lathe([Vector2(-2.15, 1.485), Vector2(-2.05, 1.48)], 40, m_stripe, eng)
		# 排气口锥体
		var plug := MeshInstance3D.new()
		var pm := CylinderMesh.new()
		pm.top_radius = 0.28
		pm.bottom_radius = 0.82
		pm.height = 1.7
		pm.radial_segments = 24
		plug.mesh = pm
		plug.rotation.x = PI / 2.0
		plug.position = Vector3(0, 0, 2.55)
		plug.material_override = m_exhaust
		eng.add_child(plug)
		_box(Vector3(0.45, 1.9, 4.2), Vector3(0, 1.85, 0.4), m_wing, eng)
		var fan := Node3D.new()
		fan.position.z = -2.55
		eng.add_child(fan)
		fans.append(fan)
		var disk := MeshInstance3D.new()
		var dm := CylinderMesh.new()
		dm.top_radius = 1.28
		dm.bottom_radius = 1.28
		dm.height = 0.1
		dm.radial_segments = 32
		disk.mesh = dm
		disk.rotation.x = PI / 2
		disk.material_override = m_dark
		fan.add_child(disk)
		# 22 叶片 MultiMesh
		var blade := BoxMesh.new()
		blade.size = Vector3(0.14, 0.98, 0.05)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = blade
		mm.instance_count = 22
		for i in 22:
			var basis := Basis(Vector3.UP, 0.5)
			basis = Basis(Vector3.FORWARD, i * TAU / 22) * basis
			mm.set_instance_transform(i, Transform3D(basis, Basis(Vector3.FORWARD, i * TAU / 22) * Vector3(0, 0.74, 0)))
		var inst := MultiMeshInstance3D.new()
		inst.multimesh = mm
		inst.material_override = m_ti
		fan.add_child(inst)
		var spinner := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0
		cone.bottom_radius = 0.30
		cone.height = 0.85
		cone.radial_segments = 20
		spinner.mesh = cone
		spinner.rotation.x = -PI / 2
		spinner.position.z = -0.55
		spinner.material_override = m_ti
		fan.add_child(spinner)

func _build_gear() -> void:
	gear = Node3D.new()
	add_child(gear)
	var wheel_mat := m_rubber
	for spec in [[0.0, -22.6, false], [-4.5, 1.8, true], [4.5, 1.8, true]]:
		var x: float = spec[0]
		var z: float = spec[1]
		var strut := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.16
		cm.bottom_radius = 0.16
		cm.height = 2.2
		cm.radial_segments = 8
		strut.mesh = cm
		strut.position = Vector3(x, -3.3, z)
		strut.material_override = m_ti
		gear.add_child(strut)
		var offsets: Array = [-0.75, 0.75] if spec[2] else [0.0]
		for dx in offsets:
			var hub := Node3D.new()
			hub.position = Vector3(x + dx, -4.35, z)
			gear.add_child(hub)
			wheels.append(hub)
			var w := MeshInstance3D.new()
			var wm := CylinderMesh.new()
			wm.top_radius = 0.72
			wm.bottom_radius = 0.72
			wm.height = 0.55
			wm.radial_segments = 14
			w.mesh = wm
			w.rotation.z = PI / 2
			w.material_override = wheel_mat
			hub.add_child(w)
			# 金属轮毂（轮胎保持哑光，轮毂略带反光）
			var hr := MeshInstance3D.new()
			var hm := CylinderMesh.new()
			hm.top_radius = 0.42
			hm.bottom_radius = 0.42
			hm.height = 0.58
			hm.radial_segments = 12
			hr.mesh = hm
			hr.rotation.z = PI / 2
			hr.material_override = m_ti
			hub.add_child(hr)

func _build_lights() -> void:
	var nav_specs := [
		[Vector3(-32.35, 1.95, 12.85), Color(1, 0.16, 0.10)],
		[Vector3(32.35, 1.95, 12.85), Color(0.12, 1, 0.30)],
		[Vector3(0.0, 2.25, 38.25), Color.WHITE],
	] if has_hd_aircraft else [
		[Vector3(-30.1, 0.9, 9.9), Color(1, 0.19, 0.13)],
		[Vector3(30.1, 0.9, 9.9), Color(0.13, 1, 0.31)],
		[Vector3(0, 1.4, 31.6), Color.WHITE],
	]
	for spec in nav_specs:
		var l := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.065
		sm.height = 0.13
		sm.radial_segments = 12
		sm.rings = 6
		l.mesh = sm
		l.position = spec[0]
		var mat := StandardMaterial3D.new()
		mat.albedo_color = spec[1]
		mat.emission_enabled = true
		mat.emission = spec[1]
		mat.emission_energy_multiplier = 3.2
		l.material_override = mat
		visual_root.add_child(l)
	var b := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.07
	sm.height = 0.14
	sm.radial_segments = 12
	sm.rings = 6
	b.mesh = sm
	b.position = Vector3(0, 3.76, -5.0) if has_hd_aircraft else Vector3(0, 2.95, -2)
	beacon_mat = StandardMaterial3D.new()
	beacon_mat.albedo_color = Color(1, 0.1, 0.1)
	beacon_mat.emission_enabled = true
	beacon_mat.emission = Color(1, 0.1, 0.1)
	b.material_override = beacon_mat
	visual_root.add_child(b)
	# 双闪翼尖频闪灯 + 机尾频闪灯
	var strobe_pts := [
		Vector3(-32.42, 2.02, 13.05), Vector3(32.42, 2.02, 13.05), Vector3(0.0, 2.30, 38.38)
	] if has_hd_aircraft else [
		Vector3(-30.2, 1.0, 10.1), Vector3(30.2, 1.0, 10.1), Vector3(0.0, 1.45, 31.8)
	]
	for spos in strobe_pts:
		var st_l := MeshInstance3D.new()
		var ssm := SphereMesh.new()
		ssm.radius = 0.055
		ssm.height = 0.11
		ssm.radial_segments = 12
		ssm.rings = 6
		st_l.mesh = ssm
		st_l.position = spos
		var smat := StandardMaterial3D.new()
		smat.albedo_color = Color(0.95, 0.98, 1.0)
		smat.emission_enabled = true
		smat.emission = Color(0.95, 0.98, 1.0)
		smat.emission_energy_multiplier = 0.0
		st_l.material_override = smat
		strobe_mats.append(smat)
		visual_root.add_child(st_l)
	# 机头/翼根着陆大灯（舱内 LDG LTS 开关可实时控制）
	landing_spot = SpotLight3D.new()
	landing_spot.position = Vector3(0.0, -2.5, -29.0)
	landing_spot.rotation_degrees = Vector3(-6.0, 0.0, 0.0)
	landing_spot.light_color = Color(1.0, 0.96, 0.86)
	landing_spot.light_energy = 8.0
	landing_spot.spot_range = 240.0
	landing_spot.spot_angle = 26.0
	landing_spot.shadow_enabled = false
	landing_spot.light_cull_mask = 1
	visual_root.add_child(landing_spot)

func _smoke_sprite_texture() -> ImageTexture:
	# 生成高质感柔边薄雾烟团贴图（高斯径向衰减 × 3 层 Simplex 烟丝纹理，彻底淘汰白色硬圆球）
	const N := 128
	var n1 := FastNoiseLite.new()
	n1.seed = 77300
	n1.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n1.fractal_octaves = 4
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	for py in N:
		var v := (float(py) / float(N - 1) - 0.5) * 2.0
		for px in N:
			var u := (float(px) / float(N - 1) - 0.5) * 2.0
			var r2 := u * u + v * v
			var rad := exp(-r2 * 4.2) * (1.0 - smoothstep(0.62, 1.0, sqrt(r2)))
			var wisp := 0.55 + 0.45 * (n1.get_noise_2d(float(px) * 0.055, float(py) * 0.055) * 0.5 + 0.5)
			var a := clampf(rad * wisp * 1.15, 0.0, 1.0)
			var sh := 0.88 + 0.12 * wisp
			img.set_pixel(px, py, Color(sh, sh, minf(1.0, sh * 1.02), a))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _build_fx() -> void:
	# 柔和透明广告牌烟雾材质（顶点淡入淡出曲线 + 柔和烟丝纹理）
	var smoke_tex := _smoke_sprite_texture()
	var puff_quad := QuadMesh.new()
	puff_quad.size = Vector2(2.2, 2.2)
	var puff_mat := StandardMaterial3D.new()
	puff_mat.albedo_texture = smoke_tex
	puff_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	puff_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	puff_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	puff_mat.vertex_color_use_as_albedo = true
	puff_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	puff_mat.no_depth_test = false
	puff_quad.material = puff_mat

	# 烟雾淡入淡出与缓慢膨胀曲线（接地瞬间薄雾扩散消散，绝不是实心白球）
	var grad := Gradient.new()
	grad.set_color(0, Color(0.92, 0.93, 0.95, 0.0))
	grad.add_point(0.14, Color(0.88, 0.90, 0.92, 0.36))
	grad.add_point(0.55, Color(0.86, 0.88, 0.90, 0.18))
	grad.set_color(grad.get_point_count() - 1, Color(0.85, 0.87, 0.90, 0.0))
	var grad_tex := GradientTexture1D.new()
	grad_tex.gradient = grad

	var sc_curve := Curve.new()
	sc_curve.add_point(Vector2(0.0, 0.55))
	sc_curve.add_point(Vector2(0.4, 1.45))
	sc_curve.add_point(Vector2(1.0, 2.60))
	var sc_tex := CurveTexture.new()
	sc_tex.curve = sc_curve

	# 1. 左右 6 轮主起落架接地轮胎薄烟（仅真实接地瞬间触发，起飞绝不喷假烟！）
	tire_smoke_nodes.clear()
	for side in [-1.0, 1.0]:
		var ts := GPUParticles3D.new()
		ts.position = Vector3(side * 5.6, -5.05, 1.0)
		ts.amount = 18
		ts.lifetime = 1.45
		ts.one_shot = true
		ts.explosiveness = 0.72
		ts.emitting = false
		var sm_proc := ParticleProcessMaterial.new()
		sm_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		sm_proc.emission_box_extents = Vector3(0.65, 0.12, 1.4)
		sm_proc.direction = Vector3(side * 0.15, 0.22, 1.0)
		sm_proc.spread = 22.0
		sm_proc.initial_velocity_min = 4.0
		sm_proc.initial_velocity_max = 11.0
		sm_proc.gravity = Vector3(0.0, 0.55, 0.0)
		sm_proc.damping_min = 3.5
		sm_proc.damping_max = 6.0
		sm_proc.angle_min = -180.0
		sm_proc.angle_max = 180.0
		sm_proc.scale_curve = sc_tex
		sm_proc.color_ramp = grad_tex
		ts.process_material = sm_proc
		ts.draw_pass_1 = puff_quad
		visual_root.add_child(ts)
		tire_smoke_nodes.append(ts)
	tire_smoke = tire_smoke_nodes[0]

	# 2. 高空巡航冷凝尾迹（仅在 > 6200 m 真实低温高空生成柔和薄雾尾迹，彻底取消起飞假白球！）
	var ct_grad := Gradient.new()
	ct_grad.set_color(0, Color(0.96, 0.98, 1.0, 0.0))
	ct_grad.add_point(0.18, Color(0.96, 0.98, 1.0, 0.24))
	ct_grad.set_color(ct_grad.get_point_count() - 1, Color(0.95, 0.97, 1.0, 0.0))
	var ct_grad_tex := GradientTexture1D.new()
	ct_grad_tex.gradient = ct_grad
	for side in [-1.0, 1.0]:
		var ct := GPUParticles3D.new()
		ct.position = Vector3(side * 9.9, -2.5, 4.8) if has_hd_aircraft else Vector3(side * 9.0, -2.2, 2.2)
		ct.amount = 36
		ct.lifetime = 3.2
		ct.emitting = false
		var cp := ParticleProcessMaterial.new()
		cp.direction = Vector3(0.0, 0.0, 1.0)
		cp.spread = 2.5
		cp.initial_velocity_min = 6.0
		cp.initial_velocity_max = 10.0
		cp.gravity = Vector3(0.0, 0.0, 0.0)
		cp.angle_min = -180.0
		cp.angle_max = 180.0
		cp.scale_curve = sc_tex
		cp.color_ramp = ct_grad_tex
		ct.process_material = cp
		ct.draw_pass_1 = puff_quad
		visual_root.add_child(ct)
		contrail_nodes.append(ct)

func _build_cockpit() -> void:
	# 真实 777 飞行甲板：FlightGear 777 开源座舱模型（AC3D → OBJ，见 cockpit/）直接加载进机体局部坐标：
	# 风挡框架 / 遮光罩 / MCP 自动飞行面板 / EFIS 控制面板 / 中央操纵台 / 顶板 / 侧壁 / 驾驶盘 / 座椅
	# 全部是真实比例与真实贴图的 3D 几何，取代旧版几块纯黑方盒。
	var cockpit := Node3D.new()
	cockpit.name = "Cockpit"
	cockpit.visible = false   # 仅在座舱视角可见：彻底杜绝穿模，同时为外部视角省下 7.6 万面渲染！
	cockpit_root = cockpit
	visual_root.add_child(cockpit)
	var info: Dictionary = {}
	var jf := FileAccess.open("res://cockpit/cockpit_materials.json", FileAccess.READ)
	if jf != null:
		var parsed = JSON.parse_string(jf.get_as_text())
		if parsed is Dictionary:
			info = parsed
	var cm := load("res://cockpit/cockpit.obj") as ArrayMesh
	if cm != null:
		_apply_cockpit_materials(cm, info)
		var fd := MeshInstance3D.new()
		fd.name = "FlightDeck"
		fd.mesh = cm
		fd.position = CKPT_ORIGIN
		fd.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		fd.extra_cull_margin = 4.0
		fd.layers = 2   # 座舱专用渲染层：与外部世界的灯光分离，舱内明暗可独立调校
		cockpit.add_child(fd)
	# ---- 五块真实尺寸的显示器（约 8 英寸级，222 mm 方形边框）：PFD×2、ND×2、上 EICAS ----
	# 三个 SubViewport 实时渲染：PFD / ND 各复制到左右两块屏，ENG 显示在中央上 EICAS
	var mats := {}
	for spec in [["PFD", 0], ["ND", 1], ["ENG", 2]]:
		var mode: String = spec[0]
		var vp := SubViewport.new()
		vp.size = Vector2i(512, 352)
		vp.disable_3d = true
		vp.use_hdr_2d = false
		vp.msaa_2d = Viewport.MSAA_DISABLED
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		screen_vps.append(vp)
		var scr := Control.new()
		scr.set_script(load("res://screens.gd"))
		scr.plane = self
		scr.mode = mode
		scr.size = Vector2(512, 352)
		vp.add_child(scr)
		add_child(vp)
		screens.append(scr)
		var dmat := StandardMaterial3D.new()
		dmat.shading_mode = StandardMaterial3D.SHADING_MODE_UNSHADED
		dmat.albedo_texture = vp.get_texture()
		dmat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		mats[mode] = dmat
	var black := StandardMaterial3D.new()
	black.shading_mode = StandardMaterial3D.SHADING_MODE_UNSHADED
	black.albedo_color = Color(0.012, 0.014, 0.016)
	var slots := [
		["PFD", Vector3(-0.539, 0.384, -1.84)],
		["ND", Vector3(-0.314, 0.384, -1.84)],
		["ENG", Vector3(0.017, 0.383, -1.84)],
		["ND", Vector3(0.346, 0.384, -1.84)],
		["PFD", Vector3(0.572, 0.384, -1.84)],
	]
	for slot in slots:
		var mode2: String = slot[0]
		var holder := Node3D.new()
		holder.position = CKPT_ORIGIN + slot[1]
		holder.rotation.x = deg_to_rad(-10.0)   # 与 FG 面板 pitch -10° 一致
		cockpit.add_child(holder)
		var bq := MeshInstance3D.new()
		var bqm := QuadMesh.new()
		bqm.size = Vector2(0.199, 0.188)
		bq.mesh = bqm
		bq.position = Vector3(0, 0.004, 0.0025)
		bq.material_override = black
		bq.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bq.layers = 2
		holder.add_child(bq)
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(0.197, 0.197 * 352.0 / 512.0)
		q.mesh = qm
		q.position = Vector3(0, 0.004, 0.0040)
		q.material_override = mats[mode2]
		q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		q.layers = 2
		holder.add_child(q)
	# ---- 座舱专用照明（仅作用于第 2 层）----
	# ① 透过前风挡照进来的日光：从前上方斜射，面板/遮光罩/顶板有明暗层次而不是一片死白
	var ck_sun := DirectionalLight3D.new()
	ck_sun.rotation_degrees = Vector3(-40, 172, 0)
	ck_sun.light_energy = 0.65
	ck_sun.light_color = Color(1.0, 0.95, 0.86)
	ck_sun.shadow_enabled = false
	ck_sun.light_cull_mask = 2
	cockpit.add_child(ck_sun)
	# ② 轻量级座舱漫反射逆向补光（以 1 盏无阴影 DirectionalLight3D 取代原 2 盏高开销逐像素 OmniLight3D，
	#    在 7.9 万面座舱模型上消除全部点光源聚类着色开销，同时保持面板与侧壁柔和层次！）
	var ck_bounce := DirectionalLight3D.new()
	ck_bounce.rotation_degrees = Vector3(38, -28, 0)
	ck_bounce.light_energy = 0.34
	ck_bounce.light_color = Color(0.84, 0.90, 0.98)
	ck_bounce.shadow_enabled = false
	ck_bounce.light_cull_mask = 2
	cockpit.add_child(ck_bounce)

	# ---- 精致等比例侧杆（缩小至真实手握尺度 ~15 cm 高，收进左右扶手侧台，彻底不挡前风挡）----
	var stick_mat := _mat(Color(0.16, 0.17, 0.19), 0.55, 0.12)
	var boot_mat := _mat(Color(0.08, 0.085, 0.095), 0.85, 0.02)
	var stick_grp: Array = []
	for sgn in [-1.0, 1.0]:
		var pivot := Node3D.new()
		pivot.position = CKPT_ORIGIN + Vector3(sgn * 0.92, 0.15, -1.30)
		cockpit.add_child(pivot)
		# 防尘胶套底座
		var boot := MeshInstance3D.new()
		var bm2 := CylinderMesh.new()
		bm2.top_radius = 0.018
		bm2.bottom_radius = 0.042
		bm2.height = 0.048
		bm2.radial_segments = 12
		boot.mesh = bm2
		boot.position = Vector3(0, 0.022, 0.0)
		boot.material_override = boot_mat
		pivot.add_child(boot)
		# 细长金属杆身
		var col2 := MeshInstance3D.new()
		var cm2 := CylinderMesh.new()
		cm2.top_radius = 0.009
		cm2.bottom_radius = 0.013
		cm2.height = 0.095
		cm2.radial_segments = 10
		col2.mesh = cm2
		col2.position = Vector3(0, 0.072, -0.012)
		col2.rotation.x = -0.18
		col2.material_override = _mat(Color(0.45, 0.48, 0.52), 0.35, 0.65)
		pivot.add_child(col2)
		# 人体工学细握把
		var grip := MeshInstance3D.new()
		var gm2 := CapsuleMesh.new()
		gm2.radius = 0.016
		gm2.height = 0.085
		gm2.radial_segments = 12
		grip.mesh = gm2
		grip.position = Vector3(0, 0.132, -0.024)
		grip.rotation.x = -0.18
		grip.material_override = stick_mat
		pivot.add_child(grip)
		# 顶部红色 A/P 断开拇指键
		var btn := MeshInstance3D.new()
		var bsm := SphereMesh.new()
		bsm.radius = 0.0075
		bsm.height = 0.015
		bsm.radial_segments = 10
		btn.mesh = bsm
		btn.position = Vector3(-sgn * 0.009, 0.165, -0.032)
		btn.material_override = _mat(Color(0.82, 0.10, 0.10), 0.38, 0.1)
		pivot.add_child(btn)
		for ch in pivot.get_children():
			if ch is GeometryInstance3D:
				ch.layers = 2
				ch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		stick_grp.append(pivot)
	stick_l = stick_grp[0]
	stick_r = stick_grp[1]

	# ---- 可交互 3D 座舱按钮 / 开关 / 手柄（精准对齐 777 MCP、起落架面板、操纵台、顶板）----
	_build_cockpit_buttons(cockpit)

func _build_cockpit_sfx() -> void:
	for pair in [
		["click", "res://assets/audio/switch_click.wav", -6.0, 1.0],
		["lever", "res://assets/audio/lever_clunk.wav", -4.0, 1.0],
		["ap",    "res://assets/audio/ap_click.wav",     -8.0, 1.0],
		["gear",  "res://assets/audio/flaps_motor.wav",  -8.0, 0.72],
	]:
		var ap := AudioStreamPlayer.new()
		ap.bus = "Master"
		ap.volume_db = float(pair[2])
		ap.pitch_scale = float(pair[3])
		if ResourceLoader.exists(pair[1]):
			var res := ResourceLoader.load(pair[1])
			if res is AudioStreamWAV:
				var w := (res as AudioStreamWAV).duplicate() as AudioStreamWAV
				w.loop_mode = AudioStreamWAV.LOOP_DISABLED
				ap.stream = w
		add_child(ap)
		if pair[0] == "click":
			_click_snd = ap
		elif pair[0] == "lever":
			_lever_snd = ap
		elif pair[0] == "ap":
			_ap_snd = ap
		else:
			_gear_snd = ap

func _build_cockpit_buttons(cockpit: Node3D) -> void:
	cockpit_ctrls.clear()
	# 规格：[id, 中文名称, cockpit局部坐标(相对CKPT_ORIGIN), 命中半径m, LED尺寸Vector3, 样式("mcp"/"lever"/"oh"/"warn")]
	var specs := [
		["ap_engage",  "ctl_ap",    Vector3(-0.141, 0.542, -1.808), 0.034, Vector3(0.018, 0.004, 0.004), "mcp"],
		["ap_diseng",  "ctl_apoff",  Vector3(-0.103, 0.536, -1.806), 0.034, Vector3(0.032, 0.004, 0.004), "warn"],
		["hdg_hold",   "ctl_hdg",    Vector3(-0.062, 0.542, -1.808), 0.034, Vector3(0.018, 0.004, 0.004), "mcp"],
		["alt_hold",   "ctl_alt",    Vector3( 0.082, 0.542, -1.808), 0.034, Vector3(0.018, 0.004, 0.004), "mcp"],
		["toga_btn",   "ctl_toga",       Vector3(-0.232, 0.569, -1.812), 0.034, Vector3(0.018, 0.004, 0.004), "mcp"],
		["at_idle",    "ctl_at",      Vector3(-0.232, 0.542, -1.808), 0.034, Vector3(0.018, 0.004, 0.004), "mcp"],
		["thr_up",     "ctl_spdplus",       Vector3(-0.174, 0.544, -1.809), 0.026, Vector3(0.012, 0.004, 0.004), "mcp"],
		["thr_dn",     "ctl_spdminus",       Vector3(-0.200, 0.544, -1.809), 0.026, Vector3(0.012, 0.004, 0.004), "mcp"],
		["gear_lever", "ctl_gear",      Vector3( 0.155, 0.405, -1.800), 0.055, Vector3(0.024, 0.006, 0.006), "lever"],
		["autobrake",  "ctl_brake",       Vector3( 0.168, 0.265, -1.788), 0.042, Vector3(0.020, 0.005, 0.005), "mcp"],
		["flap_lever", "ctl_flaps",       Vector3( 0.160, 0.167, -1.455), 0.055, Vector3(0.022, 0.005, 0.005), "lever"],
		["spdbrk",     "ctl_spd",    Vector3(-0.064, 0.188, -1.430), 0.055, Vector3(0.022, 0.005, 0.005), "lever"],
		["reverser",   "ctl_rev",       Vector3( 0.046, 0.188, -1.320), 0.065, Vector3(0.028, 0.005, 0.005), "lever"],
		["ldg_lights", "ctl_ldg",     Vector3( 0.063, 1.023, -1.608), 0.055, Vector3(0.020, 0.005, 0.005), "oh"],
		["strobe_lts", "ctl_strobe",   Vector3( 0.029, 1.057, -1.558), 0.055, Vector3(0.020, 0.005, 0.005), "oh"],
		["time_mode",  "ctl_time", Vector3(-0.080, 1.040, -1.585), 0.055, Vector3(0.022, 0.005, 0.005), "oh"],
		["mstr_warn",  "ctl_warn", Vector3(-0.478, 0.602, -1.772), 0.042, Vector3(0.024, 0.010, 0.004), "warn"],
	]
	for sp in specs:
		var cid: String = sp[0]
		var clabel: String = Loc.t(String(sp[1])) if String(sp[1]).begins_with("ctl_") else String(sp[1])
		var cpos: Vector3 = CKPT_ORIGIN + sp[2]
		var crad: float = float(sp[3])
		var lsz: Vector3 = sp[4]
		var cmode: String = sp[5]
		# 发光状态 LED 指示条 + 悬停微亮提示框（位于第 2 层）
		var led := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = lsz
		led.mesh = lm
		led.position = cpos + Vector3(0.0, -0.006 if cmode == "mcp" else 0.018, 0.009)
		var lmat := StandardMaterial3D.new()
		lmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		lmat.albedo_color = Color(0.10, 0.14, 0.12)
		led.material_override = lmat
		led.layers = 2
		led.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cockpit.add_child(led)
		# 悬停高亮光圈（平时隐藏，瞄准/悬停时点亮）
		var ring := MeshInstance3D.new()
		var rm := BoxMesh.new()
		rm.size = Vector3(lsz.x + 0.012, maxf(0.018, lsz.y + 0.014), 0.003)
		ring.mesh = rm
		ring.position = cpos + Vector3(0.0, 0.0, 0.007)
		var rmat := StandardMaterial3D.new()
		rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		rmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		rmat.albedo_color = Color(0.32, 0.84, 1.0, 0.42)
		ring.material_override = rmat
		ring.layers = 2
		ring.visible = false
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cockpit.add_child(ring)
		cockpit_ctrls.append({
			"id": cid, "label": clabel, "local_pos": cpos, "radius": crad,
			"led_mat": lmat, "ring": ring, "mode": cmode
		})

func _pick_cockpit_control() -> Dictionary:
	if cam_mode != 1 or not is_instance_valid(camera) or not is_instance_valid(visual_root):
		return {}
	var vp := get_viewport()
	if vp == null:
		return {}
	var screen_pt := vp.get_mouse_position() if mouse_freed else (vp.get_visible_rect().size * 0.5)
	var ray_orig := camera.project_ray_origin(screen_pt)
	var ray_dir := camera.project_ray_normal(screen_pt)
	var vxf := visual_root.global_transform
	var best: Dictionary = {}
	var best_score := 999.0
	for c in cockpit_ctrls:
		var wp: Vector3 = vxf * (c["local_pos"] as Vector3)
		var to_p := wp - ray_orig
		var proj := to_p.dot(ray_dir)
		if proj < 0.10 or proj > 2.20:
			continue
		var perp := (to_p - ray_dir * proj).length()
		var rad: float = float(c["radius"])
		if perp < rad and perp < best_score:
			best_score = perp
			best = c
	return best

func _activate_cockpit_control(cid: String) -> void:
	if crashed:
		return
	var is_lever := cid in ["gear_lever", "flap_lever", "spdbrk", "reverser"]
	match cid:
		"ap_engage":
			ap_alt_only = false
			toggle_autopilot()
			if is_instance_valid(_ap_snd) and _ap_snd.stream != null:
				_ap_snd.play()
			return
		"ap_diseng":
			autopilot = false
			ap_hdg_hold = false
			ap_alt_only = false
			elev_cmd = 0.0
			if is_instance_valid(_ap_snd) and _ap_snd.stream != null:
				_ap_snd.play()
			return
		"hdg_hold":
			ap_hdg_hold = not ap_hdg_hold
			var fwd := -global_basis.z
			ap_hdg_target = atan2(fwd.x, -fwd.z)
		"alt_hold":
			if not on_ground:
				ap_alt_only = not ap_alt_only
				if ap_alt_only:
					autopilot = false
					ap_alt_hold = maxf(60.0, global_position.y - 12.0)
				else:
					elev_cmd = 0.0
		"toga_btn":
			autopilot = false
			reverser = false
			thr = 1.0
		"at_idle":
			autopilot = false
			thr = 0.0
		"thr_up":
			autopilot = false
			reverser = false
			thr = clampf(thr + 0.12, 0.0, 1.0)
		"thr_dn":
			autopilot = false
			thr = clampf(thr - 0.12, 0.0, 1.0)
		"gear_lever":
			if not on_ground or not gear_down:
				gear_down = not gear_down
				if is_instance_valid(_gear_snd) and _gear_snd.stream != null:
					_gear_snd.play()
		"autobrake":
			brakes = not brakes
		"flap_lever":
			flaps_idx = (flaps_idx + 1) % FLAP_DEGS.size()
			flaps_deg = FLAP_DEGS[flaps_idx]
		"spdbrk":
			speedbrake = not speedbrake
		"reverser":
			if on_ground:
				reverser = not reverser
				if reverser:
					thr = 0.0
		"ldg_lights":
			ldg_lights_on = not ldg_lights_on
			if is_instance_valid(landing_spot):
				landing_spot.visible = ldg_lights_on
		"strobe_lts":
			strobe_lights_on = not strobe_lights_on
		"time_mode":
			if world != null:
				world.set_time_mode(world.time_mode + 1)
		"mstr_warn":
			muted = not muted
	var snd := _lever_snd if is_lever else _click_snd
	if is_instance_valid(snd) and snd.stream != null:
		snd.play()

func _control_state_text(cid: String) -> String:
	match cid:
		"ap_engage":  return "ON" if autopilot else "OFF"
		"ap_diseng":  return Loc.t("st_diseng")
		"hdg_hold":   return "ON" if ap_hdg_hold else "OFF"
		"alt_hold":   return "ON" if ap_alt_only else "OFF"
		"toga_btn":   return "TOGA" if thr > 0.95 else "%d%%" % roundi(thr * 100)
		"at_idle":    return "IDLE" if thr < 0.05 else "%d%%" % roundi(thr * 100)
		"thr_up":     return "%d%%" % roundi(thr * 100)
		"thr_dn":     return "%d%%" % roundi(thr * 100)
		"gear_lever": return "DOWN" if gear_down else "UP"
		"autobrake":  return "ON" if brakes else "OFF"
		"flap_lever": return "%d°" % roundi(flaps_deg)
		"spdbrk":     return "ARM/OUT" if speedbrake else "RET"
		"reverser":   return "REV" if reverser else "OFF"
		"ldg_lights": return "ON" if ldg_lights_on else "OFF"
		"strobe_lts": return "ON" if strobe_lights_on else "OFF"
		"time_mode":  return world.time_mode_name() if world != null else Loc.t("time_0")
		"mstr_warn":  return Loc.t("mute_on") if muted else Loc.t("mute_off")
	return ""

func _control_is_active(cid: String) -> bool:
	match cid:
		"ap_engage":  return autopilot
		"hdg_hold":   return ap_hdg_hold
		"alt_hold":   return ap_alt_only
		"toga_btn":   return thr > 0.95
		"at_idle":    return thr < 0.05
		"gear_lever": return gear_down
		"autobrake":  return brakes
		"flap_lever": return flaps_idx > 0
		"spdbrk":     return speedbrake or spoiler_norm > 0.2
		"reverser":   return reverser
		"ldg_lights": return ldg_lights_on
		"strobe_lts": return strobe_lights_on
		"time_mode":  return world != null and world.time_mode > 0
		"mstr_warn":  return absf(aoa) > 0.26 and not on_ground
	return false

func _update_cockpit_interaction() -> void:
	if cam_mode != 1:
		hovered_ctrl_id = ""
		hovered_ctrl_label = ""
		return
	var hit := _pick_cockpit_control()
	hovered_ctrl_id = String(hit.get("id", ""))
	if not hovered_ctrl_id.is_empty():
		hovered_ctrl_label = "%s [%s]" % [String(hit["label"]), _control_state_text(hovered_ctrl_id)]
	else:
		hovered_ctrl_label = ""
	for c in cockpit_ctrls:
		var cid: String = c["id"]
		var ring: MeshInstance3D = c["ring"]
		ring.visible = (cid == hovered_ctrl_id)
		var lmat: StandardMaterial3D = c["led_mat"]
		var on := _control_is_active(cid)
		if c["mode"] == "warn":
			lmat.albedo_color = Color(1.0, 0.24, 0.14) if on else Color(0.28, 0.10, 0.08)
		elif cid == "reverser" or cid == "spdbrk":
			lmat.albedo_color = Color(1.0, 0.72, 0.16) if on else Color(0.14, 0.13, 0.10)
		else:
			lmat.albedo_color = Color(0.20, 1.0, 0.45) if on else Color(0.10, 0.15, 0.12)

## 调整座舱 OBJ 的材质：由 AC3D 材质参数还原粗糙度 / 自发光 / 透明，全部双面渲染。
func _apply_cockpit_materials(mesh: ArrayMesh, info: Dictionary) -> void:
	for i in mesh.get_surface_count():
		var m = mesh.surface_get_material(i)
		if m == null or not (m is StandardMaterial3D):
			continue
		var sm: StandardMaterial3D = m
		var sname: String = mesh.surface_get_name(i)
		var inf: Dictionary = {}
		if info.has(sname):
			inf = info[sname]
		else:
			for k in info.keys():
				if String(k).begins_with(sname):
					inf = info[k]
					break
		var mat_key := String(sname).to_lower()
		if not inf.is_empty():
			var rgb: Array = inf.get("rgb", [0.7, 0.7, 0.7])
			if sm.albedo_texture == null:
				sm.albedo_color = Color(float(rgb[0]), float(rgb[1]), float(rgb[2]))
			else:
				# 贴图统一压暗并略偏冷：真实客舱内饰是中等明度的灰蓝色，而不是泛白的米色
				sm.albedo_color = Color(0.86, 0.80, 0.74)
			var shi: float = float(inf.get("shi", 0.0))
			sm.roughness = clampf(1.0 - shi / 110.0, 0.22, 0.95)
			sm.metallic = 0.0
			sm.metallic_specular = 0.32
			var emis: Array = inf.get("emis", [0, 0, 0])
			var emax: float = maxf(float(emis[0]), maxf(float(emis[1]), float(emis[2])))
			var glow_like := mat_key.contains("glow") or mat_key.contains("emit") or mat_key.contains("letter") or mat_key.contains("light")
			# 背光 / 自发光：贴图面压低发光能量（旧版把顶板整块照成白板），发光字与指示灯才给高能量
			if emax > 0.12 or glow_like:
				sm.emission_enabled = true
				if sm.albedo_texture != null:
					sm.emission = Color(1, 1, 1)
					sm.emission_texture = sm.albedo_texture
					if mat_key.contains("letter"):
						sm.emission_energy_multiplier = clampf(0.08 + emax * 0.07, 0.0, 0.24)
					elif glow_like:
						sm.emission_energy_multiplier = clampf(0.04 + emax * 0.06, 0.0, 0.16)
					else:
						sm.emission_energy_multiplier = clampf(0.05 + emax * 0.10, 0.0, 0.22)
				else:
					sm.emission = Color(float(rgb[0]), float(rgb[1]), float(rgb[2]))
					sm.emission_energy_multiplier = clampf(emax, 0.0, 0.65)
			# 透明贴图优化：半透明玻璃保持 ALPHA，镂空字/顶板贴图改用 ALPHA_SCISSOR 走不透明 Early-Z 管线省核显填充率！
			var trans: float = float(inf.get("trans", 0.0))
			var alpha_tex: bool = bool(inf.get("alpha_tex", false))
			if trans > 0.02 or mat_key.contains("glass") or mat_key.contains("transp"):
				sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				sm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
			elif alpha_tex or mat_key.contains("letter"):
				sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
				sm.alpha_scissor_threshold = 0.38
		sm.cull_mode = BaseMaterial3D.CULL_DISABLED

func _build_audio() -> void:
	# 音频改由 FlightAudio（audio.gd）用 AudioStreamGenerator 实时合成，
	# 不再创建/播放任何循环录音或 1 秒合成片段。
	eng_player = null
	wind_player = null

# ================= 输入 =================
func _hud_ui_hit(pos: Vector2) -> bool:
	if hud == null:
		return false
	var uiv: Variant = hud.get("ui")
	if uiv == null or not (uiv is Dictionary):
		return false
	var u: Dictionary = uiv
	for key in ["minimap", "sp", "replay_panel"]:
		if u.has(key) and u[key] is Control:
			var ctrl: Control = u[key]
			if ctrl != null and ctrl.visible and ctrl.get_global_rect().has_point(pos):
				return true
	return false

func _input(event: InputEvent) -> void:
	if not running:
		return
	if event is InputEventMouseMotion:
		var mot := event as InputEventMouseMotion
		if mouse_look_active() or _free_drag:
			if _mouse_skip:
				# 捕获鼠标后的首帧相对位移不可信（macOS 指针重置会产生大跳变），丢弃一次防视角突然跳走
				_mouse_skip = false
				return
			# 按向量模长限幅（而非单轴硬截断 48px），保护 macOS 触控板/高速甩鼠标的方向比例不畸变！
			var rel := mot.relative
			var rlen := rel.length()
			if rlen > 220.0:
				rel *= 220.0 / rlen
			var sx := (0.0018 if cam_mode == 1 else 0.0026) * mouse_sens_scale
			var sy := (0.0015 if cam_mode == 1 else 0.0020) * mouse_sens_scale
			mouse_yaw_tgt -= rel.x * sx
			if cam_mode == 1:
				# 座舱内：上移抬头看顶板、下移低头看仪表台
				mouse_pitch_tgt -= rel.y * sy
				mouse_yaw_tgt = clampf(mouse_yaw_tgt, -1.42, 1.42)
				mouse_pitch_tgt = clampf(mouse_pitch_tgt, -0.92, 0.82)
			else:
				# 外部环视（精确向量叉积验证：正 pitch 抬高机位俯视，负 pitch 压低机位仰视）：
				# 鼠标上推(rel.y<0)→视野上仰看天空，鼠标下拉(rel.y>0)→视野俯视机身与地面，与座舱/GTA/MSFS 完全一致！
				mouse_pitch_tgt = clampf(mouse_pitch_tgt + rel.y * sy, -0.45, 1.22)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_free_drag = false
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			if cam_mode == 1:
				camera.fov = clampf(camera.fov - 3.0, 42.0, 85.0)
			else:
				cam_zoom_tgt = clampf(cam_zoom_tgt * 0.90, 0.35, 2.8)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if cam_mode == 1:
				camera.fov = clampf(camera.fov + 3.0, 42.0, 85.0)
			else:
				cam_zoom_tgt = clampf(cam_zoom_tgt * 1.11, 0.35, 2.8)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if _hud_ui_hit(mb.position):
				return
			set_cam(cam_mode + 1)
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			mouse_yaw_tgt = 0.0
			mouse_pitch_tgt = 0.0
			cam_zoom_tgt = 1.0
			set_cam(0)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			# 点击小地图 / 自动降落按钮 / 灵敏度滑条 / 回放条时，交给 UI 控件处理，绝不抢占鼠标！
			if _hud_ui_hit(mb.position):
				return
			# 座舱内无论是否释放鼠标，左键直接点击瞄准/悬停的仪表按钮！
			if cam_mode == 1 and not hovered_ctrl_id.is_empty():
				_activate_cockpit_control(hovered_ctrl_id)
			elif Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				if mouse_freed:
					# 自由光标状态下按住左键拖拽也可顺滑旋转视角（MSFS 风格）！
					_free_drag = true
				else:
					mouse_freed = false
					_mouse_skip = true
					Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func mouse_look_active() -> bool:
	return running and not mouse_freed

func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	match k.physical_keycode:
		KEY_T:
			if running and not crashed:
				toggle_autopilot()
		KEY_W:
			# 点按立即加约 9% 油门（长按的连续增长在 _physics_process 中）
			if not autopilot and not crashed:
				thr = clampf(thr + 0.09, 0.0, 1.0)
		KEY_S:
			if not autopilot and not crashed:
				thr = clampf(thr - 0.09, 0.0, 1.0)
		KEY_G:
			if not crashed and (not on_ground or not gear_down):
				gear_down = not gear_down
				if is_instance_valid(_gear_snd) and _gear_snd.stream != null:
					_gear_snd.play()
		KEY_F:
			flaps_idx = (flaps_idx + 1) % FLAP_DEGS.size()
			flaps_deg = FLAP_DEGS[flaps_idx]
		KEY_C:
			set_cam(cam_mode + 1)
		KEY_V:
			mouse_freed = not mouse_freed
			if mouse_freed:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			else:
				_mouse_skip = true
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		KEY_R:
			reset_flight()
		KEY_P:
			toggle_replay()
		KEY_L:
			if running and not crashed:
				toggle_autoland()
		KEY_LEFT:
			if replay_active:
				replay_time = clampf(replay_time - 2.0, 0.0, rec_clock)
		KEY_RIGHT:
			if replay_active:
				replay_time = clampf(replay_time + 2.0, 0.0, rec_clock)
		KEY_SPACE:
			if replay_active:
				replay_playing = not replay_playing
		KEY_M:
			muted = not muted
		KEY_X:
			if running and not crashed and on_ground:
				reverser = not reverser
				if reverser:
					thr = 0.0
		KEY_Z:
			if running and not crashed:
				speedbrake = not speedbrake
		KEY_N:
			if world != null:
				world.set_time_mode(world.time_mode + 1)
				if is_instance_valid(_click_snd) and _click_snd.stream != null:
					_click_snd.play()
		KEY_ESCAPE:
			mouse_freed = true
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		KEY_0, KEY_KP_0:
			set_cam(0)
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
			set_cam(k.physical_keycode - KEY_1 + 3)

func set_cam(i: int) -> void:
	var next := posmod(i, VIEW_COUNT)
	if next != cam_mode:
		mouse_yaw = 0.0
		mouse_pitch = 0.0
		mouse_yaw_tgt = 0.0
		mouse_pitch_tgt = 0.0
		if is_instance_valid(camera):
			camera.fov = 68.0 if next == 1 else 62.0
	cam_mode = next

func toggle_autopilot() -> void:
	autopilot = not autopilot
	if autopilot:
		ap_stage = 0
		ap_pitch_tgt = 0.0
		ap_alt_hold = AP_SAFE_AGL
		ap_thr_int = 0.0
		elev_cmd = 0.0
	else:
		# 取消后保留当前配平，把控制权交还玩家
		elev_cmd = 0.0
		ap_ail_cmd = 0.0
		ap_pitch_tgt = 0.0

## 依据当前位置自动选择最近的 CAT IIIB 跑道（香港 VHHH 07R/25L 或 深圳宝安 ZGSZ 15/33）
func _select_autoland_runway() -> void:
	var pos := global_position
	var d_vhhh := Vector2(pos.x, pos.z).length()
	var d_szx := Vector2(pos.x + 39224.9, pos.z - 73.0).length()
	var base_axis: Vector3
	if d_szx < d_vhhh:
		ap_rwy_center = Vector3(-39224.9, 6.0, 73.0)
		ap_rwy_elev = 6.0
		ap_rwy_half_len = 1700.0
		var yw := deg_to_rad(-79.61)
		base_axis = Vector3(-sin(yw), 0.0, -cos(yw)).normalized()
	else:
		ap_rwy_center = Vector3(0.0, 12.0, 0.0)
		ap_rwy_elev = 12.0
		ap_rwy_half_len = 1300.0
		base_axis = Vector3(0.0, 0.0, -1.0)
	var rel := pos - ap_rwy_center
	# 若在 -base_axis 一侧（即正进近方向前方）则沿 +base_axis 着陆；否则反向着陆
	ap_side = 1.0 if rel.dot(base_axis) <= 0.0 else -1.0
	ap_rwy_fwd = (base_axis * ap_side).normalized()
	ap_rwy_right = ap_rwy_fwd.cross(Vector3.UP).normalized()
	if d_szx < d_vhhh:
		ap_rwy_id = "ZGSZ 15" if ap_side > 0.0 else "ZGSZ 33"
	else:
		ap_rwy_id = "VHHH 07R" if ap_side > 0.0 else "VHHH 25L"

## 自动导航降落（L）：CAT IIIB 精准 ILS 自动进近，自动适配最近机场（香港 VHHH / 深圳 ZGSZ），
## 全程地面航迹侧风蟹角补偿 + 积分零稳态偏差 + 精确瞄准点 3° 下滑道 + 无线电高度拉平去蟹角 + 居中刹车滑跑。
func toggle_autoland() -> void:
	if not running or crashed or replay_active:
		return
	if autopilot and ap_stage >= 10:
		autopilot = false
		ap_ail_cmd = 0.0
		ap_rud_cmd = 0.0
		_ap_loc_int = 0.0
		elev_cmd = 0.0
		ap_pitch_tgt = 0.0
		speedbrake = false
		brakes = false
		return
	if on_ground:
		return
	_select_autoland_runway()
	autopilot = true
	ap_stage = 10
	ap_goaround = false
	ap_goaround_phase = 0
	_ap_loc_int = 0.0
	_ap_gs_int = 0.0
	ap_rud_cmd = 0.0
	var rel0 := global_position - ap_rwy_center
	var u0 := -rel0.dot(ap_rwy_fwd)
	var x0 := rel0.dot(ap_rwy_right)
	var fwd0 := -global_basis.z
	var fxz0 := Vector3(fwd0.x, 0.0, fwd0.z)
	var in_dot0 := fxz0.normalized().dot(ap_rwy_fwd) if fxz0.length_squared() > 0.01 else 0.0
	if absf(x0) <= 650.0 and in_dot0 > 0.80 and u0 >= ap_rwy_half_len + 600.0:
		ap_cap_phase = 3
	else:
		ap_cap_phase = 1
	ap_entry_u = maxf(ap_rwy_half_len + 7400.0, u0 + 1800.0)
	ap_thr_int = 0.0
	speedbrake = false
	brakes = false
	if hud != null and hud.has_method("flash"):
		hud.flash("CAT IIIB ILS · " + ap_rwy_id)

## 回放：P 键循环——飞行中进入回放（暂停在记录末端并播放）→ 退出回放（冻结在退出点）→ 再按恢复飞行。
func toggle_replay() -> void:
	if replay_active:
		exit_replay()
		return
	if paused:
		paused = false
		return
	if rec_samples.size() < 40:
		paused = true
		return
	_replay_saved = {
		"pos": global_position,
		"quat": global_basis.get_rotation_quaternion(),
		"lin": linear_velocity,
		"ang": angular_velocity,
		"gear_down": gear_down,
		"gear_anim": gear_anim,
		"flaps_idx": flaps_idx,
		"flaps_deg": flaps_deg,
		"thr": thr,
		"eng_n1": eng_n1,
		"reverser": reverser,
		"reverser_anim": reverser_anim,
		"speedbrake": speedbrake,
		"spoiler_norm": spoiler_norm,
		"autopilot": autopilot,
		"ap_stage": ap_stage,
		"elev_cmd": elev_cmd,
	}
	replay_active = true
	paused = true
	replay_time = rec_clock
	replay_playing = true
	mouse_freed = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if hud != null and hud.has_method("flash"):
		hud.flash(Loc.t("flash_replay_enter"))

func exit_replay() -> void:
	replay_active = false
	replay_playing = false
	if not _replay_saved.is_empty():
		var sp: Vector3 = _replay_saved["pos"]
		var sq: Quaternion = _replay_saved["quat"]
		global_transform = Transform3D(Basis(sq), sp)
		var sl: Vector3 = _replay_saved["lin"]
		var sa: Vector3 = _replay_saved["ang"]
		linear_velocity = sl
		angular_velocity = sa
		gear_down = bool(_replay_saved["gear_down"])
		gear_anim = float(_replay_saved["gear_anim"])
		flaps_idx = int(_replay_saved["flaps_idx"])
		flaps_deg = float(_replay_saved["flaps_deg"])
		thr = float(_replay_saved["thr"])
		eng_n1 = float(_replay_saved["eng_n1"])
		reverser = bool(_replay_saved["reverser"])
		reverser_anim = float(_replay_saved["reverser_anim"])
		speedbrake = bool(_replay_saved["speedbrake"])
		spoiler_norm = float(_replay_saved["spoiler_norm"])
		autopilot = bool(_replay_saved["autopilot"])
		ap_stage = int(_replay_saved["ap_stage"])
		elev_cmd = float(_replay_saved["elev_cmd"])
	if hud != null and hud.has_method("flash"):
		hud.flash(Loc.t("flash_replay_exit"))

func toggle_replay_play() -> void:
	if replay_active:
		replay_playing = not replay_playing

func _replay_panel_hit(pos: Vector2) -> bool:
	if hud == null:
		return false
	var uiv: Variant = hud.get("ui")
	if uiv == null or not (uiv is Dictionary):
		return false
	var u: Dictionary = uiv
	if not u.has("replay_panel"):
		return false
	var rp: PanelContainer = u["replay_panel"]
	return rp != null and rp.visible and rp.get_global_rect().has_point(pos)

func _replay_step(delta: float) -> void:
	if replay_playing and not replay_scrubbing:
		replay_time = minf(replay_time + delta * replay_speed, rec_clock)
		if replay_time >= rec_clock:
			replay_playing = false
	_apply_replay_sample(replay_time)

func _apply_replay_sample(tt: float) -> void:
	if rec_samples.is_empty():
		return
	var f := clampf(tt * REC_RATE, 0.0, float(rec_samples.size() - 1))
	var i0 := int(floor(f))
	var i1 := mini(i0 + 1, rec_samples.size() - 1)
	var fr := f - float(i0)
	var a: Dictionary = rec_samples[i0]
	var b: Dictionary = rec_samples[i1]
	var pa: Vector3 = a["pos"]
	var pb: Vector3 = b["pos"]
	var qa: Quaternion = a["quat"]
	var qb: Quaternion = b["quat"]
	global_transform = Transform3D(Basis(qa.slerp(qb, fr)), pa.lerp(pb, fr))
	var la: Vector3 = a["lin"]
	var lb: Vector3 = b["lin"]
	linear_velocity = la.lerp(lb, fr)
	gear_anim = lerpf(float(a["gear"]), float(b["gear"]), fr)
	flaps_deg = lerpf(float(a["flapd"]), float(b["flapd"]), fr)
	spoiler_norm = lerpf(float(a["spoilt"]), float(b["spoilt"]), fr)
	airspeed = lerpf(float(a["aspd"]), float(b["aspd"]), fr)
	aoa = lerpf(float(a["aoa"]), float(b["aoa"]), fr)
	agl = lerpf(float(a["agl"]), float(b["agl"]), fr)
	thr = lerpf(float(a["thr"]), float(b["thr"]), fr)
	eng_n1 = lerpf(float(a["n1"]), float(b["n1"]), fr)
	reverser_anim = lerpf(float(a["rev"]), float(b["rev"]), fr)
	_rp_ail = lerpf(float(a["ail"]), float(b["ail"]), fr)
	_rp_elev = lerpf(float(a["elev"]), float(b["elev"]), fr)
	_rp_rud = lerpf(float(a["rud"]), float(b["rud"]), fr)
	_rp_flapv = lerpf(float(a["flapv"]), float(b["flapv"]), fr)
	_rp_spoilv = lerpf(float(a["spoilv"]), float(b["spoilv"]), fr)
	_rp_bogiet = lerpf(float(a["bogiet"]), float(b["bogiet"]), fr)
	_rp_oleo = lerpf(float(a["oleo"]), float(b["oleo"]), fr)
	_rp_steer = lerpf(float(a["steer"]), float(b["steer"]), fr)

## 一键起飞 / 平飞辅助：俯仰姿态内环（elev_cmd→升降舵）+ 分阶段飞行剖面。
## 旧版是开环固定杆量：抬轮后一路 30° 仰角冲到失速，永远到不了转换高度，
## 随后在 15° 迎角附近振荡甚至掉到跑道以下。现在每个阶段都有明确的姿态/速度目标。
## CAT IIIB 精准 ILS 自动降落（stage 10 捕获 / 11 航向道+3°下滑道 / 12 无线电高度拉平+去蟹角 / 13 居中滑跑刹车）
## 核心改进：
##   1. 全通用跑道坐标系（u_along / x_cross），同时支持香港 VHHH 07R/25L 与深圳 ZGSZ 15/33；
##   2. 控制地面真实航迹速度向量（v_cross / track_err）而非机体系侧滑，配合侧风积分消除一切稳态偏移（彻底解决“一直在偏”）；
##   3. 3.0° 下滑道精确交汇于跑道瞄准点（入口内 360m），进近段绝不提前卡平或短着陆；
##   4. 17m RA 指数拉平至 -0.65m/s 丝滑接地 + 9m 主动方向舵去蟹角 + 接地全扰流板/反推/自动刹车严格压中心线停稳。
func _update_autoland(delta: float, spd: float, aspd: float, _alt_ap: float) -> float:
	var fwd := -global_basis.z
	var pitch := asin(clampf(fwd.y, -1.0, 1.0))
	var q_rate := angular_velocity.dot(global_basis.x)
	var p_rate := angular_velocity.dot(fwd)
	var r_rate_up := angular_velocity.dot(global_basis.y)
	var cur_bank := asin(clampf(-global_basis.x.y, -1.0, 1.0))
	var pos := global_position

	# 转换至跑道局部系：u_along>half_len 在入口外，x_cross>0 在跑道右侧（任意跑道方向符号恒一致）
	var rel := pos - ap_rwy_center
	var u_along := -rel.dot(ap_rwy_fwd)
	var x_cross := rel.dot(ap_rwy_right)
	var alt_rwy := pos.y - ap_rwy_elev
	# 主轮距跑道净高（机身原点静置高度 ≈ 5.45m）
	var wheel_agl := maxf(0.0, alt_rwy - 5.45)

	var v_along := linear_velocity.dot(ap_rwy_fwd)
	var v_cross := linear_velocity.dot(ap_rwy_right)
	var v_gnd := maxf(Vector2(v_along, v_cross).length(), 35.0)

	var fwd_xz := Vector3(fwd.x, 0.0, fwd.z)
	var fwd_xz_n := fwd_xz.normalized() if fwd_xz.length_squared() > 0.001 else ap_rwy_fwd
	var hdg_err := atan2(fwd_xz_n.dot(ap_rwy_right), fwd_xz_n.dot(ap_rwy_fwd))  # >0 机头偏右
	var track_err := atan2(v_cross, v_along) if v_gnd > 10.0 else hdg_err  # >0 航迹偏右，背向跑道时≈±PI
	var heading_abs := absf(hdg_err)

	var thr_u := ap_rwy_half_len
	var aim_u := thr_u - 360.0  # ICAO 标准接地瞄准点（入口内 360m）
	var dist_thr := maxf(u_along - thr_u, 0.0)
	var dist_aim := maxf(u_along - aim_u, 0.0)
	# 精确 3.0° ILS 下滑道（tan(3°)=0.052408，过入口时主轮高 ~19m/62ft，稳稳落入瞄准点接地带）
	var alt_gp := 5.5 + dist_aim * 0.052408
	ap_loc_err_m = x_cross
	ap_gs_err_m = alt_rwy - alt_gp

	# 未对齐/能量过高复飞保护：立即安全复飞换边重截获，绝不强行偏心落地
	if (ap_stage == 11 or (ap_stage == 10 and ap_cap_phase >= 3)) and not on_ground:
		var missed := false
		if u_along < thr_u + 120.0 and (absf(x_cross) > 65.0 or absf(track_err) > 0.25):
			missed = true
		if u_along < thr_u + 550.0 and alt_rwy > alt_gp + 85.0:
			missed = true
		if u_along < thr_u - 650.0 and alt_rwy > 55.0:
			missed = true
		if wheel_agl < 25.0 and u_along < thr_u + 350.0 and (absf(x_cross) > 38.0 or absf(track_err) > 0.22):
			missed = true
		if u_along < -thr_u + 550.0:
			missed = true
		if missed:
			ap_side = -ap_side
			ap_rwy_fwd = -ap_rwy_fwd
			ap_rwy_right = ap_rwy_fwd.cross(Vector3.UP).normalized()
			if ap_rwy_id.begins_with("ZGSZ"):
				ap_rwy_id = "ZGSZ 15" if ap_side > 0.0 else "ZGSZ 33"
			else:
				ap_rwy_id = "VHHH 07R" if ap_side > 0.0 else "VHHH 25L"
			ap_stage = 10
			ap_cap_phase = 1
			_ap_loc_int = 0.0
			u_along = -rel.dot(ap_rwy_fwd)
			x_cross = rel.dot(ap_rwy_right)
			ap_entry_u = maxf(thr_u + 6800.0, u_along)
			dist_thr = maxf(u_along - thr_u, 0.0)
			dist_aim = maxf(u_along - aim_u, 0.0)
			alt_gp = 5.5 + dist_aim * 0.052408
			hdg_err = atan2(fwd_xz_n.dot(ap_rwy_right), fwd_xz_n.dot(ap_rwy_fwd))
			heading_abs = absf(hdg_err)

	# 航线地形净空采样（防止在山区上空提早下降撞山）
	var nav_tgt := ap_rwy_center - ap_rwy_fwd * thr_u
	if ap_stage == 10 and ap_cap_phase == 1:
		# 标准民航三边/四边侧偏 2200m 出场至 9km 入口点，确保重型 777 (转弯半径~1.5km) 丝滑转弯截获航向道！
		var lat_off := 2200.0 if x_cross >= 0.0 else -2200.0
		nav_tgt = ap_rwy_center - ap_rwy_fwd * ap_entry_u + ap_rwy_right * lat_off
	elif ap_stage == 10 and ap_cap_phase == 2:
		nav_tgt = ap_rwy_center - ap_rwy_fwd * (thr_u + 3200.0)
	var terr_clear := clampf(dist_thr * 0.025, 6.0, 55.0)
	if ap_stage == 10:
		terr_clear = 280.0 if ap_cap_phase == 1 else clampf(dist_thr * 0.03, 18.0, 140.0)
	var terr_h := -999.0
	var terr_route_h := -999.0
	if world != null:
		var looks0 := [1200.0, 2400.0, 3600.0] if ap_stage == 10 else [700.0, 1400.0, 2100.0]
		for ld0: float in looks0:
			var pt0 := pos + fwd_xz_n * ld0
			terr_h = maxf(terr_h, world.height_at(pt0.x, pt0.z) - ap_rwy_elev)
		for fr0: float in [0.25, 0.5, 0.75, 1.0]:
			var rp0 := pos.lerp(nav_tgt, fr0)
			terr_route_h = maxf(terr_route_h, world.height_at(rp0.x, rp0.z) - ap_rwy_elev)
		terr_h = maxf(terr_h, terr_route_h)
	var terr_floor := terr_h + terr_clear

	# ================= 横侧 CAT IIIB Localizer + 地面航迹侧风补偿 =================
	var tgt_bank := 0.0
	ap_rud_cmd = 0.0
	if ap_stage == 10 and ap_cap_phase == 1:
		var tgt_pt := nav_tgt
		var to_t := Vector3(tgt_pt.x - pos.x, 0.0, tgt_pt.z - pos.z)
		var dist_t := to_t.length()
		var v_xz := Vector3(linear_velocity.x, 0.0, linear_velocity.z)
		var cur_trk := atan2(v_xz.x, -v_xz.z) if v_xz.length() > 15.0 else atan2(fwd_xz_n.x, -fwd_xz_n.z)
		var des_trk := atan2(to_t.x, -to_t.z) if dist_t > 20.0 else cur_trk
		var trk_e := wrapf(des_trk - cur_trk, -PI, PI)
		tgt_bank = clampf(trk_e * 1.45, -0.52, 0.52)
		if dist_t < 1200.0 or u_along >= ap_entry_u - 400.0:
			ap_cap_phase = 2
	elif ap_stage == 10 and ap_cap_phase == 2:
		# 真实波音 LNAV/LOC 48° 航向道截获律（永不绕圈死循环，从任意方位平滑切入中线！）
		var des_trk_local := clampf(-x_cross / 1600.0, -1.0, 1.0) * deg_to_rad(48.0)
		var trk_e := wrapf(des_trk_local - track_err, -PI, PI)
		tgt_bank = clampf(trk_e * 1.45, -0.52, 0.52)
		if u_along < thr_u + 2600.0 and (absf(x_cross) > 450.0 or absf(track_err) > 0.65):
			ap_cap_phase = 1
			ap_entry_u = thr_u + 7800.0
		elif absf(x_cross) < 420.0 and absf(track_err) < 0.42 and u_along > thr_u + 1800.0:
			ap_cap_phase = 3
	elif ap_stage <= 11:
		# 精确二阶临界阻尼 Localizer 控制律（x_ddot = g * tan(bank)，ζ=0.92 零超调 + 无积分饱和抗侧风！）
		var near_f := 1.0 - clampf(dist_thr / 4200.0, 0.0, 1.0)
		var wn := lerpf(0.145, 0.225, near_f)
		var zeta := 0.92
		var v_max_lat := clampf(v_gnd * (0.36 if ap_stage == 10 else 0.26), 16.0, 38.0)
		# 仅在靠近中心线（|x|<30m 且横向速度小）时启用积分微调，彻底杜绝远距汇入时的积分饱和过冲！
		if absf(x_cross) < 30.0 and absf(v_cross) < 4.5:
			_ap_loc_int = clampf(_ap_loc_int + x_cross * delta * 0.0065, -0.65, 0.65)
		else:
			_ap_loc_int = move_toward(_ap_loc_int, 0.0, delta * 0.8)
		var v_des := clampf(-x_cross * (wn / (2.0 * zeta)), -v_max_lat, v_max_lat)
		var a_cmd := (v_des - v_cross) * (2.0 * zeta * wn) - _ap_loc_int
		var bank_lim := 0.46 if ap_stage == 10 else lerpf(0.18, 0.36, clampf(dist_thr / 1600.0, 0.0, 1.0))
		tgt_bank = clampf(atan(a_cmd / 9.81), -bank_lim, bank_lim)
		if ap_stage == 10:
			if u_along > thr_u + 350.0 and u_along < thr_u + 5800.0 and absf(x_cross) < 160.0 and absf(track_err) < 0.28 and alt_rwy <= alt_gp + 75.0:
				ap_stage = 11
	elif ap_stage == 12:
		# 拉平 + 11m 以下主动方向舵去蟹角（同时保留阻尼横向微调锁死中心线！）
		var a_fl := clampf(-x_cross * 0.032 - v_cross * 0.34 - _ap_loc_int * 0.7, -1.6, 1.6)
		tgt_bank = clampf(atan(a_fl / 9.81), -0.09, 0.09)
		if wheel_agl < 11.0:
			ap_rud_cmd = clampf(hdg_err * 2.8 + x_cross * 0.018 - r_rate_up * 0.90, -RUDDER_MAX * 0.75, RUDDER_MAX * 0.75)
	else:
		# 滑跑段：机翼保持水平，方向舵+前轮联合死锁中心线
		tgt_bank = 0.0
		ap_rud_cmd = clampf(x_cross * 0.040 + v_cross * 0.065 + hdg_err * 2.4 - r_rate_up * 1.1, -RUDDER_MAX, RUDDER_MAX)

	ap_ail_cmd = clampf((tgt_bank - cur_bank) * 2.0 - p_rate * 0.55, -AILERON_MAX, AILERON_MAX)

	# ================= 纵向 3.0° Glideslope / 自动油门 / 无线电高度拉平 =================
	if ap_stage <= 11:
		var alt_base := alt_gp
		# 真实 777-300ER 进近速度表：远距 195kt -> FAF 165kt -> 短五边 Vref 142kt (~73 m/s)
		var v_tgt := clampf(73.0 + dist_thr * 0.0058, 73.0, 102.0)
		if ap_stage == 10:
			if ap_cap_phase == 1:
				alt_base = 560.0
				v_tgt = clampf(92.0 + dist_thr * 0.004, 92.0, 112.0)
			elif ap_cap_phase == 2:
				alt_base = alt_gp + 35.0
				if heading_abs > 0.85:
					alt_base = maxf(alt_base, 520.0)
				v_tgt = clampf(82.0 + dist_thr * 0.0055, 82.0, 102.0)
			else:
				alt_base = alt_gp + 8.0
		var alt_tgt := maxf(alt_base, terr_floor)
		# 前馈 3° 下滑垂直速度 + 高精度高度比例-积分-微分闭环，牢牢锁住 3° 波束零滞后！
		var on_gs := (ap_stage == 11 and alt_tgt <= alt_gp + 2.0)
		if on_gs:
			_ap_gs_int = clampf(_ap_gs_int + (alt_tgt - alt_rwy) * delta * 0.032, -2.5, 2.5)
		else:
			_ap_gs_int = move_toward(_ap_gs_int, 0.0, delta * 0.4)
		var vs_ff := (-v_along * 0.052408) if on_gs else 0.0
		var vs_lim := 13.0 if absf(alt_tgt - alt_rwy) > 80.0 else 7.0
		var vs_tgt := clampf(vs_ff + (alt_tgt - alt_rwy) * 0.36 + _ap_gs_int - (linear_velocity.y - vs_ff) * 0.22, -vs_lim, vs_lim)
		if aspd > v_tgt + 18.0:
			vs_tgt = maxf(vs_tgt, -4.8)
		if alt_rwy > alt_gp + 35.0 and alt_tgt <= alt_gp + 1.0:
			vs_tgt = maxf(vs_tgt, -5.5 if dist_thr > 1500.0 else -4.6)
		if absf(cur_bank) > 0.36:
			vs_tgt = maxf(vs_tgt, -1.8)
		var gamma := asin(clampf(vs_tgt / maxf(spd, 40.0), -0.24, 0.24))
		var aoa_eff := aoa / maxf(cos(cur_bank), 0.58)
		ap_pitch_tgt = clampf(rad_to_deg(gamma + aoa_eff), -5.5, 11.0)
		if aspd > v_tgt + 2.0 and ap_stage == 10:
			ap_pitch_tgt += clampf((aspd - v_tgt) * 0.05, 0.0, 2.5)
		var v_err := v_tgt - aspd
		ap_thr_int = clampf(ap_thr_int + v_err * delta * 0.028, -0.35, 0.65)
		thr = move_toward(thr, clampf(0.46 + v_err * 0.10 + ap_thr_int, 0.04, 1.0), delta * 0.55)
		eng_n1 = move_toward(eng_n1, thr, delta * 0.9)
		if alt_rwy < terr_route_h + 25.0 and dist_thr > 350.0 and (ap_stage == 10 or dist_thr > 1200.0):
			ap_pitch_tgt = maxf(ap_pitch_tgt, 9.0)
			thr = move_toward(thr, 0.88, delta * 0.8)
			eng_n1 = move_toward(eng_n1, thr, delta * 0.8)
		# 标准民航构型放襟翼与起落架计划
		if dist_thr < 4500.0 and flaps_idx < 2:
			flaps_idx = 2; flaps_deg = FLAP_DEGS[flaps_idx]
		if dist_thr < 3200.0 and flaps_idx < 4:
			flaps_idx = 4; flaps_deg = FLAP_DEGS[flaps_idx]
		if dist_thr < 4200.0:
			gear_down = true
		speedbrake = aspd > v_tgt + 4.0 and wheel_agl > 45.0 and not (ap_stage == 10 and alt_rwy < terr_floor + 80.0)
		if linear_velocity.y < -8.0 and ap_stage == 10:
			speedbrake = false
		# 80 ft RA (wheel_agl < 25.0m) 精准切入 CAT IIIB 柔和拉平，重型 777 有充足俯仰惯性缓冲至 BUTTER 丝滑接地！
		if wheel_agl < 25.0 and u_along < thr_u + 420.0 and u_along > -thr_u + 200.0 and absf(x_cross) < 48.0 and not on_ground:
			ap_stage = 12
		if on_ground:
			ap_stage = 13
	elif ap_stage == 12:
		# 真实波音 777 CAT IIIB 指数拉平律：25m -> 0m 柔和抬头把下沉率从 -4.2m/s 收束至 -0.75m/s (-145 fpm BUTTER!)
		var vs_flare := -(0.65 + wheel_agl * 0.135)
		var vs_err := vs_flare - linear_velocity.y  # 掉太快时为正 -> 抬头
		var base_fl := lerpf(6.8, 3.2, clampf(wheel_agl / 25.0, 0.0, 1.0))
		ap_pitch_tgt = clampf(base_fl + vs_err * 1.65, 2.5, 9.8)
		# 30 ft RA (10m) 才 RETARD 收油门，25m->10m 保留小油门保翼面升力，彻底杜绝提前掉高重着陆！
		var thr_f := 0.03 if wheel_agl < 10.0 else 0.30
		thr = move_toward(thr, thr_f, delta * 1.1)
		eng_n1 = move_toward(eng_n1, thr, delta * 1.0)
		speedbrake = false
		brakes = false
		if on_ground:
			ap_stage = 13
	else:
		# Stage 13 精准中心线着陆滑跑：自动满扰流板 + 反推 + 自动刹车（Autobrake），稳停在跑道中线上！
		ap_pitch_tgt = -1.6
		thr = 0.0
		eng_n1 = move_toward(eng_n1, 0.0, delta * 0.8)
		reverser = spd > 30.0
		speedbrake = spd > 18.0
		brakes = spd < 78.0 and spd > 2.0
		if spd < 6.0:
			autopilot = false
			ap_stage = 3
			ap_ail_cmd = 0.0
			ap_rud_cmd = 0.0
			_ap_loc_int = 0.0
			reverser = false
			speedbrake = false
			brakes = false
			if hud != null and hud.has_method("flash"):
				hud.flash(Loc.t("flash_land_done"))
			return 0.0

	var kp_p := 4.4 if ap_stage == 12 else 3.4
	var de := clampf((deg_to_rad(ap_pitch_tgt) - pitch) * kp_p - q_rate * 1.45, -0.45, 1.0)
	pitch_trim = move_toward(pitch_trim, level_trim(0.0), delta * 0.45)
	return de

func _update_autopilot(delta: float) -> void:
	var spd := linear_velocity.length()
	var aspd := airspeed if airspeed > 1.0 else spd
	# 相对机场标高的高度（AP 高度基准，不受地形起伏影响）
	var alt_ap := global_position.y - 12.0
	# 俯仰姿态（抬头为正）与俯仰角速度（绕机体右轴）
	var fwd := -global_basis.z
	var pitch := asin(clampf(fwd.y, -1.0, 1.0))
	var q_rate := angular_velocity.dot(global_basis.x)
	# 姿态内环：目标姿态 → 拉/推杆量（比例 + 俯仰阻尼），限幅保留失速保护余量
	var de_cmd := clampf((deg_to_rad(ap_pitch_tgt) - pitch) * 2.4 - q_rate * 0.85, -0.45, 0.80)
	if ap_stage >= 10:
		elev_cmd = _update_autoland(delta, spd, aspd, alt_ap)
		return
	match ap_stage:
		0: # 起飞滑跑：TOGA 推力，升降舵回中；达到 Vr 开始抬轮
			thr = move_toward(thr, 1.0, delta * 1.2)
			eng_n1 = move_toward(eng_n1, 1.0, delta * 1.0)
			pitch_trim = move_toward(pitch_trim, 0.0, delta * TRIM_RATE)
			elev_cmd = 0.0
			if spd >= AP_ROTATE_SPEED:
				ap_stage = 1
				ap_pitch_tgt = 9.5
		1: # 抬轮：柔和拉到约 9.5° 姿态，离地并建立正爬升率后进入爬升段
			thr = 1.0
			eng_n1 = 1.0
			elev_cmd = de_cmd
			pitch_trim = move_toward(pitch_trim, level_trim(0.0), delta * 0.6)
			if not on_ground and pitch > deg_to_rad(7.8) and linear_velocity.y > 1.5:
				ap_stage = 2
				ap_pitch_tgt = AP_CLIMB_PITCH
		2: # 初始爬升：以姿态换速度——空速低于目标就压低姿态加速，高于目标才抬高姿态
			thr = 1.0
			eng_n1 = 1.0
			var v_tgt := AP_CLIMB_SPEED
			if flaps_deg <= 5.5:
				v_tgt += 8.0
			if flaps_deg <= 0.5:
				v_tgt += 8.0
			ap_pitch_tgt = clampf(AP_CLIMB_PITCH + (aspd - v_tgt) * 0.7, 8.0, 16.0)
			elev_cmd = de_cmd
			pitch_trim = move_toward(pitch_trim, level_trim(0.0), delta * 0.35)
			# 正爬升后收轮
			if alt_ap > 12.0 and linear_velocity.y > 1.5:
				gear_down = false
			# 收襟翼计划：15° →(高于场压 110 m 且 160 kt)→ 5° →(200 m 且 185 kt)→ 0°
			if alt_ap > 110.0 and aspd > 82.0 and flaps_idx >= 2:
				flaps_idx = 1
				flaps_deg = FLAP_DEGS[flaps_idx]
			if alt_ap > 200.0 and aspd > 95.0 and flaps_idx == 1:
				flaps_idx = 0
				flaps_deg = FLAP_DEGS[flaps_idx]
			if alt_ap >= AP_SAFE_AGL:
				ap_stage = 3
				ap_alt_hold = alt_ap
				ap_thr_int = 0.0
		3: # 改平 + 巡航保持：高度保持环把目标垂直速度换算成航迹角，再加当前迎角得目标姿态
			gear_down = false
			if flaps_idx > 0 and aspd > 88.0:
				flaps_idx = 0
				flaps_deg = FLAP_DEGS[0]
			# 高度用相对机场标高的气压高度（不是 AGL——飞出平原后地形抬升会让 AGL 失真）；
			# 垂直速度阻尼抑制改平时的过冲
			var vs_tgt := clampf((ap_alt_hold - alt_ap) * 0.22 - linear_velocity.y * 0.30, -8.0, 8.0)
			var gamma := asin(clampf(vs_tgt / maxf(spd, 40.0), -0.25, 0.25))
			ap_pitch_tgt = clampf(rad_to_deg(gamma + aoa), -6.0, 11.0)
			elev_cmd = de_cmd
			pitch_trim = move_toward(pitch_trim, level_trim(0.0), delta * 0.3)
			# 自动油门：PI 控制保持 AP_LEVEL_SPEED（积分项抵消配平推力需求）
			var v_err := AP_LEVEL_SPEED - aspd
			ap_thr_int = clampf(ap_thr_int + v_err * delta * 0.020, -0.30, 0.60)
			thr = move_toward(thr, clampf(0.55 + v_err * 0.10 + ap_thr_int, 0.22, 1.0), delta * 0.45)
			eng_n1 = move_toward(eng_n1, thr, delta * 0.8)

## 1g 平飞所需升降舵配平偏角 δe：
## 由 Cm=0 解 δe = -(CM0 + CMα·α)/CMδe，其中 α 由当前重量/动压/襟翼反解。
## 这样"松杆"会自动保持当前速度下的配平迎角，而不是把飞机留在满抬头配平上。
func level_trim(bias := 0.0) -> float:
	var vt := linear_velocity.length()
	if vt < 20.0:
		return pitch_trim
	var qS: float = 0.5 * float(flight_model.rho) * vt * vt * float(FM.S)
	var cl_need := clampf(FM.MASS * FM.GRAVITY / maxf(qS, 1.0), 0.0, 2.3)
	var flap_cl := 0.9 * (flaps_deg / 30.0)
	var a_trim := flight_model.alpha_for_cl(cl_need - flap_cl)
	var de := -(FM.CM0 + FM.CM_ALPHA * a_trim) / FM.CM_DE
	return clampf(de + bias, TRIM_MAX, TRIM_MIN)

# ================= 刚体气动 =================
func _physics_process(delta: float) -> void:
	if running and not _was_running:
		_was_running = true
		if not mouse_freed:
			_mouse_skip = true
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if not running:
		_was_running = false
	if crashed:
		freeze = true
		vel = linear_velocity
		return
	if paused:
		if not hold:
			saved_lin = linear_velocity
			saved_ang = angular_velocity
			hold = true
			freeze = true
		return
	if hold:
		hold = false
		freeze = false
		linear_velocity = saved_lin
		angular_velocity = saved_ang
	elif running and freeze:
		freeze = false
	if not running:
		vel = linear_velocity
		return
	if autopilot:
		_update_autopilot(delta)
	else:
		# 长按连续增长（点按的瞬时增量在 _unhandled_key_input 中）
		if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_SHIFT):
			thr = clampf(thr + delta * (1.5 if Input.is_physical_key_pressed(KEY_SHIFT) else 0.75), 0.0, 1.0)
		if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_CTRL):
			thr = clampf(thr - delta * 1.0, 0.0, 1.0)
		var spool := 0.85 if eng_n1 < thr else 1.1
		eng_n1 = move_toward(eng_n1, thr, delta * spool)
		# 配平跟随杆量，但目标由当前 1g 平飞需求反解得到（不再一味拉到满抬头）。
		# 松杆后在空中继续缓慢自动配平，使"松手"等于"保持平飞/当前爬升"；
		# 接近失速时停止自动抬头，交给失速保护改出。
		var pitch_key := float(Input.is_physical_key_pressed(KEY_DOWN)) - float(Input.is_physical_key_pressed(KEY_UP))
		if (not on_ground or linear_velocity.length() > 30.0):
			if pitch_key > 0.0:
				pitch_trim = move_toward(pitch_trim, level_trim(-0.03), delta * TRIM_RATE)
			elif pitch_key < 0.0:
				pitch_trim = move_toward(pitch_trim, level_trim(0.06), delta * TRIM_RATE)
			elif not on_ground and aoa < 0.22 and absf(elev_cmd) < 0.01:
				pitch_trim = move_toward(pitch_trim, level_trim(0.0), delta * 0.10)
	# 手动高度保持模式（舱内点击 ALT HOLD 按钮触发）
	if ap_alt_only and not autopilot and not on_ground:
		var alt_now := global_position.y - 12.0
		var vs_t := clampf((ap_alt_hold - alt_now) * 0.20 - linear_velocity.y * 0.35, -7.0, 7.0)
		var gamma_t := asin(clampf(vs_t / maxf(linear_velocity.length(), 45.0), -0.22, 0.22))
		var fwd_a := -global_basis.z
		var pitch_a := asin(clampf(fwd_a.y, -1.0, 1.0))
		var q_a := angular_velocity.dot(global_basis.x)
		elev_cmd = clampf((gamma_t + aoa - pitch_a) * 2.2 - q_a * 0.9, -0.40, 0.55)
		pitch_trim = move_toward(pitch_trim, level_trim(0.0), delta * 0.35)
	var key_brakes := Input.is_physical_key_pressed(KEY_SPACE) or Input.is_physical_key_pressed(KEY_B) or (autopilot and ap_stage >= 13)
	if key_brakes:
		brakes = true
	elif Input.is_action_just_released("ui_accept"):
		brakes = false
	if not key_brakes and not on_ground:
		brakes = false
	if not on_ground:
		reverser = false
	elif thr > 0.12:
		reverser = false
	reverser_anim = move_toward(reverser_anim, 1.0 if reverser else 0.0, delta * 1.4)
	var sp_target := 1.0 if (speedbrake or (on_ground and (brakes or reverser) and linear_velocity.length() > 12.0)) else 0.0
	spoiler_norm = move_toward(spoiler_norm, sp_target, delta * 2.2)
	if landing_msg_t > 0.0:
		landing_msg_t = maxf(0.0, landing_msg_t - delta)
	var gear_target := 1.0 if gear_down else 0.0
	# 真实波音 777 起落架收放耗时约 6.5 s，清晰呈现“开舱门 → 小车倾斜内收/前轮前收 → 关舱门”全过程
	gear_anim = move_toward(gear_anim, gear_target, delta / 6.5)
	if not has_hd_aircraft and gear:
		gear.position.y = (1.0 - gear_anim) * 2.5
	vel = linear_velocity

func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if crashed or not running or paused:
		return
	var xf := state.transform
	var b := xf.basis.orthonormalized()
	# 工程机体系：Xf 前 = Godot -localZ, Yr 右 = Godot localX, Zd 下 = Godot -localY
	# （Godot 局部 +Y 是机体上方——座舱/机翼/起落架的建模都以此为准）
	var fwd := -b.z
	var right := b.x
	var down := -b.y
	var v := state.linear_velocity
	var ang := state.angular_velocity
	var speed := v.length()
	vel = v
	var origin := xf.origin
	var gh := world.height_at(origin.x, origin.z) if world != null else 0.0
	agl = origin.y - gh - 5.1

	# --- 风场 + 3D Dryden 连续大气湍流：气动力用相对空气速度（地速 − 风速 − 湍流）---
	wind_t += state.step
	var wtheta := deg_to_rad(WIND_FROM_DEG)
	var gust := 1.0 + 0.07 * sin(wind_t * 0.37) + 0.04 * sin(wind_t * 1.13 + 1.7)
	wind_kn = WIND_SPEED_KT * gust
	wind_world = Vector3(-sin(wtheta), 0.0, cos(wtheta)) * (wind_kn * KT_TO_MS)
	# 高度风切变 + 极度平顺的低频连续 Dryden 大气气流（彻底去除高频空间锯齿抖动）
	var alt_asl := maxf(0.0, origin.y)
	wind_world *= 1.0 + clampf(alt_asl - 12.0, 0.0, 12000.0) * 0.00012
	var turb_amp := (0.22 + 0.38 * exp(-maxf(agl, 0.0) / 420.0)) if not on_ground else 0.0
	var turb_target := Vector3(
		_turb_rng.randf_range(-1.0, 1.0),
		_turb_rng.randf_range(-0.5, 0.5),
		_turb_rng.randf_range(-1.0, 1.0)
	) * turb_amp
	_turb_vec = _turb_vec.lerp(turb_target, clampf(state.step * 1.1, 0.0, 1.0))
	var v_air := v - wind_world - _turb_vec
	airspeed = v_air.length()

	# --- 空速/角速度投影到工程机体系 ---
	var u := v_air.dot(fwd)
	var v_lat := v_air.dot(right)
	var w := v_air.dot(down)
	var p := ang.dot(fwd)      # 滚转率（绕前轴）
	var q_rate := ang.dot(right)  # 俯仰率（绕右轴）
	var r_rate := ang.dot(down)   # 偏航率（绕下轴）

	# --- 操纵面偏角（rad）---
	# δe<0 抬头（CM_DE=-1.3）；elev_cmd 是"满拉杆指令"，1.0 → -ELEV_MAX
	var pitch_in := float(Input.is_physical_key_pressed(KEY_DOWN)) - float(Input.is_physical_key_pressed(KEY_UP))
	var roll_in := float(Input.is_physical_key_pressed(KEY_RIGHT)) - float(Input.is_physical_key_pressed(KEY_LEFT))
	var yaw_in := float(Input.is_physical_key_pressed(KEY_Q)) - float(Input.is_physical_key_pressed(KEY_E))
	var elev_cmd_total := clampf(pitch_in + elev_cmd, -1.0, 1.0)
	# 失速保护（真实运输机的推杆器）：接近失速迎角时自动收杆并叠加低头舵。
	# 旧实现只削减"杆量"，但配平 δe_trim 仍留在 -0.22，满杆失速时 elevator
	# 依旧是 -0.35~-0.22 的大抬头舵，保护形同虚设（实测 AoA 冲到 23°+）。
	# 新版同时压过配平：excess 越大，低头舵越接近上限，迎角稳定在 ~17°。
	var pull := elev_cmd_total
	var recovery := 0.0
	if aoa > 0.24:
		var excess := aoa - 0.24
		if pull > 0.0:
			pull = clampf(pull - excess * 10.0, -0.6, 1.0)
		recovery = clampf(excess * 3.0, 0.0, 0.7)
	var elevator := clampf(-ELEV_MAX * pull + pitch_trim + recovery, -ELEV_MAX, ELEV_MAX)
	var aileron := clampf(AILERON_MAX * roll_in, -AILERON_MAX, AILERON_MAX)
	# 横侧稳定增强：松杆后缓慢把机翼摆平，避免运输机进入螺旋下沉/持续倒扣。
	# 只在玩家完全没有滚转输入时介入，且限幅 0.18 rad，不会夺走操纵权。
	if absf(roll_in) < 0.01 and not autopilot and not on_ground:
		if ap_hdg_hold:
			var cur_hdg := atan2(fwd.x, -fwd.z)
			var h_err := wrapf(ap_hdg_target - cur_hdg, -PI, PI)
			var tgt_bank := clampf(h_err * 1.2, -0.40, 0.40)
			var cur_bank := asin(clampf(-right.y, -1.0, 1.0))
			aileron = clampf((tgt_bank - cur_bank) * 0.85, -0.22, 0.22)
		else:
			aileron = clampf(right.y * 0.9, -0.18, 0.18)
	var rudder := clampf(RUDDER_MAX * yaw_in, -RUDDER_MAX, RUDDER_MAX)
	if autopilot and ap_stage >= 10:
		# CAT IIIB 自动降落横侧+方向舵通道：空中航迹副翼 + 拉平去蟹角方向舵 + 滑跑精准中心线舵
		aileron = ap_ail_cmd
		if ap_stage >= 12 or on_ground:
			rudder = clampf(ap_rud_cmd, -RUDDER_MAX, RUDDER_MAX)
		else:
			rudder = clampf(-r_rate * 0.55, -RUDDER_MAX, RUDDER_MAX)
	var flap_norm := flaps_deg / 30.0
	var gear_pos := gear_anim

	# --- 专业 6-DOF FDM：精确风轴变换 + 非定常 Cm_α̇ + 双效地效 + 扰流板 + 构型力矩 ---
	var res := flight_model.compute(u, v_lat, w, p, q_rate, r_rate,
		elevator, aileron, rudder, flap_norm, gear_pos, origin.y,
		state.step, agl, spoiler_norm)
	var f_eng: Vector3 = res["force"]
	var t_eng: Vector3 = res["torque"]
	aoa = flight_model.alpha if airspeed > 12.0 else 0.0

	# --- 工程轴 → Godot 世界轴（力与力矩共用同一映射；三轴架同手性）---
	var force := fwd * f_eng.x + right * f_eng.y + down * f_eng.z
	var torque := fwd * t_eng.x + right * t_eng.y + down * t_eng.z

	# --- 推进：N2² 规律 + Mach×密度高度二维推力表 + 地面反推 + 实时耗油减重 ---
	var thr_eff := 0.72 if reverser else clampf(thr, 0.0, 1.0)
	var n2_target := 60.0 + 40.0 * thr_eff
	var density_ratio := clampf(flight_model.rho / 1.225, 0.25, 1.0)
	var spool_rate := (40.0 if n2_target > _n2 else 55.0) * density_ratio
	_n2 = move_toward(_n2, n2_target, spool_rate * state.step)
	var n2norm := clampf((_n2 - 60.0) / 40.0, 0.0, 1.0)
	var thrust_mult := flight_model.thrust_multiplier(flight_model.mach, origin.y)
	var idle_each := FM.MAX_THRUST_PER_ENG * 0.04
	var raw_thrust := 2.0 * (idle_each + (FM.MAX_THRUST_PER_ENG - idle_each) * thrust_mult * n2norm * n2norm)
	# 反推仅在向前滑跑（v·fwd > 1.0 m/s）时产生制动反推力，杜绝静止或刹停后被反推倒飞出去！
	var v_fwd_cur := v.dot(fwd)
	var rev_brake_eff := clampf((v_fwd_cur - 0.8) / 3.5, 0.0, 1.0)
	var thrust := (-raw_thrust * 0.38 * reverser_anim * rev_brake_eff) if reverser_anim > 0.05 else raw_thrust
	# 实时燃油消耗并缓慢更新飞机质量
	flight_model.burn_fuel(raw_thrust, state.step)
	mass = flight_model.current_mass

	state.apply_central_force(force)
	state.apply_torque(torque)
	# 推力作用线：真实 777 短舱在机翼下方（y≈-3.1），但本模型 Cmα=-1.1 的
	# 尾翼容积有限；若按真实高度施加，低速时 r×F 的抬头力矩（≈2.5e6 N·m）
	# 会压倒全部气动俯仰刚度，导致飞机在 20 m/s 就自己抬头到 34° 迎角深失速，
	# 阻力暴涨、永远加速不到 Vr（实测最高只有 55 m/s）。
	# 真机靠水平尾翼下洗配平抵消这一项；这里把等效推力线移到 CG 高度，
	# 把该配平效应折算进推力作用点。抬轮改由玩家/自动油门通过升降舵完成。
	var thrust_each := thrust * 0.5
	for side in [-1.0, 1.0]:
		state.apply_force(fwd * thrust_each, b * Vector3(side * 9.0, -0.55, -4.0))
	_apply_gear(state, xf, b, fwd, b.y, right, v, ang, origin, speed)
	if state.angular_velocity.length() > 1.6:
		state.angular_velocity = state.angular_velocity.normalized() * 1.6
	if state.linear_velocity.length() > 280.0:
		state.linear_velocity = state.linear_velocity.normalized() * 280.0
	if not state.linear_velocity.is_finite() or not origin.is_finite():
		crashed = true
	# 记录相邻物理帧位姿，供 _process 做精确子帧插值，彻底消除飞行画面一抖一抖
	_prev_xf = _curr_xf
	_curr_xf = state.transform

func _apply_gear(state: PhysicsDirectBodyState3D, xf: Transform3D, b: Basis, fwd: Vector3, up: Vector3, right: Vector3, v: Vector3, ang: Vector3, origin: Vector3, speed: float) -> void:
	var n_contacts := 0
	var hard := false
	if gear_anim > 0.4:
		var specs: Array[Vector3] = [Vector3(0, -3.2, -22.6), Vector3(-4.5, -3.2, 1.8), Vector3(4.5, -3.2, 1.8)]
		var ks: Array[float] = [3.1e5, 3.7e6, 3.7e6]
		var damp: Array[float] = [8.0e4, 7.2e5, 7.2e5]
		var space := state.get_space_state()
		for i in specs.size():
			var from := xf * specs[i]
			var to := from - b.y * 4.4
			var query := PhysicsRayQueryParameters3D.create(from, to, 1, [get_rid()])
			var hit := space.intersect_ray(query)
			if hit.is_empty():
				continue
			var n := hit.normal as Vector3
			if n.y < 0.4:
				if speed > 42.0:
					hard = true
				continue
			var hit_pos := hit.position as Vector3
			var dist := from.distance_to(hit_pos)
			var comp := clampf(2.35 - dist, 0.0, 0.85)
			if comp <= 0.0:
				continue
			# 油气支柱非线性刚度 + 非对称压缩/回弹阻尼（吸收接地能量，杜绝跳球弹跳）
			var spring := comp * ks[i] * (1.0 + 0.75 * comp)
			var offset: Vector3 = hit_pos - origin
			var pvel := v + ang.cross(offset)
			var vn := pvel.dot(n)
			var damp_eff := damp[i] * (1.18 if vn < 0.0 else 0.72)
			var sus := spring - vn * damp_eff
			if sus < 0.0:
				sus = 0.0
			state.apply_force(n * sus, offset)
			var long_axis := fwd - n * fwd.dot(n)
			if long_axis.length_squared() < 1e-6:
				n_contacts += 1
				continue
			long_axis = long_axis.normalized()
			var lat_axis := n.cross(long_axis).normalized()
			var vt := pvel - n * vn
			# 真实轮胎滚阻/刹车摩擦系数：滚转 0.014，刹车 0.50；停稳且 0% 油门自动啮合停机刹防止慢车偷溜
			var auto_park := (not autopilot) and thr < 0.015 and speed < 2.5
			var mu_long := 0.50 if (brakes or auto_park) else 0.014
			var f_long := clampf(-vt.dot(long_axis) * FM.MASS * 2.2, -mu_long * spring, mu_long * spring)
			var f_lat := clampf(-vt.dot(lat_axis) * FM.MASS * 4.5, -0.75 * spring, 0.75 * spring)
			state.apply_force(long_axis * f_long + lat_axis * f_lat, offset)
			n_contacts += 1
			if vn < -12.0 and not was_on_ground:
				hard = true
	contacts = n_contacts
	on_ground = n_contacts > 0
	# 接地瞬间：使用真实世界系垂直下沉率 (-v.y)，修复此前用机体系 -v.dot(up) 在 7° 拉平仰角下把 110fpm 误算成 1580fpm 的重大 Bug！
	if on_ground and not was_on_ground:
		var sink := maxf(0.0, -v.y)
		if sink > 0.35:
			thump = clampf((sink - 0.35) / 4.2, 0.0, 1.1)
		if speed > 30.0:
			last_landing_fpm = sink * 196.85
			if last_landing_fpm < 130.0:
				landing_grade = Loc.t("grade_butter")
			elif last_landing_fpm < 260.0:
				landing_grade = Loc.t("grade_good")
			elif last_landing_fpm < 450.0:
				landing_grade = Loc.t("grade_firm")
			else:
				landing_grade = Loc.t("grade_hard")
			landing_msg_t = 6.5
			if sink > 0.35:
				for ts in tire_smoke_nodes:
					if is_instance_valid(ts):
						ts.restart()
						ts.emitting = true
	if on_ground:
		# 柔和的地面扶正/转向辅助（仅在地面对齐姿态，不再像磁铁吸住）
		state.apply_torque(fwd * right.y * 1.5e7)
		# 真实前轮转向物理：必须存在实际前进/后退滑行速度才能转向！原地静止按 Q/E 只偏转舵面与前轮，绝不原地坦克自转！
		var v_fwd_g := v.dot(fwd)
		var roll_auth := clampf((absf(v_fwd_g) - 0.7) / 4.8, 0.0, 1.0) * (1.0 if v_fwd_g >= 0.0 else -1.0)
		var steer := clampf(1.15 - speed / 50.0, 0.2, 1.0) * roll_auth
		var yaw_cmd := float(Input.is_physical_key_pressed(KEY_Q)) - float(Input.is_physical_key_pressed(KEY_E))
		if autopilot and ap_stage >= 11:
			# CAT IIIB 通用跑道坐标系前轮转弯：严格把机身压在跑道中线 x_cross=0.00m（兼容香港/深圳全跑道！）
			var rel_g := origin - ap_rwy_center
			var x_g := rel_g.dot(ap_rwy_right)
			var vx_g := v.dot(ap_rwy_right)
			var fxz_g := Vector3(fwd.x, 0.0, fwd.z)
			var fn_g := fxz_g.normalized() if fxz_g.length_squared() > 0.001 else ap_rwy_fwd
			var he_g := atan2(fn_g.dot(ap_rwy_right), fn_g.dot(ap_rwy_fwd))
			yaw_cmd = clampf(x_g * 0.065 + vx_g * 0.110 + he_g * 2.6 - ang.dot(up) * 1.45, -1.0, 1.0)
		state.apply_torque(up * yaw_cmd * 3.4e7 * steer)
		# 停稳低速时轮胎静态抗扭阻尼，防止原地被侧风或残余角动量吹偏
		if absf(v_fwd_g) < 2.0:
			state.apply_torque(-up * ang.dot(up) * 2.8e7)
		if (not gear_down or absf(right.y) > 0.75) and not was_on_ground and speed > 28.0:
			hard = true
	if hard:
		crashed = true
		state.linear_velocity *= 0.15
		state.angular_velocity = Vector3.ZERO
	was_on_ground = on_ground

# ================= 视角 / 帧更新 =================
func _set_surface(node: Node3D, axis: Vector3, angle: float) -> void:
	if not is_instance_valid(node):
		return
	var t := node.transform
	t.basis = Basis(axis, angle)
	node.transform = t

func _update_control_surfaces(delta: float) -> void:
	# 视觉舵面：独立重算杆量，不触碰任何飞行物理。
	# 与 _integrate_forces 使用同样的键位/舵限/失速保护，这样舵面偏转与受力一致。
	var roll_in := 0.0
	var pitch_in := 0.0
	var yaw_in := 0.0
	if running and not crashed and not paused:
		roll_in = float(Input.is_physical_key_pressed(KEY_RIGHT)) - float(Input.is_physical_key_pressed(KEY_LEFT))
		pitch_in = float(Input.is_physical_key_pressed(KEY_DOWN)) - float(Input.is_physical_key_pressed(KEY_UP))
		yaw_in = float(Input.is_physical_key_pressed(KEY_Q)) - float(Input.is_physical_key_pressed(KEY_E))
	# 副翼：压杆满舵 ±AILERON_MAX，松杆后按坡度缓慢回中
	var ail_target := clampf(AILERON_MAX * roll_in, -AILERON_MAX, AILERON_MAX)
	if absf(roll_in) < 0.01 and not autopilot and not on_ground:
		ail_target = clampf(global_basis.x.y * 0.9, -0.18, 0.18)
	# 升降舵：δe<0 抬头（后缘上偏，故"后缘下偏量"= δe）
	var pull := clampf(pitch_in + elev_cmd, -1.0, 1.0)
	var recovery := 0.0
	if aoa > 0.24:
		var excess := aoa - 0.24
		if pull > 0.0:
			pull = clampf(pull - excess * 10.0, -0.6, 1.0)
		recovery = clampf(excess * 3.0, 0.0, 0.7)
	var elev_target := clampf(-ELEV_MAX * pull + pitch_trim + recovery, -ELEV_MAX, ELEV_MAX)
	var rud_target := RUDDER_MAX * yaw_in
	var flap_target := deg_to_rad(flaps_deg)
	var spoiler_target := deg_to_rad(38.0) * spoiler_norm
	# 作动速率（rad/s）：主操纵面快，襟翼明显慢，便于看出放下过程
	ail_vis = move_toward(ail_vis, ail_target, delta * 1.9)
	elev_vis = move_toward(elev_vis, elev_target, delta * 2.1)
	rudder_vis = move_toward(rudder_vis, rud_target, delta * 1.9)
	flap_vis = move_toward(flap_vis, flap_target, delta * 0.40)
	spoiler_vis = move_toward(spoiler_vis, spoiler_target, delta * 1.1)
	if replay_active:
		ail_vis = _rp_ail
		elev_vis = _rp_elev
		rudder_vis = _rp_rud
		flap_vis = _rp_flapv
		spoiler_vis = _rp_spoilv
	for i in ail_nodes.size():
		_set_surface(ail_nodes[i], ail_axes[i], ail_vis * ail_signs[i])
	for i in flaperon_nodes.size():
		var ang := flap_vis * 0.72 * flaperon_flap_signs[i] + ail_vis * flaperon_ail_signs[i]
		_set_surface(flaperon_nodes[i], flaperon_axes[i], ang)
	for i in flap_nodes.size():
		var fs := flap_signs[i] if i < flap_signs.size() else 1.0
		_set_surface(flap_nodes[i], flap_axes[i], flap_vis * fs)
	for i in elev_nodes.size():
		var es := elev_signs[i] if i < elev_signs.size() else 1.0
		_set_surface(elev_nodes[i], elev_axes[i], elev_vis * es)
	for i in rudder_nodes.size():
		_set_surface(rudder_nodes[i], rudder_axes[i], rudder_vis)
	for i in spoiler_nodes.size():
		var ss := spoiler_signs[i] if i < spoiler_signs.size() else -1.0
		_set_surface(spoiler_nodes[i], spoiler_axes[i], spoiler_vis * ss)
	# GE90 反推整流罩向后滑动展开 + 前缘缝翼随襟翼前伸
	if is_instance_valid(reverser_node):
		reverser_node.position = Vector3(0.0, 0.0, reverser_anim * 0.68)
	if is_instance_valid(slat_node):
		var sl := clampf(flap_vis / 0.52, 0.0, 1.0)
		slat_node.position = Vector3(0.0, -0.22 * sl, -0.42 * sl)
	# 空客/波音侧杆跟随杆量：滚转横倾 + 俯仰前后倾（松杆居中）
	stick_roll_vis = move_toward(stick_roll_vis, clampf(roll_in, -1.0, 1.0), delta * 3.2)
	stick_pitch_vis = move_toward(stick_pitch_vis, clampf(pitch_in + elev_cmd, -1.0, 1.0), delta * 3.2)
	for st in [stick_l, stick_r]:
		if is_instance_valid(st):
			st.rotation = Vector3(stick_pitch_vis * 0.34, 0.0, -stick_roll_vis * 0.36)
	# ---- 真实波音 777-300ER 三段式起落架收放 + 6 轮小车俯仰倾斜 + 舱门开合 + 前轮转弯 ----
	if has_hd_aircraft:
		# gear_anim: 1.0 = 完全放下锁定，0.0 = 完全收上锁定
		# 阶段1 (0.05..0.24): 腹门打开；阶段2 (0.18..0.80): 支柱折叠内收/前收；阶段3 (0.78..0.98): 腹门闭合
		var ret_t := 1.0 - smoothstep(0.18, 0.80, gear_anim)
		var belly_open := smoothstep(0.04, 0.24, gear_anim) * (1.0 - smoothstep(0.76, 0.98, gear_anim))
		var nose_door_open := smoothstep(0.02, 0.22, gear_anim)
		var wing_door_open := smoothstep(0.14, 0.50, gear_anim)
		# 地面前轮转向（仅滑跑接地时随 Q/E 方向舵偏转）
		var steer_tgt := (yaw_in * 0.42) if (on_ground and gear_anim > 0.95) else 0.0
		nose_steer_vis = move_toward(nose_steer_vis, steer_tgt, delta * 1.8)
		# 油气减震支柱视觉压缩（接地承载时微微下压，离地时自然伸展）
		var comp_tgt := 0.22 if (on_ground and gear_anim > 0.95) else 0.0
		oleo_comp_vis = move_toward(oleo_comp_vis, comp_tgt, delta * 2.5)
		if is_instance_valid(gear_nose_n):
			gear_nose_n.rotation = Vector3(deg_to_rad(102.0) * ret_t, nose_steer_vis, 0.0)
			gear_nose_n.visible = gear_anim > 0.04
		if is_instance_valid(door_nose_l_n):
			door_nose_l_n.rotation = Vector3(0.0, 0.0, deg_to_rad(88.0) * nose_door_open)
		if is_instance_valid(door_nose_r_n):
			door_nose_r_n.rotation = Vector3(0.0, 0.0, -deg_to_rad(88.0) * nose_door_open)
		if is_instance_valid(gear_main_l_n):
			gear_main_l_n.rotation = Vector3(0.0, 0.0, deg_to_rad(82.0) * ret_t)
			gear_main_l_n.visible = gear_anim > 0.04
		if is_instance_valid(gear_main_r_n):
			gear_main_r_n.rotation = Vector3(0.0, 0.0, -deg_to_rad(82.0) * ret_t)
			gear_main_r_n.visible = gear_anim > 0.04
		# 侧撑杆件在收放中段藏入舱内（真实侧撑折叠时贴在舱壁上、外部不可见）：
		# 仅接近放下锁定（anim>0.82）时渲染，此时杆件与支柱/机身锚点连接关系与下位一致
		if is_instance_valid(gear_main_l_arm_n):
			gear_main_l_arm_n.rotation = Vector3(0.0, 0.0, deg_to_rad(82.0) * ret_t * 0.35)
			gear_main_l_arm_n.visible = gear_anim > 0.82
		if is_instance_valid(gear_main_r_arm_n):
			gear_main_r_arm_n.rotation = Vector3(0.0, 0.0, -deg_to_rad(82.0) * ret_t * 0.35)
			gear_main_r_arm_n.visible = gear_anim > 0.82
		if is_instance_valid(gear_main_l_brace_n):
			gear_main_l_brace_n.rotation = Vector3(0.0, 0.0, deg_to_rad(82.0) * ret_t * 0.35)
			gear_main_l_brace_n.visible = gear_anim > 0.82
		if is_instance_valid(gear_main_r_brace_n):
			gear_main_r_brace_n.rotation = Vector3(0.0, 0.0, -deg_to_rad(82.0) * ret_t * 0.35)
			gear_main_r_brace_n.visible = gear_anim > 0.82
		# 波音 777 标志性 6 轮小车架离地前翘 ~13.5°，接地压平 0°，收轮时自动放平入舱
		var tilt_tgt := 0.0 if on_ground else (deg_to_rad(13.5) * (1.0 - smoothstep(0.0, 0.45, ret_t)))
		bogie_tilt_vis = move_toward(bogie_tilt_vis, tilt_tgt, delta * 0.85)
		if replay_active:
			bogie_tilt_vis = _rp_bogiet
			oleo_comp_vis = _rp_oleo
			nose_steer_vis = _rp_steer
		if is_instance_valid(bogie_l_n):
			bogie_l_n.rotation.x = bogie_tilt_vis
			bogie_l_n.position.y = -3.839 + oleo_comp_vis
		if is_instance_valid(bogie_r_n):
			bogie_r_n.rotation.x = bogie_tilt_vis
			bogie_r_n.position.y = -3.839 + oleo_comp_vis
		if is_instance_valid(door_main_l_n):
			door_main_l_n.rotation = Vector3(0.0, 0.0, deg_to_rad(65.0) * belly_open)
		if is_instance_valid(door_main_r_n):
			door_main_r_n.rotation = Vector3(0.0, 0.0, -deg_to_rad(65.0) * belly_open)
		if is_instance_valid(door_wing_l_n):
			door_wing_l_n.rotation = Vector3(0.0, 0.0, deg_to_rad(82.0) * (1.0 - wing_door_open))
		if is_instance_valid(door_wing_r_n):
			door_wing_r_n.rotation = Vector3(0.0, 0.0, -deg_to_rad(82.0) * (1.0 - wing_door_open))

func _process(delta: float) -> void:
	if not is_instance_valid(camera):
		return
	vel = linear_velocity
	# 单级高响应低延迟鼠标视角平滑（exp(-34*dt)：滤除触控板单帧阶梯同时跟手利落，彻底消除旧版双重滞后黏滞感！）
	var _mk := 1.0 - exp(-34.0 * delta)
	mouse_yaw += (mouse_yaw_tgt - mouse_yaw) * _mk
	mouse_pitch += (mouse_pitch_tgt - mouse_pitch) * _mk
	cam_zoom += (cam_zoom_tgt - cam_zoom) * (1.0 - exp(-18.0 * delta))
	# 回放：记录飞行状态（20Hz）或驱动回放播放，两者互斥
	if replay_active:
		_replay_step(delta)
	elif running and not paused and not crashed:
		rec_timer += delta
		if rec_timer >= 1.0 / REC_RATE:
			rec_timer = 0.0
			if rec_samples.size() < REC_MAX:
				rec_clock += 1.0 / REC_RATE
				rec_samples.append({
					"pos": global_position,
					"quat": global_basis.get_rotation_quaternion(),
					"lin": linear_velocity,
					"gear": gear_anim,
					"flapd": flaps_deg,
					"spoilt": spoiler_norm,
					"ail": ail_vis,
					"elev": elev_vis,
					"rud": rudder_vis,
					"flapv": flap_vis,
					"spoilv": spoiler_vis,
					"bogiet": bogie_tilt_vis,
					"oleo": oleo_comp_vis,
					"steer": nose_steer_vis,
					"thr": thr,
					"n1": eng_n1,
					"rev": reverser_anim,
					"aspd": airspeed,
					"aoa": aoa,
					"agl": agl,
				})
	# 子帧位姿插值：让 3D 机模、座舱与相机全部按 120Hz->60Hz 精确平滑过渡，彻底告别一抖一抖
	var vxf: Transform3D
	if not running or paused or crashed or (_curr_xf.origin - _prev_xf.origin).length_squared() > 900.0:
		vxf = global_transform
		_prev_xf = vxf
		_curr_xf = vxf
	else:
		var frac := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
		vxf = _prev_xf.interpolate_with(_curr_xf, frac)
	if is_instance_valid(visual_root):
		visual_root.global_transform = vxf
	var vpos := vxf.origin
	var vbas := vxf.basis.orthonormalized()

	_update_control_surfaces(delta)
	var fwd := -vbas.z
	var in_cockpit := cam_mode == 1
	if world != null and is_instance_valid(world.sun_light):
		# 座舱视角下隐藏了外部机模且座舱本身不投阴影，直接关闭定向阴影通道白赚 +8~12 FPS！
		world.sun_light.shadow_enabled = not in_cockpit
	if is_instance_valid(cockpit_root):
		cockpit_root.visible = in_cockpit
	for vp in screen_vps:
		if is_instance_valid(vp) and not in_cockpit and vp.render_target_update_mode != SubViewport.UPDATE_DISABLED:
			vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	for n in exterior_nodes:
		if not is_instance_valid(n):
			continue
		if n == gear:
			# 真实 777 起落架腹门收起后仍与机腹齐平，始终保持可见（内部支柱在收拢到位后自动隐藏）
			n.visible = (not in_cockpit) if has_hd_aircraft else ((not in_cockpit) and gear_anim > 0.03)
		else:
			n.visible = not in_cockpit
	if in_cockpit:
		var head := vbas * Basis(Vector3.UP, mouse_yaw) * Basis(Vector3.RIGHT, mouse_pitch - 0.08)
		camera.global_position = vpos + vbas * (CKPT_ORIGIN + CKPT_EYE)
		camera.global_basis = head
	else:
		# 核心零抖动相机架构：严格将机位锚定在子帧插值位姿 vpos 上（不再在世界坐标做滞后追赶 lerp，
		# 彻底消除 150-300 kt 高速飞行与起飞滑跑时，因帧间隔微小波动造成的飞机前后拉扯一抖一抖！）
		var plane_yaw := atan2(-fwd.x, -fwd.z)
		if not _cam_yaw_init or absf(wrapf(plane_yaw - _cam_follow_yaw, -PI, PI)) > 1.8:
			_cam_follow_yaw = plane_yaw
			_cam_yaw_init = true
		else:
			_cam_follow_yaw = lerp_angle(_cam_follow_yaw, plane_yaw, 1.0 - exp(-9.5 * delta))
		var base := Vector3.ZERO
		match cam_mode:
			2:
				base = vbas * Vector3(17, 2.2, 8)
			3:
				base = vbas * Vector3(0, 7, -120)
			4:
				base = vbas * Vector3(0, 11, 120)
			5:
				base = vbas * Vector3(-105, 8, 4)
			6:
				base = vbas * Vector3(105, 8, 4)
			7:
				base = vbas * Vector3(0, 140, 10)
			8:
				base = vbas * Vector3(0, -80, 16)
			_:
				base = Basis(Vector3.UP, _cam_follow_yaw) * Vector3(0, 8.5, 62)
		base *= cam_zoom
		var offset := Basis(Vector3.UP, mouse_yaw) * base
		var axis := offset.cross(Vector3.UP)
		axis = Vector3.RIGHT if axis.length_squared() < 0.001 else axis.normalized()
		offset = Basis(axis, mouse_pitch) * offset
		cam_pos = vpos + offset
		# 防机位穿入跑道/地面以下
		if world != null:
			var g_floor := world.height_at(cam_pos.x, cam_pos.z) + 2.2
			if cam_pos.y < g_floor:
				cam_pos.y = g_floor
		camera.global_position = cam_pos
		var up_hint := Vector3.UP if offset.y > -8.0 else fwd
		camera.look_at(vpos + fwd * (14.0 if cam_mode == 0 else 0.0) + Vector3(0, 1.4, 0), up_hint)
	# ---- 柔和低频触感微振（取消旧版 10Hz 高频抖动，滑跑起飞与巡航全程丝滑如电影！）----
	shake_t += delta
	var shake_amp := 0.0
	if running and not paused and not crashed:
		if on_ground:
			shake_amp += pow(clampf(vel.length() / 90.0, 0.0, 1.0), 2.0) * 0.0055
		elif aoa > 0.255:
			shake_amp += clampf((aoa - 0.255) * 0.75, 0.0, 0.05)
		shake_amp += thump * 0.14
	thump = move_toward(thump, 0.0, delta * 2.6)
	if in_cockpit:
		shake_amp *= 0.45
	if shake_amp > 0.0002:
		var n1s := sin(shake_t * 16.0) * 0.65 + sin(shake_t * 27.0 + 1.3) * 0.35
		var n2s := sin(shake_t * 19.0 + 2.1) * 0.65 + sin(shake_t * 31.0 + 0.4) * 0.35
		camera.global_position += vbas * Vector3(n1s, n2s, 0.0) * shake_amp
	_update_cockpit_interaction()
	if running and not paused and not crashed:
		for f in fans:
			f.rotation.z -= delta * (2.0 + eng_n1 * 62.0)
		# 真实轮胎转速：接地滑跑按线速度滚动，离地收轮自动刹车缓慢停转
		var target_wr := (-vel.length() / 0.65) if (on_ground and gear_anim > 0.9) else 0.0
		wheel_rate = move_toward(wheel_rate, target_wr, delta * (40.0 if on_ground else 18.0))
		wheel_spin += wheel_rate * delta
		for w in wheels:
			w.rotation.x = wheel_spin
		blink_t += delta
		beacon_mat.emission_energy_multiplier = (4.5 if sin(blink_t * 6.0) > 0.25 else 0.1) if strobe_lights_on else 0.0
		var st_phase := fposmod(blink_t, 1.4)
		var st_on := strobe_lights_on and ((st_phase < 0.06) or (st_phase > 0.16 and st_phase < 0.22))
		var st_energy := 7.0 if st_on else 0.0
		for sm in strobe_mats:
			sm.emission_energy_multiplier = st_energy
		# 高空巡航冷凝尾迹仅在真实高空 (> 6200 m / ~20300 ft) 激活，起飞与低空绝无假烟！
		var ct_on := (not on_ground) and global_position.y > 6200.0 and eng_n1 > 0.35
		for ct in contrail_nodes:
			if is_instance_valid(ct):
				ct.emitting = ct_on
		if world != null:
			world.update_papi(global_position)
			world.update_atmosphere(wind_world, delta)
	# 错峰刷新三块座舱屏幕（每次仅重绘 1 块，彻底消除座舱周期性掉帧尖峰）
	if in_cockpit and screens.size() > 0:
		screen_t += delta
		if screen_t > 0.05:
			screen_t = 0.0
			_screen_idx = (_screen_idx + 1) % screens.size()
			screens[_screen_idx].queue_redraw()
			if _screen_idx < screen_vps.size():
				var vp2: SubViewport = screen_vps[_screen_idx]
				vp2.render_target_update_mode = SubViewport.UPDATE_DISABLED
				vp2.render_target_update_mode = SubViewport.UPDATE_ONCE
